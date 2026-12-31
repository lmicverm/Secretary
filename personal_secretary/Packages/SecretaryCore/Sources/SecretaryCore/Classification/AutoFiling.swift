import Foundation

/// How a document got its current place.
public enum FilingState: String, Codable, Sendable {
    /// Still in the Inbox, or filed / confirmed by the user.
    case manual
    /// Filed by Secretary and not confirmed yet.
    case automatic
    /// The user undid an automatic filing. Never file this one automatically again.
    case declined
}

/// Library-wide automation preferences. Stored inside the library so Mac and iPhone agree.
public struct AutomationSettings: Codable, Equatable, Sendable {
    public var autoFile = true
    /// Keep emails without usable attachments as text documents.
    public var importEmailText = true
    public var companyName = ""
    public var companyNumber = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        autoFile = try values.decodeIfPresent(Bool.self, forKey: .autoFile) ?? true
        importEmailText = try values.decodeIfPresent(Bool.self, forKey: .importEmailText) ?? true
        companyName = try values.decodeIfPresent(String.self, forKey: .companyName) ?? ""
        companyNumber = try values.decodeIfPresent(String.self, forKey: .companyNumber) ?? ""
    }

    /// Several names or numbers may be entered, separated by commas.
    public var owner: OwnerProfile {
        func list(_ text: String) -> [String] {
            text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return OwnerProfile(companyNames: list(companyName), companyNumbers: list(companyNumber))
    }

    static func url(libraryRoot: URL) -> URL {
        libraryRoot.appendingPathComponent(FolderSchema.metaFolder).appendingPathComponent("automation.json")
    }

    static func load(libraryRoot: URL) -> AutomationSettings {
        guard let data = try? Data(contentsOf: url(libraryRoot: libraryRoot)),
              let settings = try? JSONDecoder().decode(AutomationSettings.self, from: data) else {
            return AutomationSettings()
        }
        return settings
    }

    func save(libraryRoot: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.url(libraryRoot: libraryRoot), options: .atomic)
    }
}

/// Decides whether the best suggestion is safe to apply without asking.
public enum AutoFilingPolicy {
    /// Roughly one decisive word in the title or letterhead, or several in the text.
    public static let minimumScore = 3.5
    /// Required lead over the best suggestion for a different folder.
    public static let minimumLead = 1.25

    public enum Decision: Equatable, Sendable {
        case file(ClassificationSuggestion)
        case review(String)
    }

    public static func decide(_ suggestions: [ClassificationSuggestion]) -> Decision {
        guard let best = suggestions.max(by: { $0.score < $1.score }) else {
            return .review("No matching folder")
        }
        guard best.score >= minimumScore else { return .review("Not enough evidence for \(best.destinationLabel)") }
        let rival = suggestions
            .filter { $0.space != best.space || $0.category != best.category }
            .max { $0.score < $1.score }
        if let rival, best.score - rival.score < minimumLead {
            return .review("Could be \(best.destinationLabel) or \(rival.destinationLabel)")
        }
        return .file(best)
    }
}

public enum AutoFilingOutcome: Equatable, Sendable {
    case filed(DocumentRecord)
    case needsReview(String)
}
