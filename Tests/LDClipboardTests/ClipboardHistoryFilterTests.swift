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

    func testPinnedTypeAndQueryFiltersIntersectAndFilesIncludePDFs() {
        let pinnedText = makeEntry(kind: .text, title: "Pinned project note", pinned: true)
        let unpinnedText = makeEntry(kind: .text, title: "Pinned project draft", pinned: false)
        let pinnedPDF = makeEntry(kind: .pdf, title: "Pinned project.pdf", pinned: true)

        XCTAssertEqual(
            ClipboardHistoryFilter.entries(
                [pinnedText, unpinnedText, pinnedPDF],
                matching: "project",
                kind: .text,
                pinnedOnly: true
            ).map(\.id),
            [pinnedText.id]
        )
        XCTAssertEqual(
            ClipboardHistoryFilter.entries(
                [pinnedText, unpinnedText, pinnedPDF],
                matching: "",
                kind: .file,
                pinnedOnly: true
            ).map(\.id),
            [pinnedPDF.id]
        )
    }

    func testCustomNameParticipatesInMetadataSearchWithoutReplacingOriginalTitle() {
        var entry = makeEntry(kind: .url, title: "https://example.com/path", pinned: true)
        entry.customName = "Home address"

        XCTAssertEqual(ClipboardHistoryFilter.entries([entry], matching: "home address").map(\.id), [entry.id])
        XCTAssertEqual(ClipboardHistoryFilter.entries([entry], matching: "example.com").map(\.id), [entry.id])
        XCTAssertEqual(entry.preview.title, "https://example.com/path")
    }

    private func makeEntry(kind: ClipboardEntryKind, title: String, pinned: Bool) -> ClipboardEntry {
        ClipboardEntry(
            id: UUID(),
            capturedAt: .now,
            lastPastedAt: nil,
            pasteCount: 0,
            isPinned: pinned,
            kind: kind,
            preview: ClipboardPreview(title: title, subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
            source: nil,
            representations: [],
            files: [],
            skippedTypeIdentifiers: [],
            fingerprint: UUID().uuidString,
            totalSizeBytes: 0
        )
    }
}
