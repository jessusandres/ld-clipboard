import AppKit
import ImageIO
import SwiftUI
import XCTest
@testable import LDClipboard

/// Opt-in, synthetic scenarios. Run each in its own process through profile-runtime.py.
@MainActor
final class RuntimePerformanceTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    func testRuntimeIdle() async throws {
        try requireOptIn()
        let board = NSPasteboard(name: .init("RuntimeIdle-\(UUID())"))
        defer { board.releaseGlobally() }
        let seconds = Double(environment["LD_IDLE_SECONDS"] ?? "600") ?? 600
        let tolerance = Double(environment["LD_TIMER_TOLERANCE"] ?? "0") ?? 0
        let monitor = ClipboardMonitor(pasteboard: board)
        monitor.start(pollingTolerance: tolerance) { _, _ in XCTFail("An unchanged private pasteboard must not produce captures") }
        defer { monitor.stop() }
        emit("begin", stage: "idle", values: ["seconds": seconds, "tolerance": tolerance])
        try await Task.sleep(for: .seconds(seconds))
        emit("end", stage: "idle", values: ["polls": monitor.pollingCount])
        XCTAssertGreaterThan(monitor.pollingCount, 0)
    }

    func testRuntimeCapture() async throws {
        try requireOptIn()
        let count = Int(environment["LD_CAPTURE_ITEMS"] ?? "20") ?? 20
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = try await HistoryStore(configuration: .init(rootURL: directory))
        let board = NSPasteboard(name: .init("RuntimeCapture-\(UUID())"))
        defer { board.releaseGlobally() }
        var changeCount = 0
        let monitor = ClipboardMonitor(pasteboard: board, changeCountProvider: { changeCount })
        var retainedBytes = 0
        monitor.start { snapshots, _ in
            retainedBytes += snapshots.reduce(0) { $0 + $1.totalSizeBytes }
            do { try await history.recordSnapshots(snapshots, source: nil, capturedAt: .now) }
            catch { XCTFail("Synthetic capture could not be stored: \(error)") }
        }
        defer { monitor.stop() }
        let events = Int(environment["LD_CAPTURE_EVENTS"] ?? "1") ?? 1
        for eventIndex in 1...max(1, events) {
            retainedBytes = 0
            // The provider runs separately so its large fixture buffers are not charged to the receiver.
            let producerPath = try XCTUnwrap(environment["LD_FIXTURE_PRODUCER"])
            let producer = Process()
            producer.executableURL = URL(fileURLWithPath: producerPath)
            producer.arguments = [board.name.rawValue, String(count)]
            let ready = Pipe()
            producer.standardOutput = ready
            producer.standardError = FileHandle.nullDevice
            try producer.run()
            defer { if producer.isRunning { producer.terminate() }; producer.waitUntilExit() }
            guard try ready.fileHandleForReading.read(upToCount: 1) == Data([82]) else {
                XCTFail("Synthetic provider did not initialize")
                return
            }
            changeCount += 1
            emit("begin", stage: "capture", values: ["items": count, "event_index": eventIndex])
            let start = ContinuousClock.now
            monitor.poll()
            await monitor.waitUntilIdle()
            emit("end", stage: "capture", values: ["ms": milliseconds(start), "retained_payload_bytes": retainedBytes,
                                                    "saved_entries": history.entries.count])
            XCTAssertGreaterThan(retainedBytes, 0)
            XCTAssertGreaterThan(history.entries.count, 0)
            XCTAssertLessThanOrEqual(retainedBytes, 32 * 1024 * 1024)
            XCTAssertEqual(monitor.pendingBytes, 0)
            try await history.clearHistory(keepingPinned: false)
            board.clearContents()
            try await Task.sleep(for: .milliseconds(250))
            emit("checkpoint", stage: "after_cleanup")
        }

    }

    func testRuntimeImages() async throws {
        try requireOptIn()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = try await HistoryStore(configuration: .init(rootURL: directory))
        for (width, height) in [(6_000, 4_000), (6_500, 4_000)] {
            let data = try autoreleasepool { try png(width: width, height: height) }
            emit("begin", stage: "image", values: ["pixels": width * height, "compressed_bytes": data.count])
            let start = ContinuousClock.now
            let entry = try await history.record(capture(data, type: "public.png", id: "image-\(width)", kind: .image))
            emit("end", stage: "image", values: ["ms": milliseconds(start), "has_thumbnail": entry.preview.thumbnailFileName != nil])
            XCTAssertEqual(entry.preview.thumbnailFileName != nil, width == 6_000)
            let original = try await history.data(for: entry.representations[0])
            XCTAssertEqual(original, data)
        }
        try await history.clearHistory(keepingPinned: false)
        try await Task.sleep(for: .milliseconds(250))
        emit("checkpoint", stage: "after_cleanup")
    }

    func testRuntimeSearchWithUI() async throws {
        try requireOptIn()
        _ = NSApplication.shared
        let count = Int(environment["LD_SEARCH_ENTRIES"] ?? "2000") ?? 2_000
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = isolatedSettings()
        let history = try await HistoryStore(configuration: .init(rootURL: directory, maximumEntryCount: count))
        let bytes = count == 200 ? 256 * 1024 : 32 * 1024
        let data = Data(repeating: 120, count: bytes)
        try await history.recordBatch((0..<count).map { capture(data, id: "search-\($0)") })
        let service = ClipboardTextService()
        let controller = ClipboardSearchController(service: service)
        let window = NSWindow(contentRect: .init(x: -10000, y: -10000, width: 760, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: ClipboardHistoryView(
            history: history, settings: settings, onUse: { _, _ in .copied }, onOwnClipboardWrite: { _ in },
            searchController: controller).environmentObject(PresentationActivity()))
        window.orderFront(nil)
        defer { controller.cancel(); window.orderOut(nil); window.contentViewController = nil; window.close() }
        try await Task.sleep(for: .milliseconds(50))
        var samples: [Double] = []
        emit("begin", stage: "search_ui", values: ["entries": count, "payload_bytes": bytes * count])
        for index in 0..<30 {
            let start = ContinuousClock.now
            controller.update(entries: history.entries, history: history, query: "missing \(index)", kind: nil, pinnedOnly: false)
            while controller.isSearching { try await Task.sleep(for: .milliseconds(1)) }
            // Include debounce and a forced AppKit layout/display; this is not a GPU presentation timestamp.
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            samples.append(milliseconds(start))
            XCTAssertTrue(controller.filteredEntries.isEmpty)
            XCTAssertFalse(controller.hasIncompleteContent)
        }
        emit("end", stage: "search_ui", values: ["samples_ms": samples, "cached_text_bytes": await service.cachedTextByteCount()])
        let cachedBytes = await service.cachedTextByteCount()
        XCTAssertLessThanOrEqual(cachedBytes, 32 * 1024 * 1024)
        await service.purgeCache()
        try await history.clearHistory(keepingPinned: false)
        try await Task.sleep(for: .milliseconds(250))
        emit("checkpoint", stage: "after_cleanup")
    }

    func testRuntimeWindowCycles() async throws {
        try requireOptIn()
        _ = NSApplication.shared
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = isolatedSettings()
        settings.isCaptureEnabled = false
        let model = ClipboardAppModel(settings: settings, historyConfiguration: .init(rootURL: directory), systemIntegrationEnabled: false)
        await model.waitUntilReady()
        let history = try XCTUnwrap(model.history)
        try await history.recordBatch((0..<200).map { capture(Data("synthetic \($0)".utf8), id: "cycle-\($0)") })
        let image = try png(width: 1600, height: 800)
        try await history.recordBatch((0..<3).map { capture(image, type: "public.png", id: "cycle-image-\($0)", kind: .image) })
        let coordinator = ApplicationWindowCoordinator(presentWindow: presentOffscreen)
        let panel = QuickPastePanelCoordinator(presentWindow: presentOffscreen)
        var weakControllers: [WeakController] = []
        emit("begin", stage: "window_cycles")
        for iteration in 1...100 {
            coordinator.showHistory(history: history, settings: settings, onUse: { _, _ in .copied }, onOwnClipboardWrite: { _ in })
            try await settleAndTrack(&weakControllers)
            coordinator.closeAll()
            panel.present(history: history, settings: settings, destination: nil, colorScheme: nil,
                          onUse: { _, _ in .copied }, onOwnClipboardWrite: { _ in }, onRequestPermission: {})
            try await settleAndTrack(&weakControllers)
            panel.dismiss()
            coordinator.showSettings(model: model)
            try await settleAndTrack(&weakControllers)
            coordinator.closeAll()
            if [10, 25, 50, 100].contains(iteration) {
                try await Task.sleep(for: .milliseconds(100))
                let alive = weakControllers.filter { $0.value != nil }.count
                emit("checkpoint", stage: "window_cycles", values: ["cycles": iteration, "live_hosting_controllers": alive,
                                                                     "appkit_windows": NSApp.windows.count])
            }
        }
        try await Task.sleep(for: .milliseconds(250))
        let alive = weakControllers.filter { $0.value != nil }.count
        emit("end", stage: "window_cycles", values: ["live_hosting_controllers": alive])
        XCTAssertEqual(alive, 0)
        await model.prepareForTermination()
    }

    private func settleAndTrack(_ controllers: inout [WeakController]) async throws {
        try await Task.sleep(for: .milliseconds(20))
        for window in NSApp.windows where window.isVisible {
            if let controller = window.contentViewController { controllers.append(WeakController(controller)) }
        }
    }

    private func presentOffscreen(_ window: NSWindow) {
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    private func isolatedSettings() -> ClipboardSettings {
        let suite = "RuntimePerformance-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return ClipboardSettings(defaults: defaults)
    }

    private func capture(_ data: Data, type: String = "public.utf8-plain-text", id: String, kind: ClipboardEntryKind = .text) -> CapturedClipboardItem {
        CapturedClipboardItem(kind: kind, preview: .init(title: "Synthetic \(id)", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
                              representations: [.init(typeIdentifier: type, data: data)], fileURLs: [], skippedTypeIdentifiers: [],
                              fingerprint: id, totalSizeBytes: data.count)
    }

    private func png(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.8, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func requireOptIn() throws {
        guard environment["LD_RUN_RUNTIME_BENCHMARKS"] == "1" else { throw XCTSkip("Opt-in runtime profiling scenario") }
    }
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RuntimePerformance-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func milliseconds(_ start: ContinuousClock.Instant) -> Double {
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    }
    private func emit(_ event: String, stage: String, values: [String: Any] = [:]) {
        var payload = values
        payload["event"] = event
        payload["stage"] = stage
        let data = try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        FileHandle.standardOutput.write(Data("RUNTIME_EVENT ".utf8) + data + Data([10]))
    }
}

@MainActor
private final class WeakController {
    weak var value: NSViewController?
    init(_ value: NSViewController) { self.value = value }
}
