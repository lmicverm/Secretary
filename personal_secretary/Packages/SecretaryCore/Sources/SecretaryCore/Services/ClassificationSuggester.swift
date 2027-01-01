import Foundation

/// A ready-to-apply classification suggestion.
public struct ClassificationSuggestion: Identifiable, Hashable, Sendable {
    public var id: String { "\(space.rawValue)/\(category)/\(year.map(String.init) ?? "none")/\(documentType)/\(isNewCategory ? "new" : "known")" }
    public var space: DocumentSpace
    public var category: String
    public var year: Int?
    public var documentType: String
    public var shortTitle: String
    public var confidence: Double
    /// Raw evidence behind `confidence`, not capped, so suggestions stay comparable.
    public var score: Double
    public var reason: String
    /// True when this category is not in the default taxonomy / existing folders yet.
    public var isNewCategory: Bool
    /// Suggested tags for this destination (empty when none could be inferred).
    public var tags: [String]

    public init(
        space: DocumentSpace,
        category: String,
        year: Int? = nil,
        documentType: String = "document",
        shortTitle: String,
        confidence: Double,
        score: Double = 0,
        reason: String,
        isNewCategory: Bool = false,
        tags: [String] = []
    ) {
        self.space = space
        self.category = category
        self.year = year
        self.documentType = documentType
        self.shortTitle = shortTitle
        self.confidence = confidence
        self.score = score
        self.reason = reason
        self.isNewCategory = isNewCategory
        self.tags = tags
    }

    public var destinationLabel: String {
        let base: String
        if let year {
            base = "\(space.rawValue) / \(category) / \(year)"
        } else {
            base = "\(space.rawValue) / \(category)"
        }
        return isNewCategory ? "\(base) (new)" : base
    }

    public func asTarget(notes: String = "", tags: [String]? = nil, expiryDate: Date? = nil) -> ClassificationTarget {
        ClassificationTarget(
            space: space,
            category: category,
            year: FolderSchema.normalizedYear(year),
            documentType: documentType,
            shortTitle: shortTitle,
            notes: notes,
            tags: tags ?? self.tags,
            expiryDate: expiryDate
        )
    }
}

