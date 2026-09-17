import AppKit
import Foundation
import XCTest
@testable import LDClipboard

@MainActor
final class HistoryStoreTests: XCTestCase {
    func testStoresTextPayloadAndReloadsIt() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let configuration = HistoryStorageConfiguration(rootURL: temporaryDirectory)
        let store = try HistoryStore(configuration: configuration)
        let text = "Una nota que debe sobrevivir al reinicio"
        let captured = CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: text, subtitle: nil, textExcerpt: text, thumbnailFileName: nil),
            representations: [
                .init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))
            ],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "text-fingerprint",
            totalSizeBytes: text.utf8.count
        )

        let entry = try store.record(captured)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(try store.data(for: entry.representations[0]), Data(text.utf8))

        let reloadedStore = try HistoryStore(configuration: configuration)
        XCTAssertEqual(reloadedStore.entries.count, 1)
        XCTAssertEqual(reloadedStore.entries[0].preview.textExcerpt, text)
    }

    func testDuplicateFingerprintRefreshesExistingEntry() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try HistoryStore(configuration: .init(rootURL: temporaryDirectory))
        let captured = CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: "Texto", subtitle: nil, textExcerpt: "Texto", thumbnailFileName: nil),
            representations: [.init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data("Texto".utf8))],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "same-content",
            totalSizeBytes: 5
        )

        let original = try store.record(captured, capturedAt: .distantPast)
        let duplicate = try store.record(captured, capturedAt: .now)

        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(original.id, duplicate.id)
        XCTAssertGreaterThan(store.entries[0].capturedAt, .distantPast)
    }

    func testUpdatingEntryLimitKeepsPinnedEntryAndEvictsOldestUnpinnedEntry() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try HistoryStore(configuration: .init(rootURL: temporaryDirectory))
        var entryIDs: [UUID] = []

        for index in 0..<11 {
            let text = "Elemento \(index)"
            let entry = try store.record(
                CapturedClipboardItem(
                    kind: .text,
                    preview: ClipboardPreview(title: text, subtitle: nil, textExcerpt: text, thumbnailFileName: nil),
                    representations: [.init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))],
                    fileURLs: [],
                    skippedTypeIdentifiers: [],
                    fingerprint: "fingerprint-\(index)",
                    totalSizeBytes: text.utf8.count
                ),
                capturedAt: Date(timeIntervalSinceReferenceDate: TimeInterval(index))
            )
            entryIDs.append(entry.id)
        }

        try store.setPinned(true, for: entryIDs[0])
        try store.updateLimits(entryCount: 10, storageBytes: 10 * 1024 * 1024)

        XCTAssertEqual(store.entries.count, 10)
        XCTAssertTrue(store.entries.contains { $0.id == entryIDs[0] })
        XCTAssertFalse(store.entries.contains { $0.id == entryIDs[1] })
    }

    func testClearingAllHistoryAlsoDeletesPinnedEntries() throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try HistoryStore(configuration: .init(rootURL: temporaryDirectory))

        for index in 0..<2 {
            let text = "Elemento \(index)"
            let entry = try store.record(
                CapturedClipboardItem(
                    kind: .text,
                    preview: ClipboardPreview(title: text, subtitle: nil, textExcerpt: text, thumbnailFileName: nil),
                    representations: [.init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))],
                    fileURLs: [],
                    skippedTypeIdentifiers: [],
                    fingerprint: "clear-all-\(index)",
                    totalSizeBytes: text.utf8.count
                )
            )
            if index == 0 {
                try store.setPinned(true, for: entry.id)
            }
        }

        try store.clearHistory(keepingPinned: false)

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path).contains("history.json"))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
