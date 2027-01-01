import Foundation

/// Who the library belongs to. Used to tell company paperwork from private paperwork.
public struct OwnerProfile: Equatable, Sendable {
    public var companyNames: [String]
    public var companyNumbers: [String]

    public static let empty = OwnerProfile(companyNames: [], companyNumbers: [])

    public init(companyNames: [String], companyNumbers: [String]) {
        self.companyNames = companyNames
        self.companyNumbers = companyNumbers
    }

    public var isConfigured: Bool {
        !nameTerms.isEmpty || !normalizedNumbers.isEmpty
    }

    enum Evidence: Equatable {
        /// The configured company is named in the document.
        case company
        /// No profile, but the document is addressed to a company, has two enterprise numbers, or
        /// uses business-only VAT wording.
        case likelyCompany
        /// A profile is configured and the company is not mentioned.
        case personal
        case unknown
    }

    func evidence(in documentText: String) -> Evidence {
        let text = NormalizedText(documentText)
        guard !text.value.isEmpty else { return .unknown }
        let numbers = EnterpriseNumber.all(in: documentText)
        if isConfigured {
            let mentioned = text.containsAny(nameTerms) || !numbers.isDisjoint(with: normalizedNumbers)
            return mentioned ? .company : .personal
        }
        let isAddressedToCompany = documentText.range(of: Self.companyAddressee, options: .regularExpression) != nil
        if numbers.count >= 2 || isAddressedToCompany || text.containsAny(Self.businessVATWording) { return .likelyCompany }
        return .unknown
    }

    private var normalizedNumbers: Set<String> {
        Set(companyNumbers.compactMap(EnterpriseNumber.normalize))
    }

    private var nameTerms: [Term] {
        companyNames.compactMap { name in
            let legalForms: Set<String> = ["bv", "bvba", "nv", "cv", "vof", "commv", "vzw", "srl", "sa"]
            var words = NormalizedText(name).value.split(separator: " ").map(String.init)
            while let last = words.last, legalForms.contains(last) { words.removeLast() }
            let core = words.joined(separator: " ")
            return core.count >= 3 ? Term(core) : nil
        }
    }

    private static let companyAddressee =
        #"(?i:klant|verzekeringnemer|bestemmeling|t\.a\.v\.|aan)[ :]+[^\n]{2,50}\b(?:BV|BVBA|NV|CV|VOF|CommV|SRL)\b"#

    private static let businessVATWording: [Term] = [
        "btw verlegd", "verlegging van heffing", "medecontractant", "intracommunautaire levering", "reverse charge",
    ]
}

/// Belgian enterprise / VAT numbers (`BE 0123.456.789`).
enum EnterpriseNumber {
    static func all(in text: String) -> Set<String> {
        let pattern = #"\bBE[\s.]?[01]\d{3}[.\s]?\d{3}[.\s]?\d{3}\b|\b[01]\d{3}\.\d{3}\.\d{3}\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return Set(regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).flatMap { normalize(String(text[$0])) }
        })
    }

    static func normalize(_ raw: String) -> String? {
        let digits = raw.filter { $0.isASCII && $0.isNumber }
        if digits.count == 9 { return "0" + digits }
        return digits.count == 10 ? digits : nil
    }
}
