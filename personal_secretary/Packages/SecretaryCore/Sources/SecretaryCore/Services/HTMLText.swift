import Foundation

/// Minimal HTML → text for email bodies. Never loads remote content.
enum HTMLText {
    static func plainText(from html: String) -> String {
        var text = html
        let steps: [(String, String)] = [
            (#"(?is)<(style|script|head)\b.*?</\1\s*>"#, " "),
            (#"(?s)<!--.*?-->"#, " "),
            (#"\s+"#, " "),
            (#"(?i)<\s*(?:br|/p|/div|/tr|/li|/h[1-6])\b[^>]*>"#, "\n"),
            (#"(?i)</t[dh]\s*>"#, " "),
            (#"<[^>]*>"#, ""),
        ]
        for (pattern, replacement) in steps {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        text = decodeEntities(text)
        return text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&"), let regex = try? NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);"#) else {
            return text
        }
        var result = ""
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) {
            guard let whole = Range(match.range, in: text), let name = Range(match.range(at: 1), in: text) else { continue }
            result += text[cursor..<whole.lowerBound]
            result += decoded(String(text[name])) ?? String(text[whole])
            cursor = whole.upperBound
        }
        return result + text[cursor...]
    }

    private static func decoded(_ entity: String) -> String? {
        if entity.hasPrefix("#") {
            let isHex = entity.lowercased().hasPrefix("#x")
            let code = UInt32(entity.dropFirst(isHex ? 2 : 1), radix: isHex ? 16 : 10)
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        return named[entity]
    }

    private static let named: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "euro": "€",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë", "iuml": "ï", "ouml": "ö", "uuml": "ü", "auml": "ä",
        "agrave": "à", "aacute": "á", "oacute": "ó", "ccedil": "ç", "Eacute": "É",
        "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "hellip": "…", "bull": "•", "deg": "°", "copy": "©",
    ]
}
