import Foundation

/// Invented Belgian-Dutch documents, worded and laid out like the real thing.
struct DutchSample {
    let name: String
    /// Expected `Space/Category` once the owner's company is known. `nil` = must stay in the Inbox.
    let destination: String?
    /// Also right, for documents that belong in two places.
    var alternative: String?
    var year: Int?
    var filename = "scan0001.pdf"
    var notes = ""
    let text: String

    static let company = "Voorbeeld Consulting BV"
    static let companyNumber = "BE 0712.345.678"

    static let all: [DutchSample] = [
        DutchSample(name: "energy bill", destination: "Personal/Utilities", year: 2025, text: """
        ENGIE
        Electrabel nv - Simón Bolívarlaan 36, 1000 Brussel
        BTW BE 0403.170.701
        Jan Peeters
        Kerkstraat 12
        9000 Gent
        Uw afrekening voor elektriciteit en aardgas
        Factuurnummer 712 345 678 901
        Datum 14/03/2025
        Verbruiksperiode 01/03/2024 - 28/02/2025
        Totaal verbruik elektriciteit 3.204 kWh
        Te betalen voor 04/04/2025: € 184,32
        IBAN BE46 0003 2544 8336
        """),
        DutchSample(name: "water bill", destination: "Personal/Utilities", year: 2025, text: """
        De Watergroep
        Vooruitgangstraat 189
        1030 Brussel
        Waterfactuur - eindafrekening
        Klantnummer 4001234567
        Factuurdatum 02/06/2025
        Meterstand vorige opname 412 m³
        Meterstand huidige opname 498 m³
        Drinkwater, afvoer en zuivering
        Te betalen: 312,45 EUR, vervaldatum 27/06/2025
        """),
        DutchSample(name: "telecom bill", destination: "Personal/Telecom", year: 2025, text: """
        Telenet BV
        Liersesteenweg 4, 2800 Mechelen
        BTW BE 0473.416.418
        Factuur van 5 mei 2025
        Klantnummer 1234567
        Uw abonnement ONE: internet, tv en mobiel
        Totaal incl. btw € 92,00
        Betaling via domiciliëring op 20 mei 2025
        """),
        DutchSample(name: "home insurance policy", destination: "Personal/Insurance", text: """
        KBC Verzekeringen NV
        Professor Roger Van Overstraetenplein 2, 3000 Leuven
        Woningverzekering
        Polisnummer 28.123.456-0101
        Verzekeringnemer: Jan Peeters
        Bijzondere voorwaarden
        Waarborgen: brand, waterschade, glasbreuk, diefstal
        Jaarpremie: 412,18 EUR
        Vervaldag 01/09
        """),
        DutchSample(name: "car insurance green card", destination: "Personal/Insurance", text: """
        Ethias NV
        rue des Croisiers 24, 4000 Luik
        Internationaal verzekeringsbewijs (groene kaart)
        Polisnummer 45.678.901
        Voertuig: VOLKSWAGEN GOLF
        Nummerplaat 1-ABC-123
        Geldig van 01/01/2025 tot 31/12/2025
        """),
        DutchSample(name: "income tax assessment", destination: "Personal/Tax", year: 2024, text: """
        Federale Overheidsdienst FINANCIËN
        Algemene Administratie van de Fiscaliteit
        AANSLAGBILJET
        Personenbelasting en aanvullende belastingen
        Aanslagjaar 2024 - Inkomsten 2023
        Datum van verzending: 12/09/2024
        Terug te betalen bedrag: 1.243,56 EUR
        """),
        DutchSample(name: "property tax", destination: "Personal/Tax", year: 2025, text: """
        Vlaamse Belastingdienst
        Vaartstraat 16, 9300 Aalst
        Aanslagbiljet onroerende voorheffing
        Aanslagjaar 2025
        Ligging van het onroerend goed: Kerkstraat 12, 9000 Gent
        Kadastraal inkomen 1.043 euro
        Te betalen: 1.187,44 euro
        Uiterste betaaldatum 15/08/2025
        """),
        DutchSample(name: "payslip", destination: "Personal/Work", year: 2025, text: """
        Loonbrief
        Werkgever: Stad Gent, Botermarkt 1, 9000 Gent
        RSZ-nummer 123456-78
        Werknemer: Jan Peeters
        Periode: 01/04/2025 - 30/04/2025
        Brutoloon 3.450,00
        RSZ-bijdrage werknemer -450,92
        Bedrijfsvoorheffing -712,33
        Nettoloon 2.286,75
        """),
        DutchSample(name: "bank statement", destination: "Personal/Banking", year: 2025, text: """
        Belfius Bank NV
        Karel Rogierplein 11, 1210 Brussel
        Rekeninguittreksel nr. 4
        Rekening BE68 5390 0754 7034
        Periode van 01/04/2025 tot 30/04/2025
        Beginsaldo 2.104,22
        Eindsaldo 1.876,40
        Storting Ethias verzekering -45,10
        Domiciliëring Telenet -92,00
        """),
        DutchSample(name: "hospital bill", destination: "Personal/Health", year: 2025, text: """
        AZ Sint-Lucas Gent
        Groenebriel 1, 9000 Gent
        Factuur ambulante zorgen
        Patiënt: Jan Peeters
        Datum raadpleging: 18/02/2025
        Prestatie Dr. K. Maes - cardiologie
        Aandeel mutualiteit 32,10
        Aandeel patiënt 12,00
        Te betalen voor 30/04/2025 met gestructureerde mededeling +++090/9337/55493+++
        """),
        DutchSample(name: "health insurer letter", destination: "Personal/Health", text: """
        Christelijke Mutualiteit
        Haachtsesteenweg 579, 1031 Brussel
        Beste meneer Peeters
        We ontvingen uw getuigschrift voor verstrekte hulp.
        De terugbetaling van 21,40 euro werd gestort op uw rekening.
        """),
        DutchSample(name: "speech therapy certificate", destination: "Personal/Health", filename: "logopedie-attest.pdf", text: """
        Praktijk voor logopedie Lotte Claes
        Attest van gevolgde behandeling
        Naam patiënt: Emma Peeters
        Aantal sessies: 12
        """),
        DutchSample(name: "school bill", destination: "Personal/School", year: 2025, text: """
        Sint-Barbaracollege
        Savaanstraat 118, 9000 Gent
        Schoolrekening periode 2 - schooljaar 2024-2025
        Leerling: Emma Peeters, klas 3B
        Uitstap zee 18,00
        Maaltijden 42,50
        Te betalen voor 31/03/2025
        """),
        DutchSample(name: "rental contract", destination: "Personal/Housing", text: """
        HUUROVEREENKOMST HOOFDVERBLIJFPLAATS
        Tussen de ondergetekenden:
        Mevrouw An De Smet, hierna genoemd de verhuurder
        en de heer Jan Peeters, hierna genoemd de huurder
        Het appartement gelegen te 9000 Gent
        De huurprijs bedraagt 950 euro per maand
        De huurwaarborg bedraagt twee maanden huur
        """),
        DutchSample(name: "mortgage", destination: "Personal/Housing", text: """
        Argenta Spaarbank NV
        Belgiëlei 49-53, 2018 Antwerpen
        Kredietaanbod hypothecair krediet
        Geachte heer Peeters
        Hierbij vindt u ons aanbod voor uw woonkrediet van 240.000 euro.
        Looptijd 25 jaar, jaarlijkse rentevoet 3,12%
        """),
        DutchSample(name: "vehicle inspection", destination: "Personal/Vehicles", year: 2025, text: """
        SBAT Technische keuring
        Keuringsbewijs
        Voertuig: VOLKSWAGEN GOLF
        Chassisnummer WVWZZZ1KZ8W000000
        Kilometerstand 98.412
        Geldig tot 12/05/2026
        Datum keuring 12/05/2025
        """),
        DutchSample(name: "family composition", destination: "Personal/Identity", text: """
        Stad Gent - Dienst Burgerzaken
        Samenstelling van het gezin
        De ambtenaar van de burgerlijke stand verklaart dat het gezin is ingeschreven in het rijksregister
        Peeters Jan, referentiepersoon
        """),
        DutchSample(name: "pension overview", destination: "Personal/Pension", year: 2025, text: """
        Federale Pensioendienst
        Zuidertoren, 1060 Brussel
        Uw pensioenraming
        Vroegst mogelijke pensioendatum: 01/02/2047
        Datum: 03/03/2025
        """),
        DutchSample(name: "sports club fee", destination: "Personal/Memberships", year: 2025, text: """
        KAA Tennisclub De Pinte vzw
        Uitnodiging tot betaling lidgeld 2025
        Beste lid
        Het lidgeld voor het seizoen 2025 bedraagt 145 euro.
        """),
        DutchSample(name: "coolblue receipt", destination: "Personal/Purchases", year: 2025, text: """
        Coolblue België NV
        Borsbeeksebrug 28, 2600 Antwerpen
        Factuur
        Factuurdatum 22-04-2025
        Aan: Jan Peeters, Kerkstraat 12, 9000 Gent
        Bosch wasmachine WGG244 - 1 x € 699,00
        Totaal inclusief btw € 699,00
        Bewaar dit aankoopbewijs voor je garantie
        """),
        DutchSample(name: "speeding fine", destination: "Personal/Vehicles", text: """
        Openbaar Ministerie
        Onmiddellijke inning
        Overtreding: snelheid 58 km/u waar 50 km/u toegelaten
        Voertuig met nummerplaat 1-ABC-123
        Bedrag: 53,00 euro
        """),
        DutchSample(name: "flight booking", destination: "Personal/Travel", year: 2025, text: """
        Brussels Airlines
        Boekingsbevestiging
        Vlucht SN3631 Brussel - Rome
        Vertrek 12 juli 2025 09:35
        Passagier: PEETERS/JAN MR
        """),
        DutchSample(name: "supplier invoice to company", destination: "BV/Invoices", year: 2025, text: """
        Drukkerij Vandamme BV
        Industrielaan 5, 8800 Roeselare
        BTW BE 0456.789.123
        FACTUUR 2025-0412
        Voorbeeld Consulting BV
        Stationsplein 1, 9000 Gent
        BTW BE 0712.345.678
        Factuurdatum: 03/04/2025
        Vervaldatum: 03/05/2025
        500 visitekaartjes - eenheidsprijs 0,18 - 90,00
        Subtotaal 90,00
        BTW 21% 18,90
        Totaal te betalen 108,90
        Bij niet-betaling is van rechtswege en zonder ingebrekestelling een verwijlintrest verschuldigd.
        """),
        DutchSample(name: "telecom bill to company", destination: "BV/Invoices", year: 2025, text: """
        Proximus NV van publiek recht
        Koning Albert II-laan 27, 1030 Brussel
        BTW BE 0202.239.951
        Factuur
        Voorbeeld Consulting BV
        BTW BE 0712.345.678
        Factuurdatum 01/02/2025
        Mobiel abonnement Business
        Totaal excl. btw 35,00
        Totaal incl. btw 42,35
        Te betalen voor 21/02/2025
        """),
        DutchSample(name: "vat account statement", destination: "BV/Tax", year: 2025, text: """
        FOD Financiën
        Inning en Invordering
        Voorbeeld Consulting BV
        BTW-nummer BE 0712.345.678
        Uittreksel btw-rekening-courant
        Btw-aangifte eerste kwartaal 2025
        Verschuldigd saldo: 2.310,00 EUR
        Datum 28/04/2025
        """),
        DutchSample(name: "corporate tax", destination: "BV/Tax", year: 2024, text: """
        Federale Overheidsdienst Financiën
        AANSLAGBILJET VENNOOTSCHAPSBELASTING
        Aanslagjaar 2024
        Voorbeeld Consulting BV
        Ondernemingsnummer 0712.345.678
        Te betalen: 4.120,33 EUR
        """),
        DutchSample(name: "social contributions", destination: "BV/SocialSecretariat", year: 2025, text: """
        Liantis Sociaal Verzekeringsfonds vzw
        Quai de Willebroeck 37, 1000 Brussel
        Vervaldagbericht
        Sociale bijdragen als zelfstandige - 2de kwartaal 2025
        Te betalen voor 30/06/2025
        Bedrag 1.012,44 EUR
        """),
        DutchSample(name: "annual accounts", destination: "BV/Accounting", year: 2024, text: """
        JAARREKENING
        Voorbeeld Consulting BV
        Ondernemingsnummer 0712.345.678
        Boekjaar 2024: 01/01/2024 - 31/12/2024
        Balans na winstverdeling
        Activa - vaste activa - vlottende activa
        Resultatenrekening
        """),
        DutchSample(name: "general meeting minutes", destination: "BV/Governance", text: """
        Voorbeeld Consulting BV
        Ondernemingsnummer 0712.345.678
        Notulen van de gewone algemene vergadering
        De vergadering wordt geopend om 18 uur.
        De aandeelhouders keuren de jaarrekening goed en verlenen kwijting aan de bestuurder.
        """),
        DutchSample(name: "service agreement", destination: "BV/Contracts", text: """
        DIENSTVERLENINGSOVEREENKOMST
        Tussen de ondergetekenden:
        Voorbeeld Consulting BV, ondernemingsnummer 0712.345.678, hierna genoemd de Dienstverlener
        en Bakkerij Goossens NV, hierna genoemd de Klant
        Artikel 1 - Voorwerp van de overeenkomst
        """),
        DutchSample(name: "invoice named only in the covering email", destination: "Personal/Vehicles", year: 2025, filename: "document.pdf",
                    notes: "Van: Garage Verlinden <info@garageverlinden.be>\nOnderwerp: Factuur onderhoud\nOntvangen: 11/06/2025", text: """
        Garage Verlinden
        Factuur 25/1187
        Onderhoudsbeurt voertuig 1-ABC-123
        Kilometerstand 101.204
        Olie en filters 142,00
        Totaal incl. btw 288,11
        Datum 10/06/2025
        """),

        // Nothing here says clearly enough where it belongs.
        DutchSample(name: "vague letter", destination: nil, text: """
        Beste Jan
        Bedankt voor het fijne gesprek van vorige week.
        Zoals afgesproken stuur ik je hierbij de documenten door.
        Met vriendelijke groeten
        Koen
        """),
        DutchSample(name: "unreadable scan", destination: nil, text: ""),
        DutchSample(name: "newsletter mentioning many things", destination: nil, text: """
        Nieuwsbrief gemeente De Pinte
        In dit nummer: werken in de Kerkstraat, nieuwe speeltuin, de zomerbar
        Vergeet de kermis niet!
        Meer nieuws over het zwembad en de bibliotheek
        """),
        DutchSample(name: "single weak word", destination: nil, text: """
        Hallo
        Kan je de sleutel van de garage onder de mat leggen?
        Tot morgen
        """),
        DutchSample(name: "insurance and school in one letter", destination: nil, text: """
        Oudervereniging De Regenboog
        Schoolverzekering
        Beste ouders, de verzekering van de school dekt ook de weg naar huis.
        """),

        // Second set, written after the rules to check that they generalise.
        DutchSample(name: "dentist bill", destination: "Personal/Health", year: 2025, text: """
        Tandartspraktijk Witte Tand
        Factuur nr. 25/0331
        Datum: 14/05/2025
        Patiënt: Emma Peeters
        Consult en röntgenfoto
        Totaal: 64,50 euro
        """),
        DutchSample(name: "daycare tax certificate", destination: nil, alternative: "Personal/School", year: 2024, text: """
        Kinderdagverblijf De Speelvogel
        Fiscaal attest kinderopvang
        Inkomstenjaar 2024
        Attest inzake uitgaven voor de opvang van kinderen
        Totaal betaald bedrag: 1.980,00 EUR
        """),
        DutchSample(name: "energy reminder", destination: "Personal/Utilities", year: 2025, text: """
        Luminus
        Betalingsherinnering
        Beste klant
        Volgens onze gegevens is uw factuur voor elektriciteit van 12/01/2025 nog niet betaald.
        Gelieve 95,20 euro te betalen voor 01/03/2025.
        """),
        DutchSample(name: "bank letter about card", destination: "Personal/Banking", text: """
        KBC Bank NV
        Havenlaan 2, 1080 Brussel
        Beste klant
        Uw nieuwe bankkaart is onderweg. De kaart is gekoppeld aan uw zichtrekening.
        """),
        DutchSample(name: "insurance claim", destination: "Personal/Insurance", text: """
        AG Insurance
        Emile Jacqmainlaan 53, 1000 Brussel
        Betreft: schadegeval 2025/456123
        Geachte heer Peeters
        Wij hebben uw aangifte van waterschade goed ontvangen. Een expert neemt contact op.
        """),
        DutchSample(name: "garbage tax", destination: "Personal/Tax", year: 2025, text: """
        Gemeente De Pinte
        Koevliet 3, 9840 De Pinte
        Aanslagbiljet gemeentebelasting
        Belasting op het ophalen van huisvuil
        Aanslagjaar 2025
        Te betalen: 65,00 EUR
        """),
        DutchSample(name: "vet bill", destination: "Personal/Pets", year: 2025, text: """
        Dierenartsenpraktijk Het Baasje
        Factuur 2025-88
        Datum 03/02/2025
        Vaccinatie kat Minoes
        Totaal incl. btw 58,00
        """),
        DutchSample(name: "vehicle tax", destination: "Personal/Tax", year: 2025, text: """
        Vlaamse Belastingdienst
        Aanslagbiljet verkeersbelasting
        Aanslagjaar 2025
        Nummerplaat 1-ABC-123
        Voertuig: personenwagen
        Te betalen 312,00 euro
        """),
        DutchSample(name: "lawyer letter", destination: "Personal/Legal", text: """
        Advocatenkantoor Mertens & Partners
        Betreft: ingebrekestelling
        Geachte
        Mijn cliënte heeft mij geraadpleegd. Bij gebrek aan betaling zie ik mij genoodzaakt
        te dagvaarden voor de vrederechter.
        """),
        DutchSample(name: "employment contract", destination: "Personal/Work", text: """
        ARBEIDSOVEREENKOMST VOOR ONBEPAALDE DUUR
        Tussen: Stad Gent, hierna genoemd de werkgever
        En: Jan Peeters, hierna genoemd de werknemer
        De overeenkomst vangt aan op 1 september 2025.
        """),
        DutchSample(name: "co-owners association", destination: "Personal/Housing", text: """
        VME Residentie Zonnebloem
        Syndicus: Immo Beheer
        Uitnodiging algemene vergadering van mede-eigenaars
        Agenda: goedkeuring afrekening gemeenschappelijke kosten
        """),
        DutchSample(name: "customer offer sent by company", destination: "BV/Contracts", text: """
        Voorbeeld Consulting BV
        Stationsplein 1, 9000 Gent
        BTW BE 0712.345.678
        OFFERTE 2025-014
        Voor: Bakkerij Goossens NV
        Advies en begeleiding - 5 dagen
        Totaal excl. btw 4.250,00
        """),
        DutchSample(name: "sales invoice by company", destination: "BV/Invoices", year: 2025, text: """
        Voorbeeld Consulting BV
        BTW BE 0712.345.678
        Factuur 2025/031
        Klant: Bakkerij Goossens NV, BTW BE 0822.334.455
        Factuurdatum 30/06/2025
        Advies mei en juni
        Totaal excl. btw 4.250,00
        Btw 21% 892,50
        Te betalen 5.142,50
        """),
        DutchSample(name: "payroll provider invoice", destination: nil, alternative: "BV/SocialSecretariat", year: 2025, text: """
        SD Worx
        Factuur sociaal secretariaat
        Voorbeeld Consulting BV
        BE 0712.345.678
        Factuurdatum 05/03/2025
        Loonverwerking februari
        Totaal incl. btw 84,70
        """),
        DutchSample(name: "vat return confirmation", destination: "BV/Tax", year: 2025, text: """
        Intervat - ontvangstbewijs
        Uw btw-aangifte werd goed ontvangen
        Voorbeeld Consulting BV - BE 0712.345.678
        Periode: 2de kwartaal 2025
        """),
        DutchSample(name: "company car insurance", destination: "BV/Insurance", year: 2025, text: """
        Baloise
        Polis autoverzekering BA motorrijtuigen
        Verzekeringnemer: Voorbeeld Consulting BV
        Polisnummer 99.112.334
        Premie 2025: 845,12 EUR
        """),
        DutchSample(name: "web shop return note", destination: nil, text: """
        Zalando
        Retourformulier
        Stuur je artikelen binnen 100 dagen terug.
        """),
        DutchSample(name: "parents letter from school", destination: "Personal/School", text: """
        Basisschool De Wegwijzer
        Beste ouders
        Op donderdag 16 oktober is er oudercontact. Schrijf je in via Smartschool.
        De leerkracht van het derde leerjaar
        """),
        DutchSample(name: "friend's email about a holiday", destination: nil, text: """
        Dag Jan
        Zullen we volgende zomer samen op reis gaan? Ik zag een leuk huisje in de Ardennen.
        Laat je iets weten? Groetjes, Sofie
        """),
    ]
}
