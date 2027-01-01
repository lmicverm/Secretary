import Foundation
import XCTest
@testable import SecretaryCore

/// In-memory mailbox, newest message first, served in small pages like the real API.
private final class FakeMailbox: MailSource, @unchecked Sendable {
    struct Mail {
        var id: String
        var subject = "Bericht"
        var from = "Jan Peeters <jan@example.com>"
        var labels = ["received", "unread"]
        var text = ""
        var html = ""
        var attachments: [(name: String, type: String, content: String)] = []
    }

    struct Failure: Error {}

    var mails: [Mail]
    var failingAttachments: [String: Error] = [:]
    private(set) var openedMessages: [String] = []
    private let pageSize = 2

    init(_ mails: [Mail]) { self.mails = mails }

    private func metadata(_ mail: Mail) -> [AgentMailClient.AttachmentMeta] {
        mail.attachments.map {
            .init(attachmentId: $0.name, filename: $0.name, contentType: $0.type, contentDisposition: "attachment")
        }
    }

    func messages(pageToken: String?) async throws -> AgentMailClient.MessagePage {
        let start = pageToken.flatMap(Int.init) ?? 0
        let end = min(start + pageSize, mails.count)
        return .init(
            messages: mails[start..<end].map {
                .init(messageId: $0.id, subject: $0.subject, from: $0.from, labels: $0.labels, attachments: metadata($0))
            },
            nextPageToken: end < mails.count ? String(end) : nil
        )
    }

    func message(id: String) async throws -> AgentMailClient.Message {
        openedMessages.append(id)
        let mail = mails.first { $0.id == id }!
        return .init(
            subject: mail.subject, from: mail.from, timestamp: "2025-06-11T08:30:00Z",
            text: mail.text, html: mail.html, attachments: metadata(mail)
        )
    }

    func attachment(id: String, messageId: String) async throws -> (Data, String?) {
        if let error = failingAttachments[id] { throw error }
        let mail = mails.first { $0.id == messageId }!
        return (Data(mail.attachments.first { $0.name == id }!.content.utf8), id)
    }
}

