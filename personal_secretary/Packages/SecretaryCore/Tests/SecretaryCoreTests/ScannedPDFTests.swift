import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import SecretaryCore

final class ScannedPDFTests: XCTestCase {
    /// A page that is black in its top left corner and white elsewhere.
    private func page(size: CGSize) throws -> PDFPage {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: size.height * 0.75, width: size.width * 0.25, height: size.height * 0.25))
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        return try XCTUnwrap(document.page(at: 0)?.copy() as? PDFPage)
    }

    /// Whether the image is dark at a position given as fractions from the top left.
    private func isDark(_ image: CGImage, x: Double, y: Double) throws -> Bool {
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        let offset = Int(Double(image.height) * y) * image.bytesPerRow + Int(Double(image.width) * x) * image.bitsPerPixel / 8
        return bytes[offset] < 128
    }

    func testPageIsUpright() throws {
        let image = try XCTUnwrap(TextExtractionService.rasterizePDFPage(page(size: CGSize(width: 595, height: 842))))
        XCTAssertTrue(try isDark(image, x: 0.1, y: 0.1))
        XCTAssertFalse(try isDark(image, x: 0.1, y: 0.9))
        XCTAssertFalse(try isDark(image, x: 0.9, y: 0.1))
    }

    func testRotatedPageIsTurnedAndNotCropped() throws {
        let rotated = try page(size: CGSize(width: 595, height: 842))
        rotated.rotation = 90
        let image = try XCTUnwrap(TextExtractionService.rasterizePDFPage(rotated))
        XCTAssertGreaterThan(image.width, image.height)
        XCTAssertTrue(try isDark(image, x: 0.9, y: 0.1))
        XCTAssertFalse(try isDark(image, x: 0.1, y: 0.1))
    }

    func testPageSizedInPixelsIsScaledDownInsteadOfSkipped() throws {
        let image = try XCTUnwrap(TextExtractionService.rasterizePDFPage(page(size: CGSize(width: 4960, height: 7016))))
        XCTAssertLessThanOrEqual(max(image.width, image.height), 4096)
        XCTAssertTrue(try isDark(image, x: 0.1, y: 0.1))
    }
}
