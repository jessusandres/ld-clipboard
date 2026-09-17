import AppKit
import XCTest
@testable import LDClipboard

final class ClipboardCaptureTests: XCTestCase {
    func testClassifierPrefersFilesOverOtherRepresentations() {
        let kind = ClipboardCapture.classify(
            typeIdentifiers: [
                NSPasteboard.PasteboardType.string.rawValue,
                NSPasteboard.PasteboardType.fileURL.rawValue
            ],
            fileURLs: [URL(fileURLWithPath: "/tmp/example.pdf")]
        )

        XCTAssertEqual(kind, .file)
    }

    func testClassifierRecognizesImages() {
        XCTAssertEqual(
            ClipboardCapture.classify(typeIdentifiers: [NSPasteboard.PasteboardType.png.rawValue]),
            .image
        )
    }
}
