import Foundation
import XCTest
@testable import SecretaryCore

final class AutoFilingTests: XCTestCase {
    private var root: URL!
    private var library: DocumentLibrary!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SecretaryAuto-\(UUID().uuidString)")
        library = try DocumentLibrary(rootURL: root)
    }

    override func tearDownWithError() throws {
        library = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func setCompany() throws {
        var settings = library.automation
        settings.companyName = DutchSample.company
        settings.companyNumber = DutchSample.companyNumber
        try library.saveAutomation(settings)
    }

    private func add(_ sample: DutchSample) throws -> DocumentRecord {
        let name = sample.filename as NSString
        let record = try library.importData(
            Data("\(sample.name)\n\(sample.text)".utf8),
            filenameHint: name.deletingPathExtension,
            pathExtension: name.pathExtension,
            notes: sample.notes
        )
        return try library.updateMetadata(documentID: record.id, ocrText: sample.text)
    }

    private func destination(of outcome: AutoFilingOutcome) -> String? {
        guard case .filed(let record) = outcome, let space = record.space, let category = record.category else { return nil }
        return "\(space.rawValue)/\(category)"
    }

    func testFilesDutchDocumentsWithCompanyProfile() throws {
        try setCompany()
        for sample in DutchSample.all {
            let record = try add(sample)
            let outcome = try library.autoFile(documentID: record.id)
            XCTAssertEqual(destination(of: outcome), sample.destination, "\(sample.name): \(outcome.shortDescription)")
            if case .filed(let filed) = outcome, let year = sample.year {
                XCTAssertEqual(filed.year, year, "\(sample.name) year")
            }
        }
    }

    /// Without knowing the company some documents have to wait, but none may land in the wrong place.
    func testNeverMisfilesWithoutCompanyProfile() throws {
        var filed = 0
        for sample in DutchSample.all {
            let record = try add(sample)
            let outcome = try library.autoFile(documentID: record.id)
            if let actual = destination(of: outcome) {
                XCTAssertTrue([sample.destination, sample.alternative].contains(actual), "\(sample.name): \(outcome.shortDescription)")
                filed += 1
            }
        }
        XCTAssertGreaterThanOrEqual(filed, 35)
    }

    // MARK: - Undo, confirm and learn

    private func sample(_ name: String) throws -> DutchSample {
        try XCTUnwrap(DutchSample.all.first { $0.name == name })
    }

    func testUndoReturnsToInboxAndIsNotFiledAgain() throws {
        let record = try add(sample("energy bill"))
        guard case .filed(let filed) = try library.autoFile(documentID: record.id) else { return XCTFail("not filed") }
        XCTAssertEqual(filed.filingState, .automatic)
        XCTAssertEqual(filed.paymentStatus, .unpaid)
        XCTAssertEqual(try library.search(DocumentFilter(autoFiledOnly: true)).map(\.id), [record.id])

        let undone = try library.returnToInbox(documentID: record.id)
        XCTAssertTrue(undone.isInbox)
        XCTAssertNil(undone.category)
        XCTAssertEqual(undone.paymentStatus, .notApplicable)
        XCTAssertFalse(undone.tags.map { $0.lowercased() }.contains("unpaid"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.fileURL(for: undone).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.fileURL(for: filed).path))

        guard case .needsReview = try library.autoFile(documentID: record.id) else { return XCTFail("filed again after undo") }
        XCTAssertTrue(try library.search(DocumentFilter(autoFiledOnly: true)).isEmpty)
    }

    func testUndatedDocumentHasNoYearAfterItIsSentBack() throws {
        let text = "KBC Bank\nRekeninguittreksel\nBeginsaldo 1.200,00 EUR\nEindsaldo 1.350,00 EUR"
        let imported = try library.importData(Data(text.utf8), filenameHint: "document", pathExtension: "txt")
        let record = try library.updateMetadata(documentID: imported.id, ocrText: text)
        XCTAssertNil(DocumentDateParser.year(in: record))

        guard case .filed(let filed) = try library.autoFile(documentID: record.id) else { return XCTFail("not filed") }
        XCTAssertNil(filed.year)
        let undone = try library.returnToInbox(documentID: record.id)
        XCTAssertNil(DocumentDateParser.year(in: undone))
    }

    func testConfirmClearsTheAutomaticMark() throws {
        let record = try add(sample("energy bill"))
        _ = try library.autoFile(documentID: record.id)
        let confirmed = try library.confirmFiling(documentID: record.id)
        XCTAssertEqual(confirmed.filingState, .manual)
        XCTAssertEqual(confirmed.category, "Utilities")
        XCTAssertTrue(try library.search(DocumentFilter(autoFiledOnly: true)).isEmpty)
    }

    func testUnconfirmedFilingsTeachNothing() throws {
        let letter = "Buurtcomité Zonnewijzer\nDe verkeersgroep vergadert donderdag over het zebrapad en de fietsenstalling."
        func add(_ text: String) throws -> DocumentRecord {
            let record = try library.importData(Data(text.utf8), filenameHint: "brief", pathExtension: "txt")
            return try library.updateMetadata(documentID: record.id, ocrText: text)
        }
        func proposesBuurt(_ record: DocumentRecord) throws -> Bool {
            try library.suggestions(for: record).contains { $0.category == "Buurt" }
        }
        let target = ClassificationTarget(space: .personal, category: "Buurt", year: nil, documentType: "letter", shortTitle: "Buurtcomité")

        let first = try add(letter)
        _ = try library.classify(documentID: first.id, as: target, automatically: true)
        let second = try add(letter + " Maart")
        XCTAssertFalse(try proposesBuurt(second))

        _ = try library.confirmFiling(documentID: first.id)
        XCTAssertTrue(try proposesBuurt(second))
    }

    func testDuplicateIsLeftForTheUser() throws {
        let energy = try sample("energy bill")
        let first = try add(energy)
        _ = try library.autoFile(documentID: first.id)
        let second = try add(energy)
        XCTAssertEqual(try library.autoFile(documentID: second.id), .needsReview("Possible duplicate"))
    }

    func testRebuildKeepsWhatOnlyTheIndexKnows() throws {
        let record = try add(sample("energy bill"))
        _ = try library.autoFile(documentID: record.id)
        _ = try library.updateMetadata(documentID: record.id, notes: "besproken met An", isFavorite: true, paymentStatus: .paid)

        _ = try library.rebuildIndex { _ in "nieuwe tekst" }

        let rebuilt = try XCTUnwrap(library.document(id: record.id))
        XCTAssertEqual(rebuilt.notes, "besproken met An")
        XCTAssertTrue(rebuilt.isFavorite)
        XCTAssertEqual(rebuilt.paymentStatus, .paid)
        XCTAssertEqual(rebuilt.filingState, .automatic)
        XCTAssertEqual(rebuilt.ocrText, "nieuwe tekst")
    }

    func testAutomationSettingsSurviveReopening() throws {
        XCTAssertTrue(library.automation.autoFile)
        var settings = library.automation
        settings.autoFile = false
        settings.companyName = "Voorbeeld Consulting BV, Tweede Zaak NV"
        try library.saveAutomation(settings)
        XCTAssertEqual(try DocumentLibrary(rootURL: root).automation, settings)
        XCTAssertEqual(settings.owner.companyNames, ["Voorbeeld Consulting BV", "Tweede Zaak NV"])
    }

    func testDropScanSkipsFilesThatAreStillBeingCopied() throws {
        let done = library.dropURL.appendingPathComponent("klaar.txt")
        let growing = library.dropURL.appendingPathComponent("bezig.txt")
        try Data("klaar".utf8).write(to: done)
        try Data("begin".utf8).write(to: growing)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            try? Data("begin en vervolg".utf8).write(to: growing)
        }
        let imported = try library.ingestDropFolder(settleTime: 0.6)
        XCTAssertEqual(imported.count, 1)
        XCTAssertTrue(imported[0].filename.contains("klaar"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: growing.path))
    }
}

