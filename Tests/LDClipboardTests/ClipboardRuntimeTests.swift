import AppKit
import XCTest
@testable import LDClipboard

@MainActor
final class ClipboardRuntimeTests: XCTestCase {
    func testOwnClipboardWriteIsSkippedButNextExternalCopyIsCaptured() async throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardRuntimeTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        var changeCount = 0
        let monitor = ClipboardMonitor(pasteboard: pasteboard, changeCountProvider: { changeCount })
        var capturedTitles: [String] = []
        monitor.start(handler: { captures, _ in
            capturedTitles.append(contentsOf: captures.map { ClipboardCapture.prepare($0).preview.title })
        })
        defer { monitor.stop(); pasteboard.releaseGlobally() }

        let initialCount = changeCount
        pasteboard.setString("internal paste", forType: .string)
        changeCount += 1
        let ownChangeCount = changeCount
        XCTAssertNotEqual(ownChangeCount, initialCount)
        monitor.ignoreChangeCount(ownChangeCount)
        monitor.poll()
        await monitor.waitUntilIdle()
        XCTAssertTrue(capturedTitles.isEmpty)

        let afterOwnPollCount = changeCount
        pasteboard.setString("external copy", forType: .string)
        changeCount += 1
        XCTAssertNotEqual(changeCount, afterOwnPollCount)
        XCTAssertEqual(ClipboardCapture.capture(from: pasteboard).count, 1)
        monitor.poll()
        await monitor.waitUntilIdle()
        XCTAssertEqual(capturedTitles.count, 1)
    }

    func testPlainTextPasteWritesOnlyCompletePlainRepresentation() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let history = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory))
        let fullText = String(repeating: "Plain text ", count: 30) + "\nEmoji 😀"
        let entry = try await history.record(CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: "Rich note", subtitle: nil, textExcerpt: "Plain text", thumbnailFileName: nil),
            representations: [
                .init(typeIdentifier: NSPasteboard.PasteboardType.string.rawValue, data: Data(fullText.utf8)),
                .init(typeIdentifier: NSPasteboard.PasteboardType.rtf.rawValue, data: Data(#"{\rtf1\ansi Rich}"#.utf8))
            ],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "plain-write-\(UUID().uuidString)",
            totalSizeBytes: fullText.utf8.count + 20
        ))
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardPasteTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        let changeCount = try await ClipboardPasteboardService.write(
            entry,
            from: history,
            mode: .plainText,
            plainText: fullText,
            pasteboard: pasteboard
        )

        XCTAssertEqual(changeCount, pasteboard.changeCount)
        XCTAssertEqual(pasteboard.string(forType: .string), fullText)
        XCTAssertFalse(pasteboard.types?.contains(.rtf) ?? false)
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.types, [.string])
    }

    func testPlainTextPreparationErrorDoesNotClearExistingClipboard() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let history = try await HistoryStore(configuration: .init(rootURL: temporaryDirectory))
        let entry = try await history.record(CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: "Missing payload", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
            representations: [],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "missing-\(UUID().uuidString)",
            totalSizeBytes: 0
        ))
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardFailureTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("keep this clipboard", forType: .string)

        await assertThrowsAsync { try await ClipboardPasteboardService.write(
            entry,
            from: history,
            mode: .plainText,
            plainText: nil,
            pasteboard: pasteboard
        ) }
        XCTAssertEqual(pasteboard.string(forType: .string), "keep this clipboard")
    }

    func testTemporaryPausePersistsAndManualCaptureOffClearsIt() {
        let suiteName = "ClipboardSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = ClipboardSettings(defaults: defaults)
        let pauseEnd = Date(timeIntervalSince1970: 2_000_000_000)
        settings.capturePausedUntil = pauseEnd

        let restored = ClipboardSettings(defaults: defaults)
        XCTAssertEqual(restored.capturePausedUntil, pauseEnd)
        XCTAssertFalse(restored.shouldCapture(from: nil, now: pauseEnd.addingTimeInterval(-1)))
        XCTAssertTrue(restored.shouldCapture(from: nil, now: pauseEnd))

        restored.isCaptureEnabled = false
        XCTAssertNil(restored.capturePausedUntil)
        XCTAssertFalse(restored.shouldCapture(from: nil, now: pauseEnd.addingTimeInterval(100)))
    }

    func testPauseCoordinatorResumesFromAnInjectedClockAndScheduler() async throws {
        let suiteName = "ClipboardPauseCoordinatorTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = ClipboardSettings(defaults: defaults)
        let scheduler = ManualCapturePauseScheduler()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardPauseTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        var changeCount = 0
        let monitor = ClipboardMonitor(pasteboard: pasteboard, changeCountProvider: { changeCount })
        var currentTime = Date(timeIntervalSince1970: 2_000_000_000)
        var capturedCount = 0
        let coordinator = CapturePauseCoordinator(
            settings: settings,
            now: { currentTime },
            scheduler: scheduler,
            setMonitoring: { shouldMonitor in
                if shouldMonitor {
                    monitor.start(handler: { captures, _ in capturedCount += captures.count })
                } else {
                    monitor.stop()
                }
            }
        )
        defer { monitor.stop(); pasteboard.releaseGlobally() }

        coordinator.reconcile()
        coordinator.pause(for: 5 * 60)
        XCTAssertEqual(settings.capturePausedUntil, currentTime.addingTimeInterval(5 * 60))
        XCTAssertFalse(monitor.isRunning)
        pasteboard.setString("copied while paused", forType: .string)
        changeCount += 1

        currentTime = currentTime.addingTimeInterval(5 * 60 + 1)
        scheduler.fireMostRecent()

        XCTAssertNil(settings.capturePausedUntil)
        XCTAssertTrue(monitor.isRunning)
        monitor.poll()
        await monitor.waitUntilIdle()
        XCTAssertEqual(capturedCount, 0, "Clipboard content copied during the pause must not be captured later.")

        pasteboard.setString("copied after resume", forType: .string)
        changeCount += 1
        monitor.poll()
        await monitor.waitUntilIdle()
        XCTAssertEqual(capturedCount, 1)

        coordinator.pause(for: 60)
        let oldTimer = try XCTUnwrap(scheduler.tasks.last)
        settings.isCaptureEnabled = false
        coordinator.reconcile()
        XCTAssertNil(settings.capturePausedUntil)
        XCTAssertFalse(monitor.isRunning)
        XCTAssertTrue(oldTimer.isCancelled)
        oldTimer.fire()
        XCTAssertFalse(monitor.isRunning, "A stale timer must not restart manually disabled capture.")
    }

    func testQueueBackpressureDefersReadingAndDrainsInOrder() async throws {
        let board = NSPasteboard(name: .init("BoundedQueue-\(UUID())"))
        defer { board.releaseGlobally() }
        var count = 0
        let monitor = ClipboardMonitor(pasteboard: board, changeCountProvider: { count }, maximumPendingBytes: 8, maximumPendingEvents: 2, capturePolicy: .init(maximumEventBytes: 4))
        var gate: CheckedContinuation<Void, Never>?
        var received: [Int] = []
        monitor.start { snapshots, _ in
            received.append(snapshots[0].totalSizeBytes)
            if received.count == 1 { await withCheckedContinuation { gate = $0 } }
        }
        defer { monitor.stop() }
        for text in ["1234", "5678"] {
            board.clearContents(); board.setString(text, forType: .string); count += 1; monitor.poll()
        }
        for _ in 0..<100 where gate == nil { await Task.yield() }
        XCTAssertNotNil(gate)
        XCTAssertEqual(monitor.pendingBytes, 8)
        XCTAssertEqual(monitor.pendingEventCount, 2)
        board.clearContents(); board.setString("last", forType: .string); count += 1; monitor.poll()
        XCTAssertNotNil(monitor.captureNotice)
        XCTAssertEqual(monitor.pendingBytes, 8)
        gate?.resume()
        await monitor.waitUntilIdle()
        XCTAssertEqual(received, [4, 4])
        XCTAssertEqual(monitor.pendingBytes, 0)
        monitor.poll() // The deferred change count is still eligible.
        await monitor.waitUntilIdle()
        XCTAssertEqual(received, [4, 4, 4])
        XCTAssertEqual(monitor.pendingEventCount, 0)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

@MainActor
private final class ManualCapturePauseScheduler: CapturePauseScheduling {
    private(set) var tasks: [ManualCapturePauseTask] = []

    func schedule(after interval: TimeInterval, action: @escaping @MainActor () -> Void) -> CapturePauseScheduledTask {
        let task = ManualCapturePauseTask(interval: interval, action: action)
        tasks.append(task)
        return task
    }

    func fireMostRecent() {
        tasks.last?.fire()
    }
}

@MainActor
private final class ManualCapturePauseTask: CapturePauseScheduledTask {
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

    func cancel() {
        isCancelled = true
    }
}

@MainActor
private func assertThrowsAsync<T>(_ operation: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
    do { _ = try await operation(); XCTFail("Expected an error", file: file, line: line) } catch {}
}
