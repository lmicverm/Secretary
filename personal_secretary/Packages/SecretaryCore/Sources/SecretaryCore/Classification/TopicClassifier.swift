import Foundation

/// Scores a document against Belgian personal and business topics.
///
/// Every evidence group counts once, so repeating a word does not add score. Matches in the
/// title or letterhead weigh more than matches in running text, and the covering email weighs less.
/// Words found on nearly every Belgian document (BTW, IBAN) are deliberately not evidence.
enum TopicClassifier {
    struct Match {
        var space: DocumentSpace
        var category: String
        var documentType: String
        var score: Double
        var preferYear: Bool
        var reason: String
    }

    static func matches(for document: DocumentRecord, owner: OwnerProfile) -> [Match] {
        let zones = Zones(document)
        let evidence = owner.evidence(in: document.ocrText)
        let scored = Topics.all
            .map { (topic: $0, score: zones.score($0)) }
            .filter { $0.score > 0 }
        let isBill = scored.contains { $0.topic.id == Topics.invoiceID && $0.score >= 2 }
        let hasSubject = scored.contains { $0.topic.isSubject && $0.score >= 2.5 }

        return scored.flatMap { topic, score in
            destinations(for: topic, evidence: evidence, hasSubject: hasSubject).map { destination in
                Match(
                    space: destination.space,
                    category: destination.category,
                    documentType: topic.documentType == "bill" && !isBill ? "document" : topic.documentType,
                    score: score * destination.factor,
                    preferYear: topic.preferYear,
                    reason: topic.reason
                )
            }
        }
    }

    private static func destinations(
        for topic: Topic,
        evidence: OwnerProfile.Evidence,
        hasSubject: Bool
    ) -> [(space: DocumentSpace, category: String, factor: Double)] {
        switch (topic.personalCategory, topic.bvCategory) {
        case let (personal?, bv?) where topic.defaultSpace == nil:
            // "Invoice" is a form, not a subject: a private hospital invoice belongs under Health.
            let subjectFactor = hasSubject ? 0.4 : 1
            switch evidence {
            case .company: return [(.bv, bv, 1)]
            case .likelyCompany: return [(.bv, bv, 1), (.personal, personal, 0.35)]
            case .personal: return [(.personal, personal, subjectFactor)]
            case .unknown: return [(.bv, bv, 0.6 * subjectFactor), (.personal, personal, 0.6 * subjectFactor)]
            }
        case let (personal?, bv?):
            switch evidence {
            case .company: return [(.bv, bv, 1)]
            case .likelyCompany: return [(.personal, personal, 0.8), (.bv, bv, 0.8)]
            case .personal, .unknown: return [(.personal, personal, 1)]
            }
        case let (personal?, nil):
            return [(.personal, personal, evidence == .company || evidence == .likelyCompany ? 0.7 : 1)]
        case let (nil, bv?):
            let isCompany = evidence == .company || evidence == .likelyCompany
            if topic.defaultSpace == nil { return [(.bv, bv, isCompany ? 1 : 0.6)] }
            return [(.bv, bv, evidence == .personal ? 0.8 : 1)]
        case (nil, nil):
            return []
        }
    }

    private struct Zones {
        /// Title, file name and letterhead.
        let header: NormalizedText
        let body: NormalizedText
        /// Notes, which hold the covering email for mail attachments.
        let context: NormalizedText

        init(_ document: DocumentRecord) {
            let name = DocumentTitleGenerator.titleFromFilename(
                document.originalFilename.isEmpty ? document.filename : document.originalFilename
            )
            header = Self.clean([document.title, name, String(document.ocrText.prefix(350))].joined(separator: "\n"))
            body = Self.clean(String(document.ocrText.prefix(12_000)))
            context = Self.clean(String(document.notes.prefix(3_000)))
        }

