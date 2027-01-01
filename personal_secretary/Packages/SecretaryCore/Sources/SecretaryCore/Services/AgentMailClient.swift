import Foundation
import os
import Security

/// Lightweight AgentMail REST client — poll when the app is open (no always-on server).
public struct AgentMailClient: Sendable {
    public var apiKey: String
    public var baseURL: URL

    public init(apiKey: String, baseURL: URL = URL(string: "https://api.agentmail.to")!) {
        self.apiKey = apiKey
        self.baseURL = baseURL
    }

    public struct InboxInfo: Decodable, Sendable {
        public var inboxId: String
        public var email: String?

        enum CodingKeys: String, CodingKey {
            case inboxId = "inbox_id"
            case email
        }
    }

    public struct MessageSummary: Decodable, Sendable, Identifiable {
        public var messageId: String
        public var subject: String?
        public var from: String?
        public var labels: [String]?
        public var attachments: [AttachmentMeta]?

        public var id: String { messageId }

        /// The inbox list also returns mail sent from it.
        var isOutgoing: Bool {
            (labels ?? []).contains { ["sent", "draft"].contains($0.lowercased()) }
        }

        enum CodingKeys: String, CodingKey {
            case messageId = "message_id"
            case subject
            case from
            case labels
            case attachments
        }
    }

    /// One email with its text.
    public struct Message: Decodable, Sendable {
        public var subject: String?
        public var from: String?
        public var timestamp: String?
        public var text: String?
        public var html: String?
        public var attachments: [AttachmentMeta]?

        /// Readable text of the email, forwarded parts included.
        public var body: String {
            let plain = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return plain.isEmpty ? HTMLText.plainText(from: html ?? "") : plain
        }

        /// Date received as `dd/MM/yyyy`.
        var day: String? {
            guard let parts = timestamp?.prefix(10).split(separator: "-"), parts.count == 3 else { return nil }
            return "\(parts[2])/\(parts[1])/\(parts[0])"
        }
    }

    public struct MessagePage: Decodable, Sendable {
        public var messages: [MessageSummary]
        public var nextPageToken: String?

        enum CodingKeys: String, CodingKey {
            case messages
            case nextPageToken = "next_page_token"
        }
    }

    public struct AttachmentMeta: Decodable, Sendable {
        public var attachmentId: String
        public var filename: String?
        public var contentType: String?
        public var contentDisposition: String?

        enum CodingKeys: String, CodingKey {
            case attachmentId = "attachment_id"
            case filename
            case contentType = "content_type"
            case contentDisposition = "content_disposition"
        }
    }

    private struct AttachmentDownload: Decodable {
        var downloadURL: String
        var filename: String?

        enum CodingKeys: String, CodingKey {
            case downloadURL = "download_url"
            case filename
        }
    }

    private struct CreateInboxResponse: Decodable {
        var inboxId: String
        var email: String?

        enum CodingKeys: String, CodingKey {
            case inboxId = "inbox_id"
            case email
        }
    }

    public func listInboxes() async throws -> [InboxInfo] {
        struct Resp: Decodable { var inboxes: [InboxInfo]? }
        let resp: Resp = try await get(path: "/v0/inboxes")
        return resp.inboxes ?? []
    }

    public func createInbox(username: String, clientId: String) async throws -> InboxInfo {
        let body: [String: String] = [
            "username": username,
            "client_id": clientId
        ]
        let created: CreateInboxResponse = try await post(path: "/v0/inboxes", json: body)
        return InboxInfo(inboxId: created.inboxId, email: created.email)
    }

    /// Newest first.
    public func listMessages(inboxId: String, limit: Int = 100, pageToken: String? = nil) async throws -> MessagePage {
        var path = "/v0/inboxes/\(Self.encode(inboxId))/messages?limit=\(limit)"
        if let pageToken { path += "&page_token=\(Self.encode(pageToken))" }
        return try await get(path: path)
    }

    public func message(inboxId: String, messageId: String) async throws -> Message {
        try await get(path: "/v0/inboxes/\(Self.encode(inboxId))/messages/\(Self.encode(messageId))")
    }