final class DutchTextTests: XCTestCase {
    private func iso(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    func testDates() {
        for raw in ["15/03/2024", "15-03-24", "15.03.2024", "2024-03-15", "15 maart 2024", "15 mrt. 2024", "15 mars 2024"] {
            XCTAssertEqual(iso(DocumentUnderstanding.parseFlexibleDate(raw)), "2024-03-15", raw)
        }
        XCTAssertNil(DocumentUnderstanding.parseFlexibleDate("31/02/2024"))
        XCTAssertEqual(iso(DocumentUnderstanding.parseDueDate(from: "Te betalen vóór 4 april 2025")), "2025-04-04")
        XCTAssertEqual(iso(DocumentUnderstanding.parseDocumentDate(from: "Gent, 7 augustus 2023\nGeachte")), "2023-08-07")
        XCTAssertEqual(DocumentDateParser.year(from: "Datum keuring 12/05/2025, geldig tot 12/05/2026"), 2025)
        XCTAssertNil(DocumentDateParser.year(from: "Meir 1, 2000 Antwerpen"))
    }

    func testAmounts() {
        XCTAssertEqual(DocumentUnderstanding.parseAmount(from: "Subtotaal 90,00\nBTW 18,90\nTe betalen € 1.108,90"), Decimal(string: "1108.90"))
        XCTAssertEqual(DocumentUnderstanding.parseAmount(from: "Totaal incl. btw 42,35"), Decimal(string: "42.35"))
    }

    func testCompoundsAccentsAndLineBreaks() {
        XCTAssertTrue(NormalizedText("Uw woningverzekering").containsAny(["*verzekering*"]))
        XCTAssertTrue(NormalizedText("Patiënt").containsAny(["patient"]))
        XCTAssertTrue(NormalizedText("aanslag-\nbiljet").containsAny(["aanslagbiljet"]))
        XCTAssertFalse(NormalizedText("opmerking").containsAny(["merk"]))
    }

    func testTitles() {
        XCTAssertEqual(
            DocumentTitleGenerator.titleFromOCR("Voorbeeld BV\nNotulen van de algemene vergadering\nDe jaarrekening wordt goedgekeurd"),
            "Notulen — Voorbeeld BV"
        )
        XCTAssertEqual(DocumentTitleGenerator.titleFromOCR("Loonbrief\nWerkgever: Stad Gent\nPeriode: april"), "Loonfiche")
    }
}

extension AutoFilingOutcome {
    var shortDescription: String {
        switch self {
        case .filed(let record): return "filed as \(record.relativePath)"
        case .needsReview(let reason): return "review: \(reason)"
        }
    }
}