/// Suggests destinations from similar past filings, learned tokens, and Belgian keyword heuristics.
public enum ClassificationSuggester {
    public static func suggestions(
        for document: DocumentRecord,
        catalog: [DocumentRecord],
        learning: ClassificationLearningStore,
        owner: OwnerProfile = .empty,
        tokenCache: TokenCache = TokenCache(),
        limit: Int = 5
    ) -> [ClassificationSuggestion] {
        let tokens = tokenCache.tokens(of: document)
        let detectedYear = DocumentDateParser.year(in: document)
        let title = suggestedTitle(for: document)
        let knownCategories = knownCategoryNames(from: catalog)
        var scored: [String: Accumulator] = [:]

        // 1) Similar documents the user filed or confirmed. Unconfirmed automatic filings are left
        // out so one wrong guess cannot reinforce itself.
        let classified = catalog.filter {
            $0.id != document.id && !$0.isInbox && !$0.isArchived
                && $0.space != nil && $0.category != nil && $0.filingState == .manual
        }
        for other in classified {
            let overlap = TextFeatures.jaccard(tokens, tokenCache.tokens(of: other))
            guard overlap >= 0.15 else { continue }
            let year = detectedYear ?? FolderSchema.normalizedYear(other.year)
            let key = destinationKey(space: other.space!, category: other.category!, year: year)
            var acc = scored[key] ?? Accumulator(
                space: other.space!,
                category: other.category!,
                year: year,
                documentType: inferredType(from: other.filename) ?? "document",
                isNewCategory: !knownCategories.contains(normalizedCategoryKey(other.category!))
            )
            // Best match only: summing would let the fullest folder win every time.
            let similarity = overlap * 5.0
            if similarity > acc.similarity {
                acc.score += similarity - acc.similarity
                acc.similarity = similarity
                acc.reasons.removeAll { $0.hasPrefix("similar to ") }
                acc.addReason("similar to \(other.displayTitle)")
                if let type = inferredType(from: other.filename) {
                    acc.documentType = type
                }
            }
            scored[key] = acc
        }

        // 2) Learned token → destination weights
        for learned in learning.scores(tokens: tokens) {
            guard let space = DocumentSpace(rawValue: learned.space) else { continue }
            let year = detectedYear ?? FolderSchema.normalizedYear(learned.year)
            let key = destinationKey(space: space, category: learned.category, year: year)
            var acc = scored[key] ?? Accumulator(
                space: space,
                category: learned.category,
                year: year,
                documentType: learned.documentType ?? "document",
                isNewCategory: !knownCategories.contains(normalizedCategoryKey(learned.category))
            )
            acc.score += learned.score
            acc.addReason("learned from past filings")
            scored[key] = acc
        }

        // 3) Belgian topics: which subject, and whether it is personal or company paperwork
        for match in TopicClassifier.matches(for: document, owner: owner) {
            let year = match.preferYear || detectedYear != nil ? detectedYear : nil
            let key = destinationKey(space: match.space, category: match.category, year: year)
            var acc = scored[key] ?? Accumulator(
                space: match.space,
                category: match.category,
                year: year,
                documentType: match.documentType,
                isNewCategory: !knownCategories.contains(normalizedCategoryKey(match.category))
            )
            acc.score += match.score
            if match.score > acc.topicScore {
                acc.topicScore = match.score
                acc.documentType = match.documentType
            }
            acc.addReason(match.reason)
            scored[key] = acc
        }

        // 4) If nothing strong matched, invent a category from distinctive document tokens
        let bestScore = scored.values.map(\.score).max() ?? 0
        if bestScore < 1.6, let invented = inventCategory(from: tokens, title: title, known: knownCategories) {
            let year = detectedYear
            let key = destinationKey(space: invented.space, category: invented.category, year: year)
            if scored[key] == nil {
                scored[key] = Accumulator(
                    space: invented.space,
                    category: invented.category,
                    year: year,
                    documentType: invented.documentType,
                    isNewCategory: true,
                    score: 1.4,
                    reasons: ["suggested from document wording"]
                )
            }
        }

        return scored.values
            .filter { acc in
                SuggestionSanitizer.isAcceptableCategory(acc.category)
                    && SuggestionSanitizer.isAcceptableDocumentType(acc.documentType)
            }
            .sorted { ($0.score, $1.category) > ($1.score, $0.category) }
            .prefix(limit)
            .map { acc in
                let type = cleanedDocumentType(acc.documentType)
                return ClassificationSuggestion(
                    space: acc.space,
                    category: acc.category,
                    year: FolderSchema.normalizedYear(acc.year),
                    documentType: type,
                    shortTitle: cleanedDisplayTitle(title, document: document),
                    confidence: min(acc.score / 6.0, 1.0),
                    score: acc.score,
                    reason: {
                        var parts = Array(acc.reasons.prefix(2))
                        if let y = FolderSchema.normalizedYear(acc.year) {
                            parts.append("year \(y) from document")
                        }
                        return parts.joined(separator: " · ")
                    }(),
                    isNewCategory: acc.isNewCategory,
                    tags: suggestedTags(
                        for: document,
                        space: acc.space,
                        category: acc.category,
                        year: acc.year,
                        documentType: type
                    )
                )
            }
    }

    public static func suggestedTitle(for document: DocumentRecord) -> String {
        cleanedDisplayTitle(
            DocumentTitleGenerator.makeTitle(
                originalFilename: document.originalFilename,
                filename: document.filename,
                ocrText: document.ocrText,
                documentType: inferredType(from: document.filename)
            ),
            document: document
        )
    }

    /// Human title for UI + filing. Rejects OCR junk and falls back to the filename stem.
    public static func cleanedDisplayTitle(_ raw: String, document: DocumentRecord) -> String {
        let fromFile = DocumentTitleGenerator.titleFromFilename(
            document.originalFilename.isEmpty ? document.filename : document.originalFilename
        )
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if SuggestionSanitizer.isAcceptablePhrase(trimmed),
           !SuggestionSanitizer.looksLikeOCRFragment(trimmed, filenameTitle: fromFile) {
            return String(trimmed.prefix(72))
        }
        if SuggestionSanitizer.isAcceptablePhrase(fromFile) {
            return String(fromFile.prefix(72))
        }
        return "Document"
    }

    /// Filing type: drop Inbox leftovers (`import`/`scan`/`drop`) and OCR junk.
    public static func cleanedDocumentType(_ raw: String, fallback: String = "document") -> String {
        let generic: Set<String> = ["import", "scan", "drop", "photo", "file", "untitled", ""]
        let slug = FolderSchema.sanitize(raw)
        if generic.contains(slug) || !SuggestionSanitizer.isAcceptableDocumentType(raw) {
            let fb = FolderSchema.sanitize(fallback)
            return generic.contains(fb) ? "document" : fb
        }
        return slug
    }

