import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// Structured fields inferred from filename + OCR (and optionally Apple Foundation Models).
public struct StructuredDocumentFields: Equatable, Sendable {
    public var title: String
    public var documentType: String
    public var tags: [String]
    public var amount: Decimal?
    public var documentDate: Date?
    public var dueDate: Date?
    public var correspondent: String?
    public var looksLikeInvoice: Bool
    public var source: Source

    public enum Source: String, Sendable {
        /// Pattern + NaturalLanguage extraction. This is what Personal Team / macOS 14 builds use.
        case heuristic
        /// Apple Foundation Models (Apple Intelligence). Only when the OS/SDK actually ships it.
        case foundationModels
    }

    public init(
        title: String,
        documentType: String,
        tags: [String] = [],
        amount: Decimal? = nil,
        documentDate: Date? = nil,
        dueDate: Date? = nil,
        correspondent: String? = nil,
        looksLikeInvoice: Bool = false,
        source: Source = .heuristic
    ) {
        self.title = title
        self.documentType = documentType
        self.tags = tags
        self.amount = amount
        self.documentDate = documentDate
        self.dueDate = dueDate
        self.correspondent = correspondent
        self.looksLikeInvoice = looksLikeInvoice
        self.source = source
    }

    public var summaryLine: String? {
        var parts: [String] = []
        if let correspondent, !correspondent.isEmpty { parts.append(correspondent) }
        if let amount { parts.append(DocumentUnderstanding.formatAmount(amount)) }
        if let documentDate { parts.append(DocumentUnderstanding.displayDate(documentDate)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// On-device document understanding. Heuristic path is the supported default.
///
/// Foundation Models (Apple Intelligence) require a newer OS than this app’s
/// deployment target (macOS 14 / iOS 17). When `canImport(FoundationModels)`
/// and the OS is new enough, `extractAsync` may try that API; otherwise we
/// always fall back to the heuristic extractor below.
public enum DocumentUnderstanding {
    /// `true` when the SDK links Foundation Models *and* the OS is new enough
    /// (Apple Intelligence / Foundation Models: macOS 26 / iOS 26).
    /// `#available(macOS 26, iOS 26)` lives only inside `canImport`, so Xcode 15
    /// never parses those symbols.
    public static var foundationModelsAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return true
        }
        #endif
        return false
    }

    public static func looksLikeInvoice(
        text: String,
        documentType: String? = nil,
        tags: [String] = [],
        category: String? = nil
    ) -> Bool {
        let type = (documentType ?? "").lowercased()
        if type.contains("invoice") || type.contains("factuur") || type == "bill" { return true }
        if tags.contains(where: { ["unpaid", "paid"].contains($0.lowercased()) }) { return true }
        if category?.localizedCaseInsensitiveContains("invoice") == true { return true }
        // A policy or payslip that merely mentions a "factuur" is not something to pay.
        if ["tax", "policy", "statement", "payroll", "contract", "id", "governance", "social", "pension"].contains(type) {
            return false
        }
        if tags.contains(where: { ["factuur", "invoice"].contains($0.lowercased()) }) { return true }
        let hay = text.lowercased()
        return hay.contains("factuur") || hay.contains("invoice") || hay.contains("creditnota")
    }

    /// Sync extractor used by classify / filename. Never requires a network or Apple Intelligence.
    public static func extract(
        from document: DocumentRecord,
        preferredTitle: String? = nil,
        preferredType: String? = nil,
        preferredTags: [String]? = nil
    ) -> StructuredDocumentFields {
        // The document's own text goes first so its dates and amounts win over the covering email.
        let blob = [
            document.ocrText,
            document.originalFilename,
            document.filename,
            document.title,
            document.notes
        ].joined(separator: "\n")

        let inferredType = FolderSchema.documentType(fromFilename: document.filename)
        let type = ClassificationSuggester.cleanedDocumentType(
            preferredType ?? inferredType ?? inferType(from: blob),
            fallback: inferType(from: blob)
        )

        let correspondent = extractCorrespondent(from: document.ocrText)
            ?? DocumentTitleGenerator.correspondentHint(from: document.ocrText)

        let preferred = preferredTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanedPreferred = preferred.isEmpty
            ? nil
            : ClassificationSuggester.cleanedDisplayTitle(preferred, document: document)

        let generated = ClassificationSuggester.suggestedTitle(for: document)
        var title = cleanedPreferred ?? generated
        let isEmailSubject = title == DocumentTitleGenerator.emailSubject(in: document.ocrText)
        if title == "Document" || (!isEmailSubject
            && DocumentTitleGenerator.looksGeneric(title, filename: document.filename, originalFilename: document.originalFilename)) {
            if let correspondent, let composed = composedTitle(type: type, correspondent: correspondent) {
                title = composed
            }
        }
        title = ClassificationSuggester.cleanedDisplayTitle(title, document: document)

        let invoice = looksLikeInvoice(
            text: blob,
            documentType: type,
            tags: preferredTags ?? document.tags,
            category: document.category
        )

        var tags = preferredTags ?? ClassificationSuggester.suggestedTags(
            for: document,
            documentType: type
        )
        if let correspondent, SuggestionSanitizer.isAcceptableLabel(correspondent), tags.count < 8 {
            if !tags.contains(where: { $0.compare(correspondent, options: .caseInsensitive) == .orderedSame }) {
                tags.insert(correspondent, at: 0)
            }
        }

        return StructuredDocumentFields(
            title: title,
            documentType: invoice && type == "document" ? "invoice" : type,
            tags: tags,
            amount: parseAmount(from: blob),
            documentDate: parseDocumentDate(from: blob) ?? FolderSchema.documentDate(fromFilename: document.filename),
            dueDate: parseDueDate(from: blob),
            correspondent: correspondent,
            looksLikeInvoice: invoice,
            source: .heuristic
        )
    }

    /// Foundation Models first when the OS/SDK can run them; otherwise the heuristic extractor.
    /// Never calls a cloud LLM.
    public static func extractAsync(
        from document: DocumentRecord,
        preferredTitle: String? = nil,
        preferredType: String? = nil,
        preferredTags: [String]? = nil
    ) async -> StructuredDocumentFields {
        let fallback = extract(
            from: document,
            preferredTitle: preferredTitle,
            preferredType: preferredType,
            preferredTags: preferredTags
        )
        guard foundationModelsAvailable else { return fallback }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            if let enriched = await FoundationModelUnderstanding.extract(from: document, fallback: fallback) {
                return enriched
            }
        }
        #endif
        return fallback
    }

    public static func formatAmount(_ amount: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "EUR"
        formatter.locale = Locale(identifier: "nl_BE")
        return formatter.string(from: amount as NSDecimalNumber) ?? "€\(amount)"
    }

    public static func displayDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nl_BE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    // MARK: - Heuristics

    static func inferType(from text: String) -> String {
        let lower = text.lowercased()
        let pairs: [(String, [String])] = [
            ("invoice", ["factuur", "invoice", "creditnota"]),
            ("tax", ["aanslagbiljet", "personenbelasting", "btw-aangifte"]),
            ("policy", ["verzekeringspolis", "polis", "insurance policy"]),
            ("statement", ["bankafschrift", "account statement", "rekeninguittreksel"]),
            ("payroll", ["loonfiche", "loonbrief", "payslip"]),
            ("contract", ["overeenkomst", "huurcontract", "agreement"]),
            ("id", ["identiteitskaart", "rijbewijs", "paspoort"]),
        ]
        for (type, needles) in pairs where needles.contains(where: { lower.contains($0) }) {
            return type
        }
        return "document"
    }

    static func composedTitle(type: String, correspondent: String) -> String? {
        let pretty = type.replacingOccurrences(of: "-", with: " ").capitalized
        let label = correspondent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SuggestionSanitizer.isAcceptablePhrase(label) else { return nil }
        if type == "document" { return String(label.prefix(72)) }
        return String("\(pretty) — \(label)".prefix(72))
    }

    static func extractCorrespondent(from ocrText: String) -> String? {
        #if canImport(NaturalLanguage)
        let snippet = String(ocrText.prefix(2_000))
        guard !snippet.isEmpty else { return DocumentTitleGenerator.correspondentHint(from: ocrText) }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = snippet
        var best: String?
        tagger.enumerateTags(
            in: snippet.startIndex..<snippet.endIndex,
            unit: .word,
            scheme: .nameType,
            options: [.omitPunctuation, .omitWhitespace, .joinNames]
        ) { tag, range in
            guard tag == .organizationName || tag == .personalName else { return true }
            let name = String(snippet[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard SuggestionSanitizer.isAcceptablePhrase(name), name.count >= 3, name.count <= 48 else {
                return true
            }
            best = name
            return false
        }
        if let best { return best }
        #endif
        return DocumentTitleGenerator.correspondentHint(from: ocrText)
    }

    /// The amount to pay, else the total including VAT, else the first amount with a label.
    static func parseAmount(from text: String) -> Decimal? {
        let number = #"([0-9]{1,3}(?:[. ][0-9]{3})+,[0-9]{2}|[0-9]+[.,][0-9]{2})(?![0-9])"#
        let labels = [
            #"(?:te\s+betalen(?:\s+bedrag)?|openstaand\s+(?:bedrag|saldo)|verschuldigd\s+bedrag|amount\s+due)"#,
            #"(?:totaal|total)\s*(?:bedrag\s*)?(?:incl\.?|inclusief)(?:\s*[0-9]{1,2}\s*%)?(?:\s*(?:btw|vat))?"#,
            #"(?:totaal|bedrag|amount|total|eur|€)"#,
        ]
        for label in labels {
            if let raw = firstCapture("(?i)" + label + #"[^0-9]{0,25}?"# + number, in: text) {
                return decimal(from: raw)
            }
        }
        return nil
    }

    private static let dateValue =
        #"([0-9]{1,2}[-/.][0-9]{1,2}[-/.][0-9]{2,4}|[0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2}|[0-9]{1,2}\s+\p{L}{3,9}\.?\s+[0-9]{4})"#

    static func parseDueDate(from text: String) -> Date? {
        let label = #"(?i)\b(?:vervaldatum|vervaldag|vervalt(?:\s*op)?|due(?:\s*date)?|(?:te\s*betalen|betaalbaar)\s*(?:voor|vóór|tegen|tot|uiterlijk(?:\s*op)?)|uiterste\s*(?:betaal)?datum|uiterlijk(?:\s*op)?|geldig\s*tot(?:\s*en\s*met)?)\s*[:=]?\s*"#
        return firstCapture(label + dateValue, in: text).flatMap(parseFlexibleDate)
    }

    static func parseDocumentDate(from text: String) -> Date? {
        let label = #"(?i)\b(?:factuurdatum|invoice\s*date|documentdatum|datum(?:\s*(?:van\s*)?(?:afgifte|uitgifte|opmaak|verzending))?|ontvangen)\s*[:=]?\s*"#
        if let date = firstCapture(label + dateValue, in: text).flatMap(parseFlexibleDate) {
            return date
        }
        return letterheadDate(in: String(text.prefix(600)))
    }

    /// First plausible date in the letterhead ("Antwerpen, 15 maart 2024"), skipping birth and expiry dates.
    private static func letterheadDate(in text: String) -> Date? {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![0-9.])"# + dateValue) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) {
            guard let range = Range(match.range(at: 1), in: text), let date = parseFlexibleDate(String(text[range])) else { continue }
            let lead = text[..<range.lowerBound].suffix(30).lowercased()
            if ["geboren", "geboorte", "verval", "geldig", "uiterlijk", "uiterste", "betalen", "betaaldatum"].contains(where: lead.contains) { continue }
            return date
        }
        return nil
    }

    /// `15/03/2024`, `15-03-24`, `2024-03-15` or `15 maart 2024` (Dutch, French and English month names).
    static func parseFlexibleDate(_ raw: String) -> Date? {
        let parts = raw.lowercased()
            .split { $0.isWhitespace || "-/.".contains($0) }
            .map(String.init)
        guard parts.count == 3 else { return nil }
        let day: Int?, month: Int?, year: Int?
        if parts[0].count == 4 {
            (year, month, day) = (Int(parts[0]), Int(parts[1]), Int(parts[2]))
        } else {
            (day, month, year) = (Int(parts[0]), Int(parts[1]) ?? monthNumber(parts[1]), fullYear(parts[2]))
        }
        guard let day, let month, let year, (1900...2100).contains(year) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day], from: date) == components else { return nil }
        return date
    }

    private static func fullYear(_ text: String) -> Int? {
        guard let value = Int(text) else { return nil }
        switch text.count {
        case 4: return value
        case 2: return value < 70 ? 2000 + value : 1900 + value
        default: return nil
        }
    }

    private static func monthNumber(_ name: String) -> Int? {
        let folded = name.folding(options: .diacriticInsensitive, locale: Locale(identifier: "nl_BE"))
        let prefixes: [(String, Int)] = [
            ("jan", 1), ("feb", 2), ("fev", 2), ("maa", 3), ("mrt", 3), ("mar", 3), ("apr", 4), ("avr", 4),
            ("mei", 5), ("may", 5), ("mai", 5), ("jun", 6), ("juin", 6), ("jul", 7), ("juil", 7),
            ("aug", 8), ("aou", 8), ("sep", 9), ("okt", 10), ("oct", 10), ("nov", 11), ("dec", 12),
        ]
        return prefixes.first { folded.hasPrefix($0.0) }?.1
    }

    static func decimal(from raw: String) -> Decimal? {
        var normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
        if normalized.contains(",") {
            normalized = normalized.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        return Decimal(string: normalized)
    }

    static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let swift = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[swift])
    }

}
