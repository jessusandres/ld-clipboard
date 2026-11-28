import AppKit
import Combine
import Foundation

@MainActor
final class ClipboardMonitor: ObservableObject {
    @Published private(set) var isRunning = false

    @Published private(set) var captureNotice: String?
    private(set) var pollingCount: UInt64 = 0
    private(set) var pendingBytes = 0
    private(set) var pendingEventCount = 0
    private let maximumPendingBytes: Int
    private let maximumPendingEvents: Int
    private let capturePolicy: ClipboardCapturePolicy
    private var processingTask: Task<Void, Never>?
    private var queue: [(@MainActor ([ClipboardCaptureSnapshot], ClipboardSource?) async -> Void, ClipboardCaptureBatch, ClipboardSource?)] = []
    private let pasteboard: NSPasteboard
    private let changeCountProvider: () -> Int
    private var timer: Timer?
    private var lastChangeCount: Int
    private var ignoredChangeCount: Int?
    private var shouldCapture: (ClipboardSource?) -> Bool = { _ in true }
    private var handler: (@MainActor ([ClipboardCaptureSnapshot], ClipboardSource?) async -> Void)?

    init(pasteboard: NSPasteboard = .general, changeCountProvider: (() -> Int)? = nil, maximumPendingBytes: Int = 64 * 1024 * 1024, maximumPendingEvents: Int = 8, capturePolicy: ClipboardCapturePolicy = .init()) {
        self.capturePolicy = capturePolicy
        self.maximumPendingBytes = max(1, maximumPendingBytes)
        self.maximumPendingEvents = max(1, maximumPendingEvents)
        self.pasteboard = pasteboard
        self.changeCountProvider = changeCountProvider ?? { pasteboard.changeCount }
        self.lastChangeCount = self.changeCountProvider()
    }

    func start(
        pollingInterval: TimeInterval = 0.45,
        pollingTolerance: TimeInterval = 0,
        shouldCapture: @escaping (ClipboardSource?) -> Bool = { _ in true },
        handler: @escaping @MainActor ([ClipboardCaptureSnapshot], ClipboardSource?) async -> Void
    ) {
        guard !isRunning else { return }
        self.shouldCapture = shouldCapture
        self.handler = handler
        lastChangeCount = changeCountProvider()
        ignoredChangeCount = nil
        let timer = Timer(timeInterval: pollingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer.tolerance = max(0, min(pollingTolerance, pollingInterval))
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        isRunning = true
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        shouldCapture = { _ in true }
        handler = nil
        ignoredChangeCount = nil
        isRunning = false
    }

    func ignoreChangeCount(_ changeCount: Int) {
        ignoredChangeCount = changeCount
    }

    func waitUntilIdle() async { await processingTask?.value }

    func poll() {
        guard isRunning else { return }
        pollingCount &+= 1
        let currentChangeCount = changeCountProvider()
        guard currentChangeCount != lastChangeCount else { return }
        if ignoredChangeCount == currentChangeCount {
            ignoredChangeCount = nil
            lastChangeCount = currentChangeCount
            return
        }
        ignoredChangeCount = nil

        let source = NSWorkspace.shared.frontmostApplication.map {
            ClipboardSource(bundleIdentifier: $0.bundleIdentifier, name: $0.localizedName ?? "Application")
        }
        guard shouldCapture(source) else { lastChangeCount = currentChangeCount; return }
        let eventReservation = max(0, min(capturePolicy.maximumEventBytes, maximumPendingBytes))
        guard pendingEventCount < maximumPendingEvents, maximumPendingBytes - pendingBytes >= eventReservation else {
            captureNotice = "Capture is waiting for storage. Some intermediate clipboard changes may be missed."
            return
        }
        lastChangeCount = currentChangeCount
        var policy = capturePolicy
        policy.maximumEventBytes = eventReservation
        let batch = ClipboardCapture.read(from: pasteboard, policy: policy)
        captureNotice = batch.omittedItems > 0 || batch.omittedRepresentations > 0
            ? "Capture limit: \(batch.omittedItems) items and \(batch.omittedRepresentations) representations omitted."
            : nil
        guard !batch.items.isEmpty, let handler else { return }
        pendingBytes += batch.totalSizeBytes
        pendingEventCount += 1
        queue.append((handler, batch, source))
        guard processingTask == nil else { return }
        processingTask = Task { [weak self] in
            guard let self else { return }
            while !self.queue.isEmpty {
                let (handler, batch, source) = self.queue.removeFirst()
                await handler(batch.items, source)
                self.pendingBytes -= batch.totalSizeBytes
                self.pendingEventCount -= 1
            }
            self.processingTask = nil
        }
    }
}