    /// Heuristic tags from OCR, filename, correspondent, category, year, and Belgian document cues.
    /// Only used to prefill empty tag lists — callers must not overwrite user-edited tags.
    public static func suggestedTags(
        for document: DocumentRecord,
        space: DocumentSpace? = nil,
        category: String? = nil,
        year: Int? = nil,
        documentType: String? = nil,
        limit: Int = 8
    ) -> [String] {
        let resolvedSpace = space ?? document.space
        let resolvedCategory = category ?? document.category
        let resolvedYear = FolderSchema.normalizedYear(
            year ?? document.year ?? DocumentDateParser.year(in: document)
        )
        let resolvedType = documentType ?? inferredType(from: document.filename)

        let fullText = [
            document.originalFilename,
            document.filename,
            document.title,
            document.notes,
            document.ocrText
        ].joined(separator: "\n")

        var tags: [String] = []
        var seen = Set<String>()

        func add(_ raw: String?) {
            guard let tag = sanitizeTag(raw) else { return }
            let key = tag.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            tags.append(tag)
        }

        let text = NormalizedText(fullText)
        for cue in TagCues.cues where text.containsAny(cue.terms) {
            add(cue.label)
        }

        if let resolvedCategory {
            add(resolvedCategory)
        }
        if let resolvedYear {
            add(String(resolvedYear))
        }
        if resolvedSpace == .bv {
            add("BV")
        }
        if let resolvedType {
            let generic: Set<String> = ["document", "import", "scan", "drop", "photo", "file"]
            if !generic.contains(resolvedType.lowercased()) {
                add(resolvedType.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " "))
            }
        }
        if let correspondent = DocumentTitleGenerator.correspondentHint(from: document.ocrText) {
            add(correspondent)
        }

        let filenameSource = document.originalFilename.isEmpty ? document.filename : document.originalFilename
        let filenameWords = DocumentTitleGenerator.titleFromFilename(filenameSource)
            .split(separator: " ")
            .map(String.init)
        for word in filenameWords where word.count >= 4 && word.rangeOfCharacter(from: .decimalDigits) == nil {
            add(word)
        }