        func score(_ topic: Topic) -> Double {
            guard !header.containsAny(topic.excludedBy) else { return 0 }
            let zones: [(NormalizedText, Double)] = [
                (header.removing(topic.ignoring), 1.5),
                (body.removing(topic.ignoring), 1),
                (context.removing(topic.ignoring), 0.5),
            ]
            return topic.evidence.reduce(0) { total, group in
                let factor = zones.first { $0.0.containsAny(group.terms) }?.1 ?? 0
                return total + group.weight * factor
            }
        }

        private static func clean(_ text: String) -> NormalizedText {
            NormalizedText(text).removing(notEvidence)
        }

        /// Denials and standard small print that would otherwise point at the wrong topic.
        private static let notEvidence: [Term] = [
            "geen factuur", "geen aanslagbiljet", "geen verzekeringsbewijs",
            "zonder ingebrekestelling", "zonder voorafgaande ingebrekestelling", "zonder voorafgaandelijke ingebrekestelling",
        ]
    }
}

struct Topic: Sendable {
    struct Evidence: Sendable {
        let weight: Double
        let terms: [Term]

        init(_ weight: Double, _ terms: [Term]) {
            self.weight = weight
            self.terms = terms
        }
    }

    let id: String
    var personalCategory: String?
    var bvCategory: String?
    /// Space to assume without owner evidence. `nil` means it cannot be assumed.
    var defaultSpace: DocumentSpace?
    let documentType: String
    let preferYear: Bool
    /// Says what the document is about, so it outranks the generic "it is an invoice".
    var isSubject = false
    let reason: String
    var ignoring: [Term] = []
    /// Wording in the title or letterhead that rules this topic out.
    var excludedBy: [Term] = []
    let evidence: [Evidence]
}

enum Topics {
    static let invoiceID = "invoice"

