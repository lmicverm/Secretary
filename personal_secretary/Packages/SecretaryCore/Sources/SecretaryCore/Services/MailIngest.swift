import Foundation

/// Where emails come from. `AgentMailInbox` in the app, a fake in tests.
public protocol MailSource: Sendable {
    func messages(pageToken: String?) async throws -> AgentMailClient.MessagePage
    func message(id: String) async throws -> AgentMailClient.Message
    func attachment(id: String, messageId: String) async throws -> (Data, String?)
}

public struct AgentMailInbox: MailSource {
    public let client: AgentMailClient
    public let inboxId: String

    public init(client: AgentMailClient, inboxId: String) {
        self.client = client
        self.inboxId = inboxId
    }

    public func messages(pageToken: String?) async throws -> AgentMailClient.MessagePage {
        try await client.listMessages(inboxId: inboxId, pageToken: pageToken)
    }

    public func message(id: String) async throws -> AgentMailClient.Message {
        try await client.message(inboxId: inboxId, messageId: id)
    }

    public func attachment(id: String, messageId: String) async throws -> (Data, String?) {
        try await client.downloadAttachment(inboxId: inboxId, messageId: messageId, attachmentId: id)
    }
}

/// Result of an ingest operation with success/skip/error counts.
public struct MailIngestResult: Sendable {
    public var importedIDs: [String] = []
    public var skippedDuplicate: Int = 0
    public var skippedUnsupported: Int = 0
    public var errors: [String] = []

    public init() {}

    public var imported: Int { importedIDs.count }
    public var hasErrors: Bool { !errors.isEmpty }

    public var summary: String {
        var parts: [String] = []
        if imported > 0 { parts.append("\(imported) imported") }
        if skippedDuplicate > 0 { parts.append("\(skippedDuplicate) skipped (duplicate)") }
        if skippedUnsupported > 0 { parts.append("\(skippedUnsupported) skipped (unsupported type)") }
        if !errors.isEmpty { parts.append("\(errors.count) error(s)") }
        return parts.isEmpty ? "No new mail" : parts.joined(separator: ", ")
    }
}

/// Reads new emails into the library Inbox: attachments as files, and emails without a usable
/// attachment as text documents. The email itself is kept in the notes of every attachment.
public struct MailIngestService: Sendable {
    /// A message that keeps failing on the server side is dropped after this many tries.
    static let maxAttempts = 5
    private static let maxPages = 10

    public init() {}

    public func ingestNewMail(into library: DocumentLibrary) async throws -> MailIngestResult {
        guard let apiKey = MailboxSettings.apiKey, let inboxId = MailboxSettings.inboxId else {
            throw AgentMailClient.AgentMailError.notConfigured
        }
        return try await ingestNewMail(
            from: AgentMailInbox(client: AgentMailClient(apiKey: apiKey), inboxId: inboxId),
            into: library
        )
    }

    public func ingestNewMail(from source: MailSource, into library: DocumentLibrary) async throws -> MailIngestResult {
        let processed = ProcessedMailStore(libraryRoot: library.rootURL)
        let contentHashes = ContentHashStore(libraryRoot: library.rootURL)
        var result = MailIngestResult()
        var pageToken: String?

        for _ in 0..<Self.maxPages {
            let page = try await source.messages(pageToken: pageToken)
            for summary in page.messages where !processed.contains(summary.messageId) && !summary.isOutgoing {
                do {
                    try await ingest(summary, from: source, into: library, hashes: contentHashes, result: &result)
                    processed.mark(summary.messageId)
                } catch {
                    let label = summary.subject ?? summary.from ?? "email"
                    // Offline or rate limited: try again next time, for as long as it takes.
                    let gaveUp = Self.countsAsAttempt(error)
                        && processed.recordFailure(summary.messageId) >= Self.maxAttempts
                    if gaveUp { processed.mark(summary.messageId) }
                    result.errors.append("\(label): \(error.localizedDescription)\(gaveUp ? " Gave up after \(Self.maxAttempts) tries." : "")")
                }
            }
            guard let next = page.nextPageToken, !next.isEmpty else { break }
            pageToken = next
        }
        return result
    }

