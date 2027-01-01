import Foundation

/// Builds short, human-readable titles from filenames and OCR text.
public enum DocumentTitleGenerator {
    /// Prefer OCR when it yields a clear subject; otherwise clean the source filename.
    public static func makeTitle(
        originalFilename: String,
        filename: String,
        ocrText: String = "",
        documentType: String? = nil
    ) -> String {
        let source = originalFilename.isEmpty ? filename : originalFilename
        let fromFile = titleFromFilename(source, documentType: documentType)
        if let subject = emailSubject(in: ocrText) { return subject }
        if let fromOCR = titleFromOCR(ocrText, hintType: documentType), !fromOCR.isEmpty {
            if SuggestionSanitizer.isAcceptablePhrase(fromOCR),
               !SuggestionSanitizer.looksLikeOCRFragment(fromOCR, filenameTitle: fromFile) {
                return fromOCR
            }
        }
        return fromFile
    }

    public static func titleFromFilename(_ filename: String, documentType: String? = nil) -> String {
        var base = (filename as NSString).deletingPathExtension
        base = stripSecretaryFilenamePrefix(base)
        base = base
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Drop trailing noise like scan001, copy, final
        let noise = ["copy", "final", "scan", "img", "image", "photo", "document", "doc", "file", "untitled"]
        var words = base.split(separator: " ").map(String.init)
        while let last = words.last?.lowercased(),
              noise.contains(last) || last.range(of: #"^\d{3,}$"#, options: .regularExpression) != nil {
            words.removeLast()
        }

        var title = words.joined(separator: " ")
        if title.isEmpty {
            title = documentType.map { prettyType($0) } ?? "Document"
        }
        return String(title.prefix(72)).trimmingCharacters(in: .whitespacesAndNewlines).capitalizedWords
    }

    /// First short OCR line that looks like an issuer / correspondent name.
    public static func correspondentHint(from ocrText: String) -> String? {
        if let sender = emailField("Van", in: ocrText) {
            let name = sender.components(separatedBy: "<")[0].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            return name.isEmpty || name.contains("@") ? nil : String(name.prefix(48))
        }
        let lines = ocrText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count >= 4 && $0.count <= 90 }
            .prefix(6)

