import AppKit
import Combine
import Foundation

@MainActor
final class ClipboardMonitor: ObservableObject {
    @Published private(set) var isRunning = false

    private var timer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var shouldCapture: (ClipboardSource?) -> Bool = { _ in true }
    private var handler: (([CapturedClipboardItem], ClipboardSource?) -> Void)?

    func start(
        pollingInterval: TimeInterval = 0.45,
        shouldCapture: @escaping (ClipboardSource?) -> Bool = { _ in true },
        handler: @escaping ([CapturedClipboardItem], ClipboardSource?) -> Void
    ) {
        guard !isRunning else { return }
        self.shouldCapture = shouldCapture
        self.handler = handler
        lastChangeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: pollingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        isRunning = true
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        shouldCapture = { _ in true }
        handler = nil
        isRunning = false
    }

    private func poll() {
        let pasteboard = NSPasteboard.general
        let currentChangeCount = pasteboard.changeCount
        guard currentChangeCount != lastChangeCount else { return }
        lastChangeCount = currentChangeCount

        let source = NSWorkspace.shared.frontmostApplication.map {
            ClipboardSource(bundleIdentifier: $0.bundleIdentifier, name: $0.localizedName ?? "Application")
        }
        guard shouldCapture(source) else { return }
        let captures = ClipboardCapture.capture(from: pasteboard)
        guard !captures.isEmpty else { return }
        handler?(captures, source)
    }
}