    private func ingest(
        _ summary: AgentMailClient.MessageSummary,
        from source: MailSource,
        into library: DocumentLibrary,
        hashes: ContentHashStore,
        result: inout MailIngestResult
    ) async throws {
        let message = try await source.message(id: summary.messageId)
        let attachments = (message.attachments ?? summary.attachments ?? []).filter { !Self.isDecoration($0) }
        let usable = attachments.filter(Self.isSupported)
        let subject = Self.cleanSubject(message.subject ?? summary.subject ?? "")
        let header = Self.header(message, subject: subject)
        let body = message.body
        var firstError: Error?

        for attachment in usable {
            do {
                let (data, downloadedName) = try await source.attachment(id: attachment.attachmentId, messageId: summary.messageId)
                let hash = ContentHasher.sha256(of: data)
                if hashes.contains(hash) {
                    result.skippedDuplicate += 1
                    continue
                }
                let name = downloadedName ?? attachment.filename ?? "attachment"
                let hint = (name as NSString).deletingPathExtension
                let record = try library.importData(
                    data,
                    filenameHint: subject.isEmpty ? hint : "\(subject)-\(hint)",
                    pathExtension: Self.pathExtension(name: name, attachment: attachment),
                    notes: body.isEmpty ? header : "\(header)\n\n\(body.prefix(1_500))"
                )
                hashes.mark(hash)
                result.importedIDs.append(record.id)
            } catch {
                firstError = firstError ?? error
            }
        }
        // The other attachments are in; the retry skips them by content hash.
        if let firstError { throw firstError }
        result.skippedUnsupported += attachments.count - usable.count

        guard usable.isEmpty, library.automation.importEmailText, !body.isEmpty else { return }
        let data = Data("\(header)\n\n\(body)\n".utf8)
        let hash = ContentHasher.sha256(of: data)
        guard !hashes.contains(hash) else {
            result.skippedDuplicate += 1
            return
        }
        let title = subject.isEmpty ? "E-mail" : String(subject.prefix(72))
        let record = try library.importData(data, filenameHint: title, pathExtension: "txt", title: title)
        hashes.mark(hash)
        result.importedIDs.append(record.id)
    }

    // MARK: - Message text

    private static func header(_ message: AgentMailClient.Message, subject: String) -> String {
        var lines: [String] = []
        if let from = message.from { lines.append("Van: \(from)") }
        if !subject.isEmpty { lines.append("Onderwerp: \(subject)") }
        if let day = message.day { lines.append("Ontvangen: \(day)") }
        return lines.joined(separator: "\n")
    }

