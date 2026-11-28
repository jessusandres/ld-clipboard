import AppKit
import Foundation
import XCTest
@testable import LDClipboard

@MainActor
final class HistoryStoreTests: XCTestCase {
    func testStoresTextPayloadAndReloadsIt() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let configuration = HistoryStorageConfiguration(rootURL: temporaryDirectory)
        let store = try await HistoryStore(configuration: configuration)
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

        let entry = try await store.record(captured)
        XCTAssertEqual(store.entries.count, 1)
        let storedData = try await store.data(for: entry.representations[0])
        XCTAssertEqual(storedData, Data(text.utf8))

        let reloadedStore = try await HistoryStore(configuration: configuration)
        XCTAssertEqual(reloadedStore.entries.count, 1)
        XCTAssertEqual(reloadedStore.entries[0].preview.textExcerpt, text)
    }

    func testDuplicateFingerprintRefreshesExistingEntry() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory))
        let captured = CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: "Texto", subtitle: nil, textExcerpt: "Texto", thumbnailFileName: nil),
            representations: [.init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data("Texto".utf8))],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "same-content",
            totalSizeBytes: 5
        )

        let original = try await store.record(captured, capturedAt: .distantPast)
        let duplicate = try await store.record(captured, capturedAt: .now)

        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(original.id, duplicate.id)
        XCTAssertGreaterThan(store.entries[0].capturedAt, .distantPast)
    }

    func testCustomNameValidationPersistenceAndDuplicateCapture() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let configuration = HistoryStorageConfiguration(rootURL: temporaryDirectory)
        let store = try await HistoryStore(configuration: configuration)
        let text = "https://example.com/home"
        let captured = CapturedClipboardItem(
            kind: .url,
            preview: ClipboardPreview(title: text, subtitle: nil, textExcerpt: text, thumbnailFileName: nil),
            representations: [.init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "named-home-address",
            totalSizeBytes: text.utf8.count
        )
        let entry = try await store.record(captured)

        await assertThrowsAsync { try await store.setCustomName("Home", for: entry.id) }
        try await store.setPinned(true, for: entry.id)
        try await store.setCustomName("  Home address 🏠  ", for: entry.id)
        XCTAssertEqual(store.entries[0].customName, "Home address 🏠")
        XCTAssertEqual(store.entries[0].displayTitle, "Home address 🏠")
        XCTAssertEqual(store.entries[0].preview.title, text)
        await assertThrowsAsync { try await store.setCustomName("Line one\nLine two", for: entry.id) }
        await assertThrowsAsync { try await store.setCustomName(String(repeating: "a", count: 81), for: entry.id) }
        try await store.setCustomName(String(repeating: "👨‍👩‍👧‍👦", count: 80), for: entry.id)
        XCTAssertEqual(store.entries[0].customName?.count, 80)

        let duplicate = try await store.record(captured, capturedAt: .now)
        XCTAssertEqual(duplicate.id, entry.id)
        XCTAssertTrue(duplicate.isPinned)
        XCTAssertEqual(duplicate.customName?.count, 80)

        let reloadedStore = try await HistoryStore(configuration: configuration)
        XCTAssertEqual(reloadedStore.entries.first?.customName?.count, 80)
        try await reloadedStore.setCustomName(nil, for: entry.id)
        XCTAssertNil(reloadedStore.entries[0].customName)
        XCTAssertEqual(reloadedStore.entries[0].displayTitle, text)
    }

    func testOlderCatalogWithoutCustomNameStillLoads() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let configuration = HistoryStorageConfiguration(rootURL: temporaryDirectory)
        let store = try await HistoryStore(configuration: configuration)
        _ = try await store.record(CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: "Legacy", subtitle: nil, textExcerpt: "Legacy", thumbnailFileName: nil),
            representations: [],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "legacy-catalog",
            totalSizeBytes: 0
        ))

        let catalogURL = temporaryDirectory.appendingPathComponent("history.json")
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [[String: Any]])
        var legacyEntry = try XCTUnwrap(catalog.first)
        legacyEntry.removeValue(forKey: "customName")
        try JSONSerialization.data(withJSONObject: [legacyEntry], options: [.sortedKeys]).write(to: catalogURL)

        let reloadedStore = try await HistoryStore(configuration: configuration)
        XCTAssertNil(reloadedStore.entries.first?.customName)
        XCTAssertEqual(reloadedStore.entries.first?.displayTitle, "Legacy")
    }

    func testDeleteWithUndoStagesFilesAndRestoresTheOriginalEntry() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        var currentTime = Date(timeIntervalSince1970: 2_000_000_000)
        let scheduler = ManualHistoryDeletionScheduler()
        let configuration = HistoryStorageConfiguration(rootURL: temporaryDirectory)
        let store = try await HistoryStore(configuration: configuration, now: { currentTime }, scheduler: scheduler)
        let text = "recoverable clipboard payload"
        let entry = try await store.record(makeCapturedItem(text: text, fingerprint: "undo-text"), capturedAt: currentTime)
        try await store.setPinned(true, for: entry.id)
        try await store.setCustomName("Work note", for: entry.id)
        try await store.recordPaste(for: entry.id, at: currentTime.addingTimeInterval(1))
        let payloadURL = temporaryDirectory.appendingPathComponent("Payloads").appendingPathComponent(entry.representations[0].payloadFileName)

        try await store.deleteWithUndo(entry.id)

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.pendingDeletion?.entry.id, entry.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: payloadURL.path))
        XCTAssertEqual(scheduler.tasks.last?.interval, 8)

        currentTime = currentTime.addingTimeInterval(7.9)
        let restored = try await store.undoLastDeletion()

        XCTAssertEqual(restored.id, entry.id)
        XCTAssertTrue(restored.isPinned)
        XCTAssertEqual(restored.customName, "Work note")
        XCTAssertEqual(restored.pasteCount, 1)
        let storedData = try await store.data(for: restored.representations[0])
        XCTAssertEqual(storedData, Data(text.utf8))
        XCTAssertNil(store.pendingDeletion)
        XCTAssertTrue(FileManager.default.contents(atPath: payloadURL.path) != nil)
    }

    func testUndoExpiryAndOnlyLatestDeletionCanBeRestored() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        var currentTime = Date(timeIntervalSince1970: 2_000_000_000)
        let scheduler = ManualHistoryDeletionScheduler()
        let store = try await HistoryStore(
            configuration: .init(rootURL: temporaryDirectory),
            now: { currentTime },
            scheduler: scheduler
        )
        let first = try await store.record(makeCapturedItem(text: "first", fingerprint: "first"))
        let second = try await store.record(makeCapturedItem(text: "second", fingerprint: "second"))

        try await store.deleteWithUndo(first.id)
        let staleTimer = try XCTUnwrap(scheduler.tasks.last)
        try await store.deleteWithUndo(second.id)
        XCTAssertTrue(staleTimer.isCancelled)
        staleTimer.fireIgnoringCancellation()
        XCTAssertEqual(store.pendingDeletion?.entry.id, second.id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.appendingPathComponent("PendingDeletion").path).count, 1)

        currentTime = currentTime.addingTimeInterval(8.1)
        scheduler.fireMostRecent()
        for _ in 0..<100 where store.pendingDeletion != nil { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertNil(store.pendingDeletion)
        await assertThrowsAsync { try await store.undoLastDeletion() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryDirectory.appendingPathComponent("Payloads").appendingPathComponent(second.representations[0].payloadFileName).path))
    }

    func testUndoMergesDuplicateCaptureWithoutLosingMetadataOrDoubleCounting() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        var currentTime = Date(timeIntervalSince1970: 2_000_000_000)
        let store = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory), now: { currentTime }, scheduler: ManualHistoryDeletionScheduler())
        let old = try await store.record(makeCapturedItem(text: "same", fingerprint: "same"), capturedAt: currentTime)
        try await store.setPinned(true, for: old.id)
        try await store.setCustomName("Deleted name", for: old.id)
        try await store.recordPaste(for: old.id, at: currentTime.addingTimeInterval(1))
        try await store.recordPaste(for: old.id, at: currentTime.addingTimeInterval(2))
        try await store.deleteWithUndo(old.id)

        currentTime = currentTime.addingTimeInterval(3)
        let active = try await store.record(makeCapturedItem(text: "same", fingerprint: "same"), source: .init(bundleIdentifier: "example.app", name: "Example"), capturedAt: currentTime)
        try await store.setPinned(true, for: active.id)
        try await store.setCustomName("Active name", for: active.id)
        try await store.recordPaste(for: active.id, at: currentTime.addingTimeInterval(1))
        try await store.setPinned(false, for: active.id)

        let restored = try await store.undoLastDeletion()

        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(restored.id, active.id)
        XCTAssertEqual(restored.capturedAt, currentTime)
        XCTAssertEqual(restored.source?.bundleIdentifier, "example.app")
        XCTAssertTrue(restored.isPinned)
        XCTAssertEqual(restored.customName, "Active name")
        XCTAssertEqual(restored.pasteCount, 3)
        XCTAssertEqual(restored.lastPastedAt, currentTime.addingTimeInterval(1))
        XCTAssertNil(store.pendingDeletion)
    }

    func testCatalogReconciliationRestoresReferencedAssetsAndPurgesConfirmedDeletion() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let configuration = HistoryStorageConfiguration(rootURL: temporaryDirectory)
        let store = try await HistoryStore(configuration: configuration, scheduler: ManualHistoryDeletionScheduler())
        let entry = try await store.record(makeCapturedItem(text: "transaction", fingerprint: "transaction"))
        try await store.deleteWithUndo(entry.id)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([entry]).write(to: temporaryDirectory.appendingPathComponent("history.json"))
        let recovered = try await HistoryStore(configuration: configuration, scheduler: ManualHistoryDeletionScheduler())
        XCTAssertEqual(recovered.entries.first?.id, entry.id)
        let storedData = try await recovered.data(for: entry.representations[0])
        XCTAssertEqual(storedData, Data("transaction".utf8))

        try await recovered.deleteWithUndo(entry.id)
        let confirmedDeletion = try await HistoryStore(configuration: configuration, scheduler: ManualHistoryDeletionScheduler())
        XCTAssertTrue(confirmedDeletion.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryDirectory.appendingPathComponent("Payloads").appendingPathComponent(entry.representations[0].payloadFileName).path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.appendingPathComponent("PendingDeletion").path).isEmpty)
    }

    func testExplicitClearFinalizesPendingDeletion() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory), scheduler: ManualHistoryDeletionScheduler())
        let entry = try await store.record(makeCapturedItem(text: "clear pending", fingerprint: "clear-pending"))
        try await store.deleteWithUndo(entry.id)

        try await store.clearHistory(keepingPinned: false)

        XCTAssertNil(store.pendingDeletion)
        await assertThrowsAsync { try await store.undoLastDeletion() }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.appendingPathComponent("PendingDeletion").path).isEmpty)
    }

    func testCaptureFinalizesUndoFirstWhenPendingBytesWouldExceedStorageLimit() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let configuration = HistoryStorageConfiguration(rootURL: temporaryDirectory, maximumEntryCount: 10, maximumStorageBytes: 10)
        let store = try await HistoryStore(configuration: configuration, scheduler: ManualHistoryDeletionScheduler())
        let removed = try await store.record(makeCapturedItem(text: "1234", fingerprint: "four-bytes"))
        _ = try await store.record(makeCapturedItem(text: "123", fingerprint: "three-bytes"))
        try await store.deleteWithUndo(removed.id)
        XCTAssertNotNil(store.pendingDeletion)

        _ = try await store.record(makeCapturedItem(text: "5678", fingerprint: "new-four-bytes"))

        XCTAssertNil(store.pendingDeletion)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.appendingPathComponent("PendingDeletion").path).isEmpty)
        XCTAssertEqual(store.entries.reduce(0) { $0 + $1.totalSizeBytes }, 7)
    }

    func testCatalogWriteFailureRollsBackStagedDeletion() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory), scheduler: ManualHistoryDeletionScheduler())
        let entry = try await store.record(makeCapturedItem(text: "still here", fingerprint: "catalog-failure"))
        let payloadURL = temporaryDirectory.appendingPathComponent("Payloads").appendingPathComponent(entry.representations[0].payloadFileName)
        let catalogURL = temporaryDirectory.appendingPathComponent("history.json")
        try FileManager.default.removeItem(at: catalogURL)
        try FileManager.default.createDirectory(at: catalogURL, withIntermediateDirectories: false)

        await assertThrowsAsync { try await store.deleteWithUndo(entry.id) }

        XCTAssertEqual(store.entries.first?.id, entry.id)
        XCTAssertNil(store.pendingDeletion)
        XCTAssertTrue(FileManager.default.fileExists(atPath: payloadURL.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.appendingPathComponent("PendingDeletion").path).isEmpty)
    }

    func testUpdatingEntryLimitKeepsPinnedEntryAndEvictsOldestUnpinnedEntry() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory))
        var entryIDs: [UUID] = []

        for index in 0..<11 {
            let text = "Elemento \(index)"
            let entry = try await store.record(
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

        try await store.setPinned(true, for: entryIDs[0])
        try await store.updateLimits(entryCount: 10, storageBytes: 10 * 1024 * 1024)

        XCTAssertEqual(store.entries.count, 10)
        XCTAssertTrue(store.entries.contains { $0.id == entryIDs[0] })
        XCTAssertFalse(store.entries.contains { $0.id == entryIDs[1] })
    }

    func testClearingAllHistoryAlsoDeletesPinnedEntries() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let store = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory))

        for index in 0..<2 {
            let text = "Elemento \(index)"
            let entry = try await store.record(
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
                try await store.setPinned(true, for: entry.id)
            }
        }

        try await store.clearHistory(keepingPinned: false)

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path).contains("history.json"))
    }

    func testBatchCommitsOncePreservesDeduplicationAndRollsBackOnFailure() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = HistoryStorageConfiguration(rootURL: directory)
        let store = try await HistoryStore(configuration: configuration)
        let existing = try await store.record(makeCapturedItem(text: "original", fingerprint: "old"))
        try await store.setPinned(true, for: existing.id)
        try await store.setCustomName("Keep me", for: existing.id)
        let batch = [makeCapturedItem(text: "original", fingerprint: "old"),
                     makeCapturedItem(text: "new", fingerprint: "new")]
        let before = try await store.metrics()
        try await store.recordBatch(batch)
        let after = try await store.metrics()
        XCTAssertEqual(after.catalogCommits - before.catalogCommits, 1)
        let reloaded = try await HistoryStore(configuration: configuration)
        XCTAssertEqual(reloaded.entries.map(\.id), store.entries.map(\.id))
        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(store.entries.first?.fingerprint, "new")
        XCTAssertEqual(store.entries.last?.customName, "Keep me")

        let previous = store.entries
        let payloads = directory.appendingPathComponent("Payloads")
        let originalFiles = try FileManager.default.contentsOfDirectory(atPath: payloads.path).sorted()
        let catalog = directory.appendingPathComponent("history.json")
        try FileManager.default.removeItem(at: catalog)
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: false)
        await assertThrowsAsync {
            try await store.recordBatch([self.makeCapturedItem(text: "fail one", fingerprint: "fail1"), self.makeCapturedItem(text: "fail two", fingerprint: "fail2")])
        }
        XCTAssertEqual(store.entries, previous)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: payloads.path).sorted(), originalFiles)
    }

    func testTextSnapshotIgnoresMissingBinaryAndKeepsFallbackWhenPreferredIsMissing() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await HistoryStore(configuration: .init(rootURL: directory))
        let entry = try await store.record(CapturedClipboardItem(
            kind: .text, preview: .init(title: "Mixed", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
            representations: [.init(typeIdentifier: "public.utf8-plain-text", data: Data("preferred".utf8)),
                              .init(typeIdentifier: "public.html", data: Data("<b>fallback</b>".utf8)),
                              .init(typeIdentifier: "application/octet-stream", data: Data(repeating: 0, count: 1_000_000))],
            fileURLs: [], skippedTypeIdentifiers: [], fingerprint: "mixed", totalSizeBytes: 1_000_024))
        for representation in [entry.representations[0], entry.representations[2]] {
            try FileManager.default.removeItem(at: directory.appendingPathComponent("Payloads").appendingPathComponent(representation.payloadFileName))
        }
        let beforeReads = try await store.metrics()
        let document = try await store.snapshotTextDocument(for: entry)
        let afterReads = try await store.metrics()
        XCTAssertEqual(afterReads.payloadBytesRead - beforeReads.payloadBytesRead, Data("<b>fallback</b>".utf8).count)
        XCTAssertEqual(document.payloads.count, 2)
        try await store.deleteWithUndo(entry.id)
        let result = await ClipboardTextService(cacheBudget: 0).extractText(for: entry, payloads: document.payloads)
        guard case let .text(text) = result else { return XCTFail("Expected fallback snapshot") }
        XCTAssertEqual(text, "fallback")
    }

    func testOriginalPasteSnapshotSurvivesDeletionAndClear() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await HistoryStore(configuration: .init(rootURL: directory))
        let entry = try await store.record(makeCapturedItem(text: "snapshot", fingerprint: "original-snapshot"))
        let snapshot = try await store.snapshotRepresentations(for: entry)
        try await store.clearHistory(keepingPinned: false)
        XCTAssertEqual(snapshot.first?.data, Data("snapshot".utf8))
        await assertThrowsAsync { try await store.snapshotRepresentations(for: entry) }
    }

    func testLargeRetentionKeepsPinnedEntriesEvenAboveBudget() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await HistoryStore(configuration: .init(rootURL: directory, maximumEntryCount: 2_000))
        let captures = (0..<2_000).map { makeCapturedItem(text: "item \($0)", fingerprint: "retention-\($0)") }
        var mainActorPulses = 0
        let pulseTask = Task { @MainActor in
            while !Task.isCancelled {
                mainActorPulses += 1
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        try await store.recordBatch(captures)
        pulseTask.cancel()
        await pulseTask.value
        XCTAssertGreaterThan(mainActorPulses, 1, "The main actor must remain available during disk work")
        let oldest = try XCTUnwrap(store.entries.last)
        try await store.setPinned(true, for: oldest.id)
        try await store.updateLimits(entryCount: 10, storageBytes: 10 * 1024 * 1024)
        XCTAssertEqual(store.entries.count, 10)
        XCTAssertTrue(store.entries.contains { $0.id == oldest.id })
        let reloaded = try await HistoryStore(configuration: .init(rootURL: directory))
        XCTAssertEqual(reloaded.entries.map(\.id), store.entries.map(\.id))
    }

    func testStorageBatchBenchmark() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let captures = (0..<200).map { makeCapturedItem(text: "Synthetic note \($0)", fingerprint: "benchmark-\($0)") }
        for batched in [false, true] {
            var milliseconds: [Double] = []
            var writtenBytes: [Int] = []
            for iteration in 0..<3 {
                let root = directory.appendingPathComponent("\(batched)-\(iteration)")
                let store = try await HistoryStore(configuration: .init(rootURL: root))
                let start = ContinuousClock.now
                if batched { try await store.recordBatch(captures) }
                else { for capture in captures { try await store.record(capture) } }
                let elapsed = start.duration(to: .now)
                milliseconds.append(Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15)
                let metrics = try await store.metrics()
                writtenBytes.append(metrics.catalogBytesWritten)
                XCTAssertEqual(metrics.catalogCommits, batched ? 1 : 200)
                XCTAssertEqual(store.entries.count, 200)
            }
            print("STORAGE_BENCHMARK batch=\(batched) entries=200 runs=3 ms=\(milliseconds) catalog_bytes_written=\(writtenBytes)")
        }
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeCapturedItem(text: String, fingerprint: String) -> CapturedClipboardItem {
        CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: text, subtitle: nil, textExcerpt: text, thumbnailFileName: nil),
            representations: [.init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: fingerprint,
            totalSizeBytes: text.utf8.count
        )
    }
}

@MainActor
private final class ManualHistoryDeletionScheduler: CapturePauseScheduling {
    private(set) var tasks: [ManualHistoryDeletionTask] = []

    func schedule(after interval: TimeInterval, action: @escaping @MainActor () -> Void) -> CapturePauseScheduledTask {
        let task = ManualHistoryDeletionTask(interval: interval, action: action)
        tasks.append(task)
        return task
    }

    func fireMostRecent() {
        tasks.last?.fire()
    }
}

@MainActor
private final class ManualHistoryDeletionTask: CapturePauseScheduledTask {
    let interval: TimeInterval
    private let action: @MainActor () -> Void
    private(set) var isCancelled = false

    init(interval: TimeInterval, action: @escaping @MainActor () -> Void) {
        self.interval = interval
        self.action = action
    }

    func fire() {
        guard !isCancelled else { return }
        action()
    }

    func fireIgnoringCancellation() {
        action()
    }

    func cancel() {
        isCancelled = true
    }
}

@MainActor
private func assertThrowsAsync<T>(_ operation: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
    do { _ = try await operation(); XCTFail("Expected an error", file: file, line: line) } catch {}
}
