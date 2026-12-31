import Foundation

/// Lowercased, accent-free text with single spaces between words, padded with a space at both ends.
/// Word boundaries are plain spaces, so every kind of term match is a substring search.
struct NormalizedText: Sendable {
    private(set) var value: String

    init(_ raw: String) {
        // PDF line wrapping splits long Dutch compounds: "verzeke-\nringspolis".
        let unwrapped = raw.replacingOccurrences(
            of: #"(\p{L})-[ \t]*\r?\n[ \t]*(\p{Ll})"#,
            with: "$1$2",
            options: .regularExpression
        )
        let folded = unwrapped.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "nl_BE"))
        let words = folded.lowercased().split { !$0.isLetter && !$0.isNumber }
        value = words.isEmpty ? "" : " " + words.joined(separator: " ") + " "
    }

    func contains(_ term: Term) -> Bool {
        value.contains(term.needle)
    }

    func containsAny(_ terms: [Term]) -> Bool {
        terms.contains(where: contains)
    }

    func removing(_ terms: [Term]) -> NormalizedText {
        var copy = self
        for term in terms where copy.value.contains(term.needle) {
            copy.value = copy.value.replacingOccurrences(of: term.needle, with: " ")
        }
        return copy
    }
}

/// A word or phrase to look for. `*` marks an open end, which is how Dutch compounds are matched:
/// `*verzekering*` finds "autoverzekering" and "verzekeringsattest", `huur*` does not find "verhuur".
struct Term: ExpressibleByStringLiteral, Sendable {
    let needle: String

    init(_ pattern: String) {
        let core = NormalizedText(pattern).value.trimmingCharacters(in: .whitespaces)
        needle = (pattern.hasPrefix("*") ? "" : " ") + core + (pattern.hasSuffix("*") ? "" : " ")
    }

    init(stringLiteral value: String) {
        self.init(value)
    }
}