        return Array(tags.prefix(limit))
    }

    /// Normalize a free-form tag for storage. Returns nil when the value is too generic.
    public static func sanitizeTag(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .replacingOccurrences(of: #"[_\-/\\]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count >= 2, collapsed.count <= 40 else { return nil }
        let lower = collapsed.lowercased()
        let blocked: Set<String> = [
            "document", "import", "scan", "photo", "drop", "pdf", "file", "untitled",
            "copy", "final", "image", "img", "page"
        ]
        if blocked.contains(lower) { return nil }
        if !collapsed.allSatisfy(\.isNumber), !SuggestionSanitizer.isAcceptablePhrase(collapsed) {
            return nil
        }
        let acronyms: Set<String> = ["btw", "vat", "rsz", "rsvz", "iban", "kbc", "eid", "bv", "div", "fod"]
        if acronyms.contains(lower) {
            return collapsed.uppercased()
        }
        if collapsed.allSatisfy(\.isNumber), collapsed.count == 4 {
            return collapsed
        }
        return collapsed.split(separator: " ").map { part -> String in
            let s = String(part)
            if s.count <= 4, s.uppercased() == s, s.rangeOfCharacter(from: .letters) != nil {
                return s.uppercased()
            }
            guard let first = s.first else { return s }
            return String(first).uppercased() + s.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    public static func knownCategoryNames(from catalog: [DocumentRecord]) -> Set<String> {
        var names = Set(DefaultTaxonomy.personalCategories.map(normalizedCategoryKey)
            + DefaultTaxonomy.bvCategories.map(normalizedCategoryKey))
        for record in catalog {
            if let category = record.category {
                names.insert(normalizedCategoryKey(category))
            }
        }
        return names
    }

    public static func normalizedCategoryKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Turn a free-form label into a safe folder category name.
    public static func sanitizeCategoryName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Misc" }
        let parts = trimmed
            .replacingOccurrences(of: #"[_/\\]+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace || $0 == "-" })
            .map(String.init)
            .filter { !$0.isEmpty }
        let joined = parts
            .map { part -> String in
                guard let first = part.first else { return part }
                return String(first).uppercased() + part.dropFirst().lowercased()
            }
            .joined()
        let compact = String(joined.unicodeScalars.compactMap { scalar -> Character? in
            if CharacterSet.decimalDigits.contains(scalar) { return Character(scalar) }
            guard SuggestionSanitizer.isLatinScalar(scalar) else { return nil }
            return Character(scalar)
        })
        let cleaned = compact.isEmpty ? "Misc" : String(compact.prefix(40))
        if cleaned != "Misc", !SuggestionSanitizer.isAcceptableCategory(cleaned) {
            return "Misc"
        }
        return cleaned
    }

    private static func inventCategory(
        from tokens: Set<String>,
        title: String,
        known: Set<String>
    ) -> (space: DocumentSpace, category: String, documentType: String)? {
        let blocked: Set<String> = TextFeatures.stopwords.union([
            "document", "import", "scan", "photo", "drop", "pdf", "page", "belgium", "belgie", "belgië",
            "date", "datum", "naam", "name", "adres", "address", "tel", "email", "www"
        ])
        let candidates = tokens
            .filter {
                $0.count >= 5
                    && !$0.hasPrefix("sender:")
                    && !blocked.contains($0)
                    && $0.rangeOfCharacter(from: .decimalDigits) == nil
                    && SuggestionSanitizer.isAcceptableLabel($0)
            }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs < rhs
            }
        guard let best = candidates.first else {
            let fromTitle = sanitizeCategoryName(title)
            let key = normalizedCategoryKey(fromTitle)
            guard !known.contains(key), fromTitle != "Misc", fromTitle.count >= 4,
                  SuggestionSanitizer.isAcceptableCategory(fromTitle) else { return nil }
            return (.personal, fromTitle, "document")
        }
        let category = sanitizeCategoryName(best)
        let key = normalizedCategoryKey(category)
        guard category != "Misc", SuggestionSanitizer.isAcceptableCategory(category), !known.contains(key) else {
            return nil
        }
        let space: DocumentSpace = tokens.contains(where: { ["bv", "btw", "vat", "vennootschap", "invoice", "factuur"].contains($0) })
            ? .bv : .personal
        return (space, category, "document")
    }

    private static func inferredType(from filename: String) -> String? {
        let parts = (filename as NSString).deletingPathExtension.split(separator: "__")
        guard parts.count >= 2 else { return nil }
        let type = String(parts[1])
        let generic: Set<String> = ["import", "scan", "drop", "photo", "file", "untitled"]
        guard !generic.contains(type.lowercased()) else { return nil }
        guard SuggestionSanitizer.isAcceptableDocumentType(type) else { return nil }
        return type
    }

    private static func destinationKey(space: DocumentSpace, category: String, year: Int?) -> String {
        "\(space.rawValue)|\(category)|\(year.map(String.init) ?? "")"
    }

    private struct Accumulator {
        var space: DocumentSpace
        var category: String
        var year: Int?
        var documentType: String
        var isNewCategory: Bool = false
        var score: Double = 0
        var similarity: Double = 0
        var topicScore: Double = 0
        var reasons: [String] = []

        mutating func addReason(_ reason: String) {
            if !reasons.contains(reason) { reasons.append(reason) }
        }
    }
}

// MARK: - Text features

/// Remembers the words of each document, because every suggestion compares against the whole library.
public final class TokenCache: @unchecked Sendable {
    private struct Entry {
        let indexedAt: Date
        let tokens: Set<String>
    }

    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    public init() {}

    func tokens(of document: DocumentRecord) -> Set<String> {
        lock.lock()
        let cached = entries[document.id]
        lock.unlock()
        if let cached, cached.indexedAt == document.indexedAt { return cached.tokens }

        let text = [document.filename, document.title, document.notes, document.ocrText].joined(separator: "\n")
        let entry = Entry(indexedAt: document.indexedAt, tokens: TextFeatures.tokens(from: text))
        lock.lock()
        entries[document.id] = entry
        lock.unlock()
        return entry.tokens
    }
}

/// Public entry point for extracting a calendar year from document text.
public enum DocumentDateParser {
    public static func year(from text: String) -> Int? {
        FolderSchema.normalizedYear(TextFeatures.detectYear(from: text))
    }

    /// The document's own text decides, then the title and covering email, then the filename.
    public static func year(in document: DocumentRecord) -> Int? {
        year(from: document.ocrText)
            ?? year(from: [document.title, document.notes].joined(separator: "\n"))
            ?? year(from: filenameWithoutImportDate(document))
    }

    /// The date in front of a filename is the import day for Inbox files and for undated documents
    /// that were filed and sent back. That day says nothing about the document.
    private static func filenameWithoutImportDate(_ document: DocumentRecord) -> String {
        let filename = document.filename
        let importDay = FolderSchema.makeFilename(
            date: document.createdAt, documentType: "", shortTitle: "", pathExtension: ""
        ).prefix(10)
        guard FolderSchema.documentType(fromFilename: filename) == nil || filename.hasPrefix(importDay) else { return filename }
        return filename.replacingOccurrences(of: #"^\d{4}-\d{2}-\d{2}__"#, with: "", options: .regularExpression)
    }
}

enum TextFeatures {
    static let stopwords: Set<String> = [
        "de", "het", "een", "van", "en", "voor", "met", "op", "aan", "bij", "is", "te", "dat", "die",
        "the", "and", "for", "with", "from", "this", "that", "your", "you", "are", "was", "were",
        "geachte", "heer", "mevrouw", "beste", "vriendelijke", "groeten", "hoogachtend", "gelieve", "graag", "dank",
        "niet", "geen", "deze", "dit", "wij", "ons", "onze", "uw", "jouw", "jij", "zij", "hun", "zijn", "bent",
        "worden", "wordt", "werd", "hebben", "heeft", "hebt", "kan", "kunt", "kunnen", "zal", "zullen", "moet", "moeten",
        "door", "naar", "uit", "over", "ook", "als", "maar", "meer", "nog", "dan", "wel", "per", "tot", "tussen", "onder",
        "hier", "daar", "alle", "andere", "via", "indien", "volgens", "tijdens", "datum", "pagina", "nummer", "telefoon",
        "le", "la", "les", "des", "une", "un", "du", "au", "aux", "et", "pour", "dans",
        "pdf", "page", "www", "http", "https", "com", "be", "nl", "fr", "document", "import", "scan", "photo"
    ]

    static func tokens(from text: String) -> Set<String> {
        let lowered = text.lowercased()
        let parts = lowered.split { !$0.isLetter && !$0.isNumber }
        var result = Set<String>()
        for part in parts {
            let token = String(part)
            guard token.count >= 3, !stopwords.contains(token) else { continue }
            result.insert(token)
            // Keep short alphanumeric codes like KBC, BTW if length 3+
        }
        if let sender = senderToken(from: text) { result.insert(sender) }
        return result
    }

    /// `sender:engie.be` from the "Van:" line of an imported email. Private mail providers say
    /// nothing about the document, so they are skipped.
    static func senderToken(from text: String) -> String? {
        let pattern = #"(?m)^Van: .*@([A-Za-z0-9.-]+\.[A-Za-z]{2,})"#
        guard let domain = matches(pattern, in: text).first?.lowercased() else { return nil }
        let privateProviders: Set<String> = [
            "gmail.com", "googlemail.com", "hotmail.com", "hotmail.be", "outlook.com", "outlook.be", "live.be", "live.com",
            "msn.com", "yahoo.com", "icloud.com", "me.com", "telenet.be", "skynet.be", "proximus.be", "proton.me", "protonmail.com",
        ]
        return privateProviders.contains(domain) ? nil : "sender:\(domain)"
    }

    static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let inter = a.intersection(b).count
        let union = a.union(b).count
        guard union > 0 else { return 0 }
        return Double(inter) / Double(union)
    }

    /// Pull a calendar year from document text using real date patterns (BE/EU + ISO).
    static func detectYear(from fullText: String) -> Int? {
        // A validity end date says when the document stops counting, not when it was made.
        let text = fullText.replacingOccurrences(
            of: #"(?i)(?:geldig\s+tot(?:\s+en\s+met)?|valable\s+jusqu.au|valid\s+until)\s*:?\s*[\d./-]+"#,
            with: " ",
            options: .regularExpression
        )
        let current = Calendar.current.component(.year, from: Date())
        let range = 1990...(current + 1)
        var scores: [Int: Int] = [:]

        func consider(_ year: Int, weight: Int = 1) {
            guard range.contains(year) else { return }
            scores[year, default: 0] += weight
        }

        // Explicit tax-year phrases (Belgian)
        let phrasePatterns = [
            #"aanslagjaar\s*[:=]?\s*((?:19|20)\d{2})"#,
            #"inkomstenjaar\s*[:=]?\s*((?:19|20)\d{2})"#,
            #"boekjaar\s*[:=]?\s*((?:19|20)\d{2})"#,
            #"fiscal(?:e)?\s+jaar\s*[:=]?\s*((?:19|20)\d{2})"#,
            #"tax\s*year\s*[:=]?\s*((?:19|20)\d{2})"#,
            #"jaar\s*[:=]?\s*((?:19|20)\d{2})"#
        ]
        for pattern in phrasePatterns {
            for match in matches(pattern, in: text) {
                if let y = Int(match) { consider(y, weight: 5) }
            }
        }

        // ISO: 2024-03-15 or 2024/03/15
        for match in matches(#"\b((?:19|20)\d{2})[-/.](0?[1-9]|1[0-2])[-/.](0?[1-9]|[12]\d|3[01])\b"#, in: text) {
            if let y = Int(match) { consider(y, weight: 3) }
        }

        // EU/BE: 15.03.2024 / 15-03-2024 / 15/03/2024
        for match in matches(#"\b(?:0?[1-9]|[12]\d|3[01])[-/.](0?[1-9]|1[0-2])[-/.]((?:19|20)\d{2})\b"#, in: text) {
            if let y = Int(match) { consider(y, weight: 3) }
        }

        // Month-year: 03/2024 or 03.2024
        for match in matches(#"\b(0?[1-9]|1[0-2])[-/.]((?:19|20)\d{2})\b"#, in: text) {
            if let y = Int(match) { consider(y, weight: 2) }
        }

        // Standalone years (weaker). 2000-2060 followed by "Antwerpen" is a postcode.
        for match in matches(#"\b((?:19|20)\d{2})\b(?!\s+Antwerpen)"#, in: text) {
            if let y = Int(match) { consider(y, weight: 1) }
        }

        return scores.max(by: { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return lhs.key < rhs.key
        })?.key
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { result in
            // Prefer the last capture group when present (often the year).
            let group = result.numberOfRanges > 1 ? result.numberOfRanges - 1 : 0
            guard let swiftRange = Range(result.range(at: group), in: text) else { return nil }
            return String(text[swiftRange])
        }
    }

    /// Distinctive tokens worth remembering for learning (rarer / longer preferred).
    static func learningTokens(from text: String, limit: Int = 24) -> [String] {
        let all = Array(tokens(from: text))
        return all
            .sorted { lhs, rhs in
                if lhs.hasPrefix("sender:") != rhs.hasPrefix("sender:") { return lhs.hasPrefix("sender:") }
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs < rhs
            }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - Tag cues (Belgian + common document labels)

private enum TagCues {
    struct Cue {
        let terms: [Term]
        let label: String
    }

    static let cues: [Cue] = [
        Cue(terms: ["*factuur", "*facturen", "invoice"], label: "Factuur"),
        Cue(terms: ["*creditnota*", "credit note", "creditnote"], label: "Creditnota"),
        Cue(terms: ["btw", "vat"], label: "BTW"),
        Cue(terms: ["rsvz"], label: "RSVZ"),
        Cue(terms: ["rsz"], label: "RSZ"),
        Cue(terms: ["*aanslagbiljet*", "*belastingaangifte*", "*personenbelasting*", "belasting", "tax"], label: "Belasting"),
        Cue(terms: ["*verzekering*", "polis", "insurance"], label: "Verzekering"),
        Cue(terms: ["*loonfiche*", "*loonbrief*", "payslip"], label: "Loonfiche"),
        Cue(terms: ["*jaarrekening*", "balans"], label: "Jaarrekening"),
        Cue(terms: ["*identiteitskaart*", "eid", "paspoort", "*rijbewijs*"], label: "Identiteit"),
        Cue(terms: ["*bankafschrift*", "*rekeninguittreksel*", "bank"], label: "Bank"),
        Cue(terms: ["huur", "*huurcontract*", "*huurovereenkomst*", "*hypotheek*"], label: "Huur"),
        Cue(terms: ["contract", "*overeenkomst", "agreement"], label: "Contract"),
        Cue(terms: ["fluvius", "engie", "luminus", "*elektriciteit*", "*aardgas*"], label: "Nuts"),
        Cue(terms: ["fod", "financien", "finances"], label: "FOD"),
    ]
}

// MARK: - Reject OCR junk (Cyrillic, reference codes, ALL-CAPS fragments)

/// Filters category / type / title suggestions so garbage OCR never becomes a folder or filename.
public enum SuggestionSanitizer {
    public static let knownAcronyms: Set<String> = [
        "BTW", "VAT", "RSZ", "RSVZ", "IBAN", "KBC", "EID", "FOD", "BV", "NV", "ASBL",
        "VZW", "DIV", "PDF", "SPF", "ONSS", "BE", "EU", "BTWBE"
    ]

    public static func isAcceptableLabel(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 48 else { return false }
        if !isMostlyLatin(trimmed) { return false }
        if looksLikeReferenceCode(trimmed) { return false }
        if looksLikeMixedCaseJunk(trimmed) { return false }
        return true
    }

    public static func isAcceptablePhrase(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 80 else { return false }
        if !isMostlyLatin(trimmed) { return false }
        if looksLikeAllCapsJunk(trimmed) { return false }
        let words = trimmed.split { $0.isWhitespace || $0 == "-" || $0 == "_" }.map(String.init)
        if words.contains(where: { looksLikeReferenceCode($0) || looksLikeMixedCaseJunk($0) }) {
            return false
        }
        return true
    }

    public static func isAcceptableCategory(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.lowercased() != "misc" else { return false }
        if DefaultTaxonomy.personalCategories.contains(trimmed) || DefaultTaxonomy.bvCategories.contains(trimmed) {
            return true
        }
        return isAcceptableLabel(trimmed) && !looksLikeAllCapsJunk(trimmed)
    }

    public static func isAcceptableDocumentType(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let generic: Set<String> = ["import", "scan", "drop", "photo", "file", "untitled"]
        if generic.contains(trimmed.lowercased()) { return false }
        if knownAcronyms.contains(trimmed.uppercased()) { return true }
        return isAcceptableLabel(trimmed)
    }

    /// Truncated OCR leftovers like "or Btw Doeleinden Bij Aanvang…".
    public static func looksLikeOCRFragment(_ text: String, filenameTitle: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let leftovers = ["or ", "and ", "the ", "van ", "de ", "het ", "tot ", "voor ", "bij "]
        if leftovers.contains(where: { lower.hasPrefix($0) }), filenameTitle.count > trimmed.count {
            return true
        }
        let fileLower = filenameTitle.lowercased()
        if fileLower.count >= 12, lower.count >= 8, fileLower.contains(lower), fileLower != lower {
            return true
        }
        return false
    }

    /// Basic Latin + Latin-1 Supplement + Latin Extended-A/B. Avoids `Unicode.Scalar.Properties.script`.
    public static func isLatinScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0000...0x007F,
             0x0080...0x00FF,
             0x0100...0x017F,
             0x0180...0x024F:
            return true
        default:
            return false
        }
    }

    public static func isMostlyLatin(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        if letters.isEmpty {
            return text.contains(where: \.isNumber)
        }
        let latin = letters.filter { $0.unicodeScalars.allSatisfy(isLatinScalar) }
        return Double(latin.count) / Double(letters.count) >= 0.85
    }

    public static func looksLikeReferenceCode(_ token: String) -> Bool {
        let compact = token.replacingOccurrences(of: " ", with: "")
        let letters = compact.filter(\.isLetter).count
        let digits = compact.filter(\.isNumber).count
        return letters >= 2 && digits >= 2 && compact.count <= 16
    }

    public static func looksLikeMixedCaseJunk(_ token: String) -> Bool {
        let letters = token.filter(\.isLetter)
        guard letters.count >= 4, token.contains(where: \.isNumber) else { return false }
        var changes = 0
        var previous: Bool?
        for character in letters {
            let upper = character.isUppercase
            if let previous, previous != upper { changes += 1 }
            previous = upper
        }
        return changes >= 2
    }

    public static func looksLikeAllCapsJunk(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty }
        guard words.count >= 2 else { return false }
        let shortCaps = words.filter { word in
            let letters = word.filter(\.isLetter)
            guard letters.count >= 2, letters.count <= 4, word == word.uppercased() else { return false }
            return !knownAcronyms.contains(word.uppercased())
        }
        return shortCaps.count >= 2 && shortCaps.count == words.count
    }
}