        let issuer = lines.first { line in
            let lower = line.lowercased()
            if lower.range(of: #"^\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}$"#, options: .regularExpression) != nil {
                return false
            }
            if lower.contains("page ") || lower.hasPrefix("http") { return false }
            // Salutations and the header lines of imported emails are not an issuer.
            let openings = ["geachte", "beste ", "dear ", "van:", "aan:", "onderwerp", "ontvangen", "betreft", "datum"]
            if openings.contains(where: lower.hasPrefix) { return false }
            let blocked: Set<String> = [
                "factuur", "invoice", "creditnota", "btw", "vat", "totaal", "total",
                "aanslagbiljet", "verzekering", "polis"
            ]
            if blocked.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") }) { return false }
            guard SuggestionSanitizer.isAcceptablePhrase(line) else { return false }
            // "Loonbrief" or "Huurovereenkomst hoofdverblijfplaats" names the document, not its sender.
            if documentName(in: line)?.position == 0 { return false }
            // Labelled fields, addresses and sentences are not names.
            if line.contains(":") || line.filter(\.isNumber).count >= 4 { return false }
            let letters = line.filter(\.isLetter).count
            return letters >= 4 && line.count <= 48 && line.split(separator: " ").count <= 6
        }
        guard let issuer else { return nil }
        return String(issuer.prefix(48)).capitalizedWords
    }

    /// Subject of an email that was imported as text.
    static func emailSubject(in text: String) -> String? {
        guard let subject = emailField("Onderwerp", in: text), SuggestionSanitizer.isAcceptablePhrase(subject) else { return nil }
        return String(subject.prefix(72))
    }

    /// A field from the header `MailIngestService` puts above the text of an imported email.
    private static func emailField(_ name: String, in text: String) -> String? {
        guard text.hasPrefix("Van: ") else { return nil }
        return text.components(separatedBy: "\n").prefix(3)
            .first { $0.hasPrefix("\(name): ") }
            .map { String($0.dropFirst(name.count + 2)) }
    }

    private static let documentNames: [(pattern: String, name: String)] = [
        (#"\baanslagbiljet\b"#, "Aanslagbiljet"),
        (#"\bpersonenbelasting\b"#, "Personenbelasting"),
        (#"\bbtw-?aangifte\b"#, "Btw-aangifte"),
        (#"\b\w*factuur\b|\binvoice\b"#, "Factuur"),
        (#"\bcreditnota\b|\bcredit\s*note\b"#, "Creditnota"),
        (#"\bofferte\b"#, "Offerte"),
        (#"\bverzekeringsbewijs\b"#, "Verzekeringsbewijs"),
        (#"\bpolis\b|\bverzekeringspolis\b|\binsurance\s*policy\b"#, "Verzekeringspolis"),
        (#"\bbankafschrift\b|\brekeninguittreksel\b|\baccount\s*statement\b"#, "Rekeninguittreksel"),
        (#"\bloonfiche\b|\bloonbrief\b|\bpayslip\b"#, "Loonfiche"),
        (#"\bjaarrekening\b"#, "Jaarrekening"),
        (#"\bhuurcontract\b|\bhuurovereenkomst\b"#, "Huurcontract"),
        (#"\bidentiteitskaart\b|\beID\b"#, "Identiteitskaart"),
        (#"\brijbewijs\b"#, "Rijbewijs"),
        (#"\bpaspoort\b|\bpassport\b"#, "Paspoort"),
        (#"\bkeuringsbewijs\b|\bkeuring\b"#, "Keuring"),
        (#"\bschoolrekening\b"#, "Schoolrekening"),
        (#"\bboekingsbevestiging\b"#, "Boekingsbevestiging"),
        (#"\bdienstverleningsovereenkomst\b"#, "Dienstverleningsovereenkomst"),
        (#"\b\w*overeenkomst\b|\bcontract\b"#, "Overeenkomst"),
        (#"\bnotulen\b"#, "Notulen"),
        (#"\bstatuten\b"#, "Statuten"),
    ]

    /// The document name mentioned first, with its offset.
    private static func documentName(in text: String) -> (name: String, position: Int)? {
        documentNames
            .compactMap { entry -> (name: String, position: Int)? in
                guard let range = text.range(of: entry.pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
                return (entry.name, text.distance(from: text.startIndex, to: range.lowerBound))
            }
            .min { $0.position < $1.position }
    }

    public static func titleFromOCR(_ text: String, hintType: String? = nil) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { return nil }

        // Further down, other document types get mentioned in passing.
        let subject = documentName(in: String(trimmed.prefix(800)))?.name

        let issuer = correspondentHint(from: text)

        if let subject, let issuer {
            let cleanIssuer = issuer.capitalizedWords
            if !cleanIssuer.localizedCaseInsensitiveContains(subject) {
                return String("\(subject) — \(cleanIssuer)".prefix(72))
            }
            return subject
        }
        if let subject { return subject }
        if let hintType, hintType != "document", hintType != "import", hintType != "scan", hintType != "drop" {
            if let issuer {
                return String("\(prettyType(hintType)) — \(issuer.capitalizedWords)".prefix(72))
            }
            return prettyType(hintType)
        }
        if let issuer, issuer.split(separator: " ").count <= 6 {
            return String(issuer.prefix(72)).capitalizedWords
        }
        return nil
    }

    /// True when the stored title still looks like a raw import/filename stub.
    public static func looksGeneric(_ title: String, filename: String, originalFilename: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.isEmpty || t == "document" || t == "import" || t == "scan" || t == "drop" || t == "photo" {
            return true
        }
        let fromFile = titleFromFilename(originalFilename.isEmpty ? filename : originalFilename).lowercased()
        return t == fromFile || t == DocumentRecord.defaultTitle(from: filename).lowercased()
    }

    private static func stripSecretaryFilenamePrefix(_ base: String) -> String {
        var value = base
        value = value.replacingOccurrences(
            of: #"^\d{4}-\d{2}-\d{2}__"#,
            with: "",
            options: .regularExpression
        )
        // type__title
        if let range = value.range(of: #"^[a-z0-9-]+__"#, options: [.regularExpression, .caseInsensitive]) {
            value = String(value[range.upperBound...])
        }
        return value
    }

    private static func prettyType(_ type: String) -> String {
        type
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .capitalizedWords
    }
}

private extension String {
    /// Capitalizes plain and ALL-CAPS words. Mixed case ("Sint-Lucas"), short acronyms ("KBC") and
    /// Dutch connecting words ("Praktijk voor logopedie") stay as they are.
    var capitalizedWords: String {
        let connecting: Set<String> = ["van", "de", "der", "den", "het", "voor", "tot", "en", "te", "op", "in", "of", "met", "vzw"]
        return split(separator: " ")
            .enumerated()
            .map { index, part -> String in
                let word = String(part)
                if index > 0, connecting.contains(word) { return word }
                if word.count <= 4, word.uppercased() == word { return word }
                let rest = word.uppercased() == word ? word.dropFirst().lowercased() : String(word.dropFirst())
                return word.prefix(1).uppercased() + rest
            }
            .joined(separator: " ")
    }
}