    public func downloadAttachment(
        inboxId: String,
        messageId: String,
        attachmentId: String
    ) async throws -> (Data, String?) {
        let meta: AttachmentDownload = try await get(
            path: "/v0/inboxes/\(Self.encode(inboxId))/messages/\(Self.encode(messageId))/attachments/\(Self.encode(attachmentId))"
        )
        guard let url = URL(string: meta.downloadURL) else {
            throw AgentMailError.invalidResponse
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AgentMailError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return (data, meta.filename)
    }

    /// Message ids look like `<abc/def+1@mail.example.com>`, so they must be escaped to fit in a path.
    static func encode(_ value: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    // MARK: - HTTP

    private func get<T: Decodable>(path: String) async throws -> T {
        guard let url = URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw AgentMailError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await decode(request)
    }

    private func post<T: Decodable>(path: String, json: [String: String]) async throws -> T {
        guard let url = URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw AgentMailError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        return try await decode(request)
    }

    private func decode<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AgentMailError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AgentMailError.apiError(http.statusCode, body)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AgentMailError.decodeFailed(error.localizedDescription)
        }
    }

    public enum AgentMailError: Error, LocalizedError {
        case invalidResponse
        case httpStatus(Int)
        case apiError(Int, String)
        case decodeFailed(String)
        case notConfigured

        public var errorDescription: String? {
            switch self {
            case .invalidResponse: return "Invalid AgentMail response."
            case .httpStatus(let c): return "AgentMail HTTP \(c)."
            case .apiError(let c, let b): return "AgentMail \(c): \(b.prefix(200))"
            case .decodeFailed(let m): return "AgentMail decode: \(m)"
            case .notConfigured: return "AgentMail is not configured. Add an API key in Settings."
            }
        }
    }
}

/// Stores AgentMail credentials.
public enum MailboxSettings {
    private static let apiKeyAccount = "agentmail.apiKey"
    private static let inboxIdKey = "agentmail.inboxId"
    private static let inboxEmailKey = "agentmail.inboxEmail"

    public static var apiKey: String? {
        get { Keychain.get(account: apiKeyAccount) }
        set {
            if let newValue, !newValue.isEmpty {
                try? storeAPIKey(newValue)
            } else {
                clearAPIKey()
            }
        }
    }

    /// Writes the key to the Keychain and reads it back. Throws if either step fails.
    public static func storeAPIKey(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw KeychainError.emptyValue
        }
        try Keychain.set(trimmed, account: apiKeyAccount)
        guard apiKey == trimmed else {
            throw KeychainError.roundTripFailed
        }
    }

    public static func clearAPIKey() {
        Keychain.delete(account: apiKeyAccount)
    }

    public static var inboxId: String? {
        get { UserDefaults.standard.string(forKey: inboxIdKey) }
        set { UserDefaults.standard.set(newValue, forKey: inboxIdKey) }
    }

    public static var inboxEmail: String? {
        get { UserDefaults.standard.string(forKey: inboxEmailKey) }
        set { UserDefaults.standard.set(newValue, forKey: inboxEmailKey) }
    }

    public static var isConfigured: Bool {
        !(apiKey ?? "").isEmpty && !(inboxId ?? "").isEmpty
    }
}

public enum KeychainError: Error, LocalizedError, Equatable {
    case emptyValue
    case status(OSStatus)
    case roundTripFailed

    public var errorDescription: String? {
        switch self {
        case .emptyValue:
            return "API key is empty."
        case .status(let code):
            let detail = SecCopyErrorMessageString(code, nil) as String? ?? "unknown"
            return "Keychain could not save the API key (status \(code): \(detail))."
        case .roundTripFailed:
            return "Keychain save did not round-trip — the key could not be read back."
        }
    }
}

enum Keychain {
    private static let service = "be.vermeir.secretary"

    /// Answers kept until the app quits. After a rebuild without a team, macOS asks the user on every read.
    private static let known = OSAllocatedUnfairLock<[String: String?]>(initialState: [:])

    static func set(_ value: String, account: String) throws {
        forget(account)
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var add = query
        add[kSecValueData as String] = data
        var status = SecItemAdd(add as CFDictionary, nil)

        if status != errSecSuccess {
            SecItemDelete(query as CFDictionary)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }

        guard status == errSecSuccess else {
            throw KeychainError.status(status)
        }
    }

    static func get(account: String) -> String? {
        if let answer = known.withLock({ $0[account] }) { return answer }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        let denied = status == errSecAuthFailed || status == errSecUserCanceled
        guard status == errSecSuccess || denied else { return nil }
        let value = (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
        known.withLock { _ = $0.updateValue(value, forKey: account) }
        return value
    }

    private static func forget(_ account: String) {
        known.withLock { _ = $0.removeValue(forKey: account) }
    }

    static func delete(account: String) {
        forget(account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