    static let all: [Topic] = [
        Topic(
            id: "insurance", personalCategory: "Insurance", bvCategory: "Insurance", defaultSpace: .personal,
            documentType: "policy", preferYear: false, isSubject: true, reason: "insurance keywords",
            ignoring: ["sociaal verzekeringsfonds", "sociale verzekering*", "sociale verzekeringen", "ziekteverzekering*"],
            evidence: [
                .init(3, ["*verzekeringspolis*", "*verzekeringsattest*", "*verzekeringsbewijs*", "*verzekeringsvoorstel*", "*polisnummer*", "polis nr", "groene kaart", "insurance policy", "police d assurance"]),
                .init(2, ["*verzekering*", "*verzekeraar*", "insurance", "assurance"]),
                .init(1.5, ["polis", "*polisblad*", "bijzondere voorwaarden", "policy number"]),
                .init(2, ["*schadeaangifte*", "*schadegeval*", "*schadedossier*"]),
                .init(1, ["premie", "*verzekeringspremie*", "*jaarpremie*", "vrijstelling", "franchise"]),
                .init(1, ["ag insurance", "ethias", "baloise", "axa", "allianz", "vivium", "dkv", "yuzzu", "fidea"]),
            ]
        ),
        Topic(
            id: "income-tax", personalCategory: "Tax", defaultSpace: .personal,
            documentType: "tax", preferYear: true, reason: "tax keywords",
            ignoring: ["*belastingplichtig*", "belasting over de toegevoegde waarde", "tax invoice", "*vennootschapsbelasting*"],
            excludedBy: ["*vennootschapsbelasting*", "rechtspersonenbelasting*"],
            evidence: [
                .init(3, ["*aanslagbiljet*", "*personenbelasting*", "tax on web", "*belastingaangifte*", "onroerende voorheffing", "*verkeersbelasting*", "avertissement extrait de role"]),
                .init(2, ["*aanslagjaar*", "*inkomstenjaar*", "*gemeentebelasting*", "*provinciebelasting*", "*fiscale fiche*", "fiche 281*"]),
                .init(1.5, ["fod financien", "spf finances", "*belastingdienst*"]),
                .init(1, ["*belasting*", "ipp", "tax"]),
            ]
        ),
        Topic(
            id: "company-tax", bvCategory: "Tax", defaultSpace: .bv,
            documentType: "tax", preferYear: true, reason: "VAT / corporate tax keywords",
            evidence: [
                .init(3, ["btw aangifte*", "*btwaangifte*", "btw listing*", "*klantenlisting*", "opgave van btw", "intracommunautaire opgave", "*vennootschapsbelasting*", "rechtspersonenbelasting*", "btw rekening courant", "rekening courant btw", "provisierekening btw", "btw provisierekening", "vat return"]),
                .init(2, ["intervat", "biztax", "btw controle*", "btw identificatie*", "identificatie voor btw*", "*voorafbetaling*"]),
                .init(1, ["fod financien", "spf finances"]),
            ]
        ),
        Topic(
            id: "accounting", bvCategory: "Accounting", defaultSpace: .bv,
            documentType: "accounting", preferYear: true, reason: "accounting keywords",
            evidence: [
                .init(3, ["*jaarrekening*", "*resultatenrekening*", "*saldibalans*", "annual accounts"]),
                .init(2, ["*grootboek*", "*afschrijvingstabel*", "balanscentrale"]),
                .init(1.5, ["balans", "*boekhoud*", "accounting"]),
            ]
        ),
        Topic(
            id: invoiceID, personalCategory: "Purchases", bvCategory: "Invoices", defaultSpace: nil,
            documentType: "invoice", preferYear: true, reason: "invoice keywords",
            evidence: [
                .init(2.5, ["*factuur", "*facturen", "invoice", "facture", "*creditnota*", "credit note", "*ereloonnota*"]),
                .init(1, ["*factuurnummer*", "factuurnr", "factuur nr", "*factuurdatum*", "invoice number", "invoice date"]),
                .init(0.75, ["*eenheidsprijs*", "unit price", "*subtotaal*", "maatstaf van heffing", "btw bedrag", "excl btw", "incl btw", "exclusief btw", "inclusief btw"]),
                .init(0.75, ["te betalen", "*vervaldatum*", "*vervaldag*", "gestructureerde mededeling", "*betalingstermijn*", "amount due", "due date"]),
            ]
        ),
        Topic(
            id: "purchase", personalCategory: "Purchases", defaultSpace: .personal,
            documentType: "receipt", preferYear: true, reason: "purchase / receipt keywords",
            evidence: [
                .init(2.5, ["*aankoopbewijs*", "*kassaticket*", "*kasticket*", "*garantiebewijs*", "*orderbevestiging*", "*bestelbevestiging*", "receipt"]),
                .init(1.5, ["garantie", "warranty"]),
                .init(1, ["bol com", "coolblue", "amazon"]),
            ]
        ),
        Topic(
            id: "banking", personalCategory: "Banking", bvCategory: "Banking", defaultSpace: .personal,
            documentType: "statement", preferYear: true, reason: "banking keywords",
            evidence: [
                .init(3, ["*rekeninguittreksel*", "*bankafschrift*", "*rekeningafschrift*", "*kredietkaartafrekening*", "*uitgavenstaat*", "account statement", "bank statement", "extrait de compte"]),
                .init(2, ["*beginsaldo*", "*eindsaldo*", "vorig saldo", "nieuw saldo"]),
                .init(2, ["*spaarrekening*", "*zichtrekening*", "*effectenrekening*", "*beleggingsfonds*"]),
                .init(3, ["*kredietovereenkomst*", "persoonlijke lening"]),
                .init(1, ["kbc", "belfius", "ing belgie", "bnp paribas fortis", "argenta", "crelan"]),
                .init(0.5, ["bank", "statement", "*kredietkaart*"]),
            ]
        ),
        Topic(
            id: "social", bvCategory: "SocialSecretariat", defaultSpace: .bv,
            documentType: "social", preferYear: true, reason: "social security keywords",
            evidence: [
                .init(3, ["sociaal secretariaat", "sociaal verzekeringsfonds", "sociale bijdrage*", "sociale zekerheidsbijdrage*", "*socialezekerheidsbijdrage*", "rsz aangifte*", "dmfa*", "dimona*", "*vennootschapsbijdrage*"]),
                .init(2, ["rsvz"]),
                .init(1, ["rsz", "onss"]),
                .init(1.5, ["sd worx", "acerta", "liantis", "securex", "partena", "xerius", "attentia"]),
            ]
        ),
        Topic(
            id: "payroll", personalCategory: "Work", bvCategory: "SocialSecretariat", defaultSpace: .personal,
            documentType: "payroll", preferYear: true, reason: "work keywords",
            evidence: [
                .init(3, ["*loonfiche*", "*loonbrief*", "*loonstrook*", "payslip", "fiche de paie", "*arbeidsovereenkomst*", "*arbeidscontract*", "*vakantieattest*", "individuele rekening", "*ontslagbrief*", "*tewerkstellingsattest*", "payroll"]),
                .init(2, ["*brutoloon*", "*nettoloon*", "bruto loon", "netto loon"]),
                .init(1, ["*werkgever*", "*werknemer*"]),
                .init(1, ["*bedrijfsvoorheffing*", "*vakantiegeld*", "*eindejaarspremie*"]),
            ]
        ),
        Topic(
            id: "governance", bvCategory: "Governance", defaultSpace: .bv,
            documentType: "governance", preferYear: false, reason: "governance keywords",
            ignoring: ["algemene vergadering van mede eigenaars", "algemene vergadering van de mede eigenaars"],
            evidence: [
                .init(3, ["statuten", "*statutenwijziging*", "algemene vergadering", "*aandeelhoudersregister*", "*aandeelhoudersvergadering*", "*oprichtingsakte*", "*bestuursorgaan*", "raad van bestuur", "ubo register", "*bestuursverslag*"]),
                .init(2, ["*aandeelhouder*", "notulen", "belgisch staatsblad", "kruispuntbank van ondernemingen", "governance"]),
            ]
        ),
        Topic(
            id: "contract", bvCategory: "Contracts", defaultSpace: nil,
            documentType: "contract", preferYear: false, reason: "contract keywords",
            evidence: [
                .init(3, ["*dienstverleningsovereenkomst*", "*geheimhoudingsovereenkomst*", "*samenwerkingsovereenkomst*", "*raamovereenkomst*", "*aannemingsovereenkomst*", "service agreement", "nda"]),
                .init(1.75, ["*overeenkomst", "contract", "agreement"]),
                .init(1.5, ["tussen de ondergetekenden", "tussen ondergetekenden", "hierna genoemd", "between the undersigned"]),
                .init(2.5, ["*offerte", "*bestelbon*"]),
            ]
        ),
        Topic(
            id: "school", personalCategory: "School", defaultSpace: .personal,
            documentType: "school", preferYear: true, isSubject: true, reason: "school keywords",
            evidence: [
                .init(3, ["*schoolrekening*", "*schoolfactuur*", "*schooltoelage*", "*studietoelage*", "*oudercontact*", "*schoolrapport*"]),
                .init(2, ["*school*", "*leerling*", "*onderwijs*", "universiteit*", "*kinderopvang*", "*kinderdagverblijf*", "tuition"]),
                .init(1.5, ["*schooljaar*", "*academiejaar*"]),
                .init(2, ["diploma", "getuigschrift", "*studiebewijs*"]),
                .init(1, ["*ouderbijdrage*", "klas"]),
            ]
        ),
        Topic(
            id: "housing", personalCategory: "Housing", defaultSpace: .personal,
            documentType: "housing", preferYear: false, isSubject: true, reason: "housing keywords",
            ignoring: ["huurwagen*", "huurauto*"],
            evidence: [
                .init(3, ["*huurcontract*", "*huurovereenkomst*", "*hypotheek*", "*hypothecair*", "*koopakte*", "*woonkrediet*", "*woningkrediet*", "*energieprestatiecertificaat*", "epc", "*bodemattest*", "*plaatsbeschrijving*", "*syndicus*", "mede eigenaar*", "*huurwaarborg*", "*omgevingsvergunning*"]),
                .init(2, ["huur*", "*verhuurder*", "*kadast*"]),
                .init(1.5, ["notaris*"]),
                .init(1, ["*woning*", "*appartement*", "akte", "lease"]),
            ]
        ),
        Topic(
            id: "identity", personalCategory: "Identity", defaultSpace: .personal,
            documentType: "id", preferYear: false, reason: "identity keywords",
            evidence: [
                .init(2.5, ["*identiteitskaart*", "paspoort", "passport", "*rijbewijs*", "*verblijfsvergunning*", "*geboorteakte*", "*huwelijksakte*", "*gezinssamenstelling*", "samenstelling van het gezin", "uittreksel uit het strafregister", "kids id"]),
                .init(0.5, ["*rijksregister*"]),
            ]
        ),
        Topic(
            id: "health", personalCategory: "Health", defaultSpace: .personal,
            documentType: "health", preferYear: false, isSubject: true, reason: "health keywords",
            excludedBy: ["*dierenarts*", "*dierenkliniek*"],
            evidence: [
                .init(3, ["getuigschrift voor verstrekte hulp", "*ziekenfonds*", "*mutualiteit*", "*doktersattest*", "medisch attest", "*ziekteattest*", "*remgeld*", "medisch voorschrift", "*hospitalisatie*"]),
                .init(2.5, ["*ziekenhuis*", "*tandarts*", "*apotheek*", "*logoped*", "*kinesi*", "huisarts*", "*vaccinat*", "hospital"]),
                .init(1.5, ["dokter", "*geneesmiddel*", "*patient*", "christelijke mutualiteit", "helan", "solidaris"]),
                .init(1, ["*consultatie*", "*raadpleging*", "medisch*"]),
            ]
        ),
        Topic(
            id: "vehicle", personalCategory: "Vehicles", defaultSpace: .personal,
            documentType: "vehicle", preferYear: false, isSubject: true, reason: "vehicle keywords",
            evidence: [
                .init(3, ["*inschrijvingsbewijs*", "*autokeuring*", "technische keuring", "*keuringsbewijs*", "*gelijkvormigheidsattest*", "car pass", "onmiddellijke inning", "*verkeersboete*", "*parkeerboete*"]),
                .init(2, ["*voertuig*", "vehicle", "*onderhoudsbeurt*"]),
                .init(1.5, ["*nummerplaat*", "*chassisnummer*", "*kilometerstand*"]),
                .init(1, ["auto", "wagen", "garage"]),
                .init(0.5, ["div"]),
            ]
        ),
        Topic(
            id: "utilities", personalCategory: "Utilities", bvCategory: "Invoices", defaultSpace: .personal,
            documentType: "bill", preferYear: true, isSubject: true, reason: "energy / utilities keywords",
            evidence: [
                .init(2.5, ["*elektriciteit*", "electricity", "*aardgas*", "*drinkwater*", "*waterfactuur*", "*energiefactuur*", "*nutsvoorziening*"]),
                .init(2.5, ["fluvius", "engie", "luminus", "totalenergies", "eneco", "ecopower", "de watergroep", "farys", "pidpa", "water link"]),
                .init(1.5, ["*meterstand*", "*verbruik*", "kwh", "digitale meter"]),
                .init(0.75, ["gas", "stroom", "water"]),
            ]
        ),
        Topic(
            id: "telecom", personalCategory: "Telecom", bvCategory: "Invoices", defaultSpace: .personal,
            documentType: "bill", preferYear: true, isSubject: true, reason: "telecom keywords",
            evidence: [
                .init(2.5, ["proximus", "telenet", "orange belgium", "scarlet", "mobile vikings", "edpnet"]),
                .init(2, ["telecom*", "*simkaart*", "*belminuten*", "*datavolume*", "vaste lijn"]),
                .init(1, ["internet", "orange", "gsm", "mobiele"]),
                .init(1, ["*abonnement*"]),
            ]
        ),
        Topic(
            id: "pension", personalCategory: "Pension", defaultSpace: .personal,
            documentType: "pension", preferYear: true, isSubject: true, reason: "pension keywords",
            evidence: [
                .init(3, ["*pensioen*", "pension"]),
                .init(1.5, ["tak 21", "tak 23", "tak21", "tak23", "vapz", "vapo", "*groepsverzekering*", "mypension"]),
            ]
        ),
        Topic(
            id: "legal", personalCategory: "Legal", defaultSpace: .personal,
            documentType: "legal", preferYear: false, reason: "legal keywords",
            evidence: [
                .init(3, ["*dagvaarding*", "*vonnis*", "*deurwaarder*", "*vrederechter*", "testament"]),
                .init(2.5, ["*ingebrekestelling*"]),
                .init(2, ["*advocaat*", "*advocaten*", "lawyer"]),
                .init(1, ["*rechtbank*", "legal"]),
            ]
        ),
        Topic(
            id: "travel", personalCategory: "Travel", defaultSpace: .personal,
            documentType: "travel", preferYear: true, isSubject: true, reason: "travel keywords",
            evidence: [
                .init(3, ["*boekingsbevestiging*", "*reisbevestiging*", "*vliegticket*", "*instapkaart*", "boarding pass", "*treinticket*", "*treinbiljet*"]),
                .init(2, ["vlucht", "vluchtnummer", "flight", "hotel", "eurostar", "booking com", "ryanair", "brussels airlines"]),
                .init(1, ["*reisbureau*", "*reservatie*", "travel"]),
            ]
        ),
        Topic(
            id: "membership", personalCategory: "Memberships", defaultSpace: .personal,
            documentType: "membership", preferYear: true, isSubject: true, reason: "membership keywords",
            evidence: [
                .init(2.5, ["*lidgeld*", "*lidmaatschap*", "*lidkaart*", "membership"]),
                .init(1, ["*club*"]),
            ]
        ),
        Topic(
            id: "donation", personalCategory: "Donations", defaultSpace: .personal,
            documentType: "donation", preferYear: true, reason: "donation keywords",
            evidence: [
                .init(2.5, ["*schenking*", "donatie", "donation"]),
                .init(2, ["gift", "giften"]),
            ]
        ),
        Topic(
            id: "certificate", personalCategory: "Certificates", defaultSpace: .personal,
            documentType: "certificate", preferYear: false, reason: "certificate / permit keywords",
            evidence: [
                .init(1.5, ["*attest", "*certificaat", "certificate", "*vergunning", "*machtiging", "permit"]),
            ]
        ),
        Topic(
            id: "pets", personalCategory: "Pets", defaultSpace: .personal,
            documentType: "vet", preferYear: false, isSubject: true, reason: "pet keywords",
            evidence: [
                .init(3, ["*dierenarts*", "*dierenkliniek*", "veterinar*"]),
                .init(2, ["*huisdier*"]),
            ]
        ),
        Topic(
            id: "ip", bvCategory: "IntellectualProperty", defaultSpace: .bv,
            documentType: "ip", preferYear: false, reason: "IP keywords",
            evidence: [
                .init(3, ["*octrooi*", "*merkregistratie*", "*merkinschrijving*", "boip", "euipo", "trademark"]),
                .init(2, ["patent"]),
            ]
        ),
        Topic(
            id: "grants", bvCategory: "Grants", defaultSpace: .bv,
            documentType: "grant", preferYear: true, reason: "grant / subsidy keywords",
            evidence: [
                .init(2.5, ["*subsidie*", "vlaio", "*kmo portefeuille*"]),
                .init(1, ["kmo", "grant"]),
            ]
        ),
        Topic(
            id: "real-estate", bvCategory: "RealEstate", defaultSpace: .bv,
            documentType: "property", preferYear: false, reason: "real-estate keywords",
            evidence: [
                .init(3, ["*handelshuur*"]),
                .init(1.5, ["*vastgoed*", "*bedrijfspand*"]),
            ]
        ),
        Topic(
            id: "software", bvCategory: "Software", defaultSpace: .bv,
            documentType: "license", preferYear: true, reason: "software / SaaS keywords",
            evidence: [
                .init(1.5, ["saas", "*softwarelicentie*", "microsoft 365", "google workspace", "aws", "azure"]),
                .init(1, ["software", "licentie", "license"]),
            ]
        ),
    ]
}
