import XCTest
@testable import LDClipboard

final class ClipboardHistoryFilterTests: XCTestCase {
    func testMatchesFileNameAndSourceApplication() {
        let entry = ClipboardEntry(
            id: UUID(),
            capturedAt: .now,
            lastPastedAt: nil,
            pasteCount: 0,
            isPinned: false,
            kind: .file,
            preview: ClipboardPreview(title: "Brand-guidelines.pdf", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
            source: ClipboardSource(bundleIdentifier: "com.apple.finder", name: "Finder"),
            representations: [],
            files: [ClipboardFileReference(id: UUID(), url: URL(fileURLWithPath: "/tmp/Brand-guidelines.pdf"), displayName: "Brand-guidelines.pdf", isAvailable: true)],
            skippedTypeIdentifiers: [],
            fingerprint: "file",
            totalSizeBytes: 0
        )

        XCTAssertEqual(ClipboardHistoryFilter.entries([entry], matching: "guidelines").count, 1)
        XCTAssertEqual(ClipboardHistoryFilter.entries([entry], matching: "finder").count, 1)
        XCTAssertTrue(ClipboardHistoryFilter.entries([entry], matching: "imagen").isEmpty)
        XCTAssertEqual(ClipboardHistoryFilter.entries([entry], matching: "", kind: .file).count, 1)
        XCTAssertTrue(ClipboardHistoryFilter.entries([entry], matching: "", kind: .image).isEmpty)
    }
}