final class MailIngestTests: XCTestCase {
    private var root: URL!
    private var library: DocumentLibrary!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SecretaryMail-\(UUID().uuidString)")
        library = try DocumentLibrary(rootURL: root)
    }

    override func tearDownWithError() throws {
        library = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func check(_ mailbox: FakeMailbox) async throws -> MailIngestResult {
        try await MailIngestService().ingestNewMail(from: mailbox, into: library)
    }

    func testAttachmentKeepsTheEmailAsNotes() async throws {
        let result = try await check(FakeMailbox([.init(
            id: "<a@x>", subject: "Doorst: FW: Factuur mei", from: "Engie <noreply@engie.be>",
            text: "Beste, in bijlage uw factuur.", attachments: [("factuur.pdf", "application/pdf", "pdf-1")]
        )]))
        let record = try XCTUnwrap(library.document(id: try XCTUnwrap(result.importedIDs.first)))
        XCTAssertTrue(record.isInbox)
        XCTAssertTrue(record.filename.hasSuffix(".pdf"))
        XCTAssertTrue(record.filename.contains("factuur-mei"))
        XCTAssertTrue(record.notes.hasPrefix("Van: Engie <noreply@engie.be>\nOnderwerp: Factuur mei\nOntvangen: 11/06/2025\n"))
        XCTAssertTrue(record.notes.contains("in bijlage uw factuur"))
        XCTAssertEqual(TextFeatures.senderToken(from: record.notes), "sender:engie.be")
    }

    func testEmailWithoutAttachmentBecomesATextDocumentThatCanBeFiled() async throws {
        let result = try await check(FakeMailbox([.init(
            id: "<b@x>", subject: "Uw boekingsbevestiging", from: "Brussels Airlines <info@brusselsairlines.com>",
            html: "<style>p{}</style><p>Beste Jan,</p><p>Uw vlucht SN3631 is bevestigd.<br>Vertrek&nbsp;12 juli 2025</p>"
        )]))
        let id = try XCTUnwrap(result.importedIDs.first)
        let record = try XCTUnwrap(library.document(id: id))
        XCTAssertEqual(record.title, "Uw boekingsbevestiging")
        let text = try String(contentsOf: library.fileURL(for: record), encoding: .utf8)
        XCTAssertTrue(text.contains("Uw vlucht SN3631 is bevestigd.\nVertrek 12 juli 2025"), text)
        XCTAssertFalse(text.contains("p{}"))

        _ = try library.updateMetadata(documentID: id, ocrText: text)
        guard case .filed(let filed) = try library.autoFile(documentID: id) else { return XCTFail("not filed") }
        XCTAssertEqual(filed.category, "Travel")
        XCTAssertEqual(filed.title, "Uw boekingsbevestiging")
        XCTAssertTrue(filed.tags.contains("Brussels Airlines"), "\(filed.tags)")
    }

    func testEmailTextCanBeSwitchedOff() async throws {
        var settings = library.automation
        settings.importEmailText = false
        try library.saveAutomation(settings)
        let result = try await check(FakeMailbox([.init(id: "<c@x>", text: "Hallo")]))
        XCTAssertEqual(result.imported, 0)
    }

    func testReadsEveryPageOnceAndSkipsSentMail() async throws {
        let mailbox = FakeMailbox((0..<7).map {
            .init(id: "<m\($0)@x>", labels: $0 == 3 ? ["sent"] : ["received"], text: "Tekst \($0)")
        })
        let first = try await check(mailbox)
        XCTAssertEqual(first.imported, 6)
        XCTAssertFalse(mailbox.openedMessages.contains("<m3@x>"))

        mailbox.mails.insert(.init(id: "<new@x>", text: "Nieuw"), at: 0)
        let second = try await check(mailbox)
        XCTAssertEqual(second.imported, 1)
        XCTAssertEqual(mailbox.openedMessages.count, 7)
    }

    func testFailedAttachmentIsRetriedWithoutDuplicatingTheOthers() async throws {
        let mailbox = FakeMailbox([.init(id: "<d@x>", attachments: [
            ("een.pdf", "application/pdf", "one"), ("twee.pdf", "application/pdf", "two"),
        ])])
        mailbox.failingAttachments = ["een.pdf": URLError(.networkConnectionLost)]
        let first = try await check(mailbox)
        XCTAssertEqual(first.imported, 1)
        XCTAssertEqual(first.errors.count, 1)

        mailbox.failingAttachments = [:]
        let second = try await check(mailbox)
        XCTAssertEqual(second.imported, 1)
        XCTAssertTrue(second.errors.isEmpty)
        XCTAssertEqual(try library.search(DocumentFilter(inboxOnly: true)).count, 2)
    }

    func testGivesUpOnABrokenMessageButNeverBecauseOfTheConnection() async throws {
        let mailbox = FakeMailbox([.init(id: "<e@x>", attachments: [("kapot.pdf", "application/pdf", "x")])])
        for error in [URLError(.notConnectedToInternet), AgentMailClient.AgentMailError.apiError(429, "")] as [Error] {
            mailbox.failingAttachments = ["kapot.pdf": error]
            for _ in 0..<MailIngestService.maxAttempts + 1 { _ = try await check(mailbox) }
        }
        let opened = mailbox.openedMessages.count
        XCTAssertEqual(opened, 2 * (MailIngestService.maxAttempts + 1))

        mailbox.failingAttachments = ["kapot.pdf": FakeMailbox.Failure()]
        for _ in 0..<MailIngestService.maxAttempts { _ = try await check(mailbox) }
        let after = try await check(mailbox)
        XCTAssertTrue(after.errors.isEmpty)
        XCTAssertEqual(mailbox.openedMessages.count, opened + MailIngestService.maxAttempts)
    }

    func testOnlyImagesCountAsDecoration() {
        func decoration(_ name: String, _ type: String) -> Bool {
            MailIngestService.isDecoration(.init(attachmentId: "1", filename: name, contentType: type, contentDisposition: "attachment"))
        }
        XCTAssertTrue(decoration("logo.png", "image/png"))
        XCTAssertTrue(decoration("image001.png", "image/png"))
        XCTAssertFalse(decoration("logopedie-attest.pdf", "application/pdf"))
        XCTAssertFalse(decoration("header-contract.docx", "application/msword"))
        XCTAssertFalse(decoration("kassaticket.jpg", "image/jpeg"))
    }

    func testMessageIDsAreEscapedForURLs() {
        XCTAssertEqual(AgentMailClient.encode("<a/b+1@mail.x>"), "%3Ca%2Fb%2B1%40mail.x%3E")
    }

    func testDecodesTheAPIResponse() throws {
        let page = try JSONDecoder().decode(AgentMailClient.MessagePage.self, from: Data("""
        {"count":1,"next_page_token":"t2","messages":[{"inbox_id":"i","thread_id":"t","message_id":"<1@x>","labels":["received"],
        "timestamp":"2025-06-11T08:30:00Z","from":"An <an@x.be>","to":["me@agentmail.to"],"subject":"Hoi","size":10,
        "attachments":[{"attachment_id":"a1","filename":"f.pdf","size":5,"content_type":"application/pdf","content_disposition":"attachment"}]}]}
        """.utf8))
        XCTAssertEqual(page.nextPageToken, "t2")
        XCTAssertEqual(page.messages.first?.attachments?.first?.attachmentId, "a1")
    }
}