    /// Drops reply / forward prefixes, including the Dutch ones Outlook adds.
    static func cleanSubject(_ raw: String) -> String {
        raw.replacingOccurrences(
            of: #"(?i)^(?:\s*(?:fwd?|re|antw|doorst|tr|wg)\s*:\s*)+"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func countsAsAttempt(_ error: Error) -> Bool {
        switch error {
        case AgentMailClient.AgentMailError.apiError(let code, _), AgentMailClient.AgentMailError.httpStatus(let code):
            return ![401, 403, 408, 429].contains(code)
        default:
            return !(error is URLError)
        }
    }

    // MARK: - Attachment types

    private static let supportedExtensions: Set<String> = [
        "pdf",
        "jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "gif", "webp",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "odt", "ods", "odp",
        "rtf", "txt", "csv",
        "pages", "numbers", "keynote",
    ]

    /// Logos, signatures and tracking pixels. Only images qualify: a PDF called
    /// "logopedie-attest" or "signature-page" is a document.
    static func isDecoration(_ attachment: AgentMailClient.AttachmentMeta) -> Bool {
        let filename = (attachment.filename ?? "").lowercased()
        let contentType = (attachment.contentType ?? "").lowercased()
        let ext = (filename as NSString).pathExtension
        let isImage = contentType.hasPrefix("image/") || ["png", "jpg", "jpeg", "gif", "webp", "svg"].contains(ext)
        guard isImage else {
            return filename.isEmpty && attachment.contentDisposition?.lowercased() == "inline"
        }
        if filename.isEmpty || filename.hasPrefix("image0") { return true }
        let words = ["signature", "handtekening", "logo", "banner", "footer", "header", "spacer", "pixel", "tracking", "unsubscribe", "icon"]
        return words.contains(where: filename.contains)
    }

    static func isSupported(_ attachment: AgentMailClient.AttachmentMeta) -> Bool {
        let ext = ((attachment.filename ?? "") as NSString).pathExtension.lowercased()
        if supportedExtensions.contains(ext) { return true }
        let contentType = (attachment.contentType ?? "").lowercased()
        if contentType == "application/pdf" { return true }
        if contentType.hasPrefix("image/") { return !contentType.contains("svg") }
        return ["word", "excel", "powerpoint", "spreadsheet", "presentation", "document"].contains(where: contentType.contains)
    }

    private static func pathExtension(name: String, attachment: AgentMailClient.AttachmentMeta) -> String {
        for candidate in [name, attachment.filename ?? ""] {
            let ext = (candidate as NSString).pathExtension.lowercased()
            if !ext.isEmpty { return ext }
        }
        let contentType = (attachment.contentType ?? "").lowercased()
        let known = [
            ("pdf", "pdf"), ("jpeg", "jpg"), ("jpg", "jpg"), ("png", "png"), ("heic", "heic"), ("tiff", "tiff"),
            ("gif", "gif"), ("webp", "webp"), ("word", "docx"), ("excel", "xlsx"), ("spreadsheet", "xlsx"),
            ("powerpoint", "pptx"), ("presentation", "pptx"),
        ]
        return known.first { contentType.contains($0.0) }?.1 ?? "pdf"
    }
}

// MARK: - Bookkeeping

final class ProcessedMailStore: @unchecked Sendable {
    private let ids: PersistedSet
    private let failuresURL: URL
    private var failures: [String: Int]
    private let lock = NSLock()

    init(libraryRoot: URL) {
        ids = PersistedSet(libraryRoot: libraryRoot, filename: "mail_processed.json")
        failuresURL = libraryRoot.appendingPathComponent(FolderSchema.metaFolder).appendingPathComponent("mail_failures.json")
        failures = (try? Data(contentsOf: failuresURL)).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func mark(_ id: String) {
        ids.insert(id)
        lock.lock()
        defer { lock.unlock() }
        if failures.removeValue(forKey: id) != nil { persistFailures() }
    }

    /// Returns how often this message has failed so far.
    func recordFailure(_ id: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        failures[id, default: 0] += 1
        persistFailures()
        return failures[id] ?? 0
    }

    private func persistFailures() {
        try? JSONEncoder().encode(failures).write(to: failuresURL, options: .atomic)
    }
}

final class ContentHashStore: @unchecked Sendable {
    private let hashes: PersistedSet

    init(libraryRoot: URL) {
        hashes = PersistedSet(libraryRoot: libraryRoot, filename: "mail_content_hashes.json")
    }

    func contains(_ hash: String) -> Bool { hashes.contains(hash) }
    func mark(_ hash: String) { hashes.insert(hash) }
}

/// A set of strings saved as a JSON array in the library's metadata folder.
private final class PersistedSet: @unchecked Sendable {
    private let url: URL
    private var values: Set<String>
    private let lock = NSLock()

    init(libraryRoot: URL, filename: String) {
        url = libraryRoot.appendingPathComponent(FolderSchema.metaFolder).appendingPathComponent(filename)
        let list = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String].self, from: $0) }
        values = Set(list ?? [])
    }

    func contains(_ value: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return values.contains(value)
    }

    func insert(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        guard values.insert(value).inserted, let data = try? JSONEncoder().encode(values.sorted()) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
