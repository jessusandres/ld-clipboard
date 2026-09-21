import Combine
import Foundation
import AppKit

@MainActor
final class ClipboardAppModel: ObservableObject {
    let history: HistoryStore?
    let settings: ClipboardSettings
    let monitor = ClipboardMonitor()
    private let hotKey = GlobalHotKeyManager()
    private let quickPastePanel = QuickPastePanelCoordinator()
    private let statusBarController = StatusBarController()
    private let windowCoordinator = ApplicationWindowCoordinator()
    @Published private(set) var startupError: String?
    @Published private(set) var shortcutError: String?

    init() {
        settings = ClipboardSettings()
        LoginItemService.migrateLegacyRegistrationIfNeeded()
        do {
            var configuration = HistoryStorageConfiguration.production
            configuration.maximumEntryCount = settings.maximumEntryCount
            configuration.maximumStorageBytes = settings.maximumStorageMegabytes * 1024 * 1024
            history = try HistoryStore(configuration: configuration)
        } catch {
            history = nil
            startupError = error.localizedDescription
        }
        hotKey.onPressed = { [weak self] in
            self?.showQuickPastePanel()
        }
        if settings.isCaptureEnabled {
            startMonitoring()
        }
        registerShortcutIfNeeded()
        configureStatusBar()
    }

    func startMonitoring() {
        guard let history else { return }
        monitor.start(shouldCapture: { [weak self] source in
            self?.settings.shouldCapture(from: source) ?? false
        }) { [weak self] captures, source in
            guard let self else { return }
            for capture in captures {
                do {
                    try history.record(capture, source: source)
                } catch {
                    self.startupError = error.localizedDescription
                }
            }
        }
    }

    func updateCaptureState() {
        if settings.isCaptureEnabled {
            startMonitoring()
        } else {
            monitor.stop()
        }
    }

    func updateHistoryLimits() {
        do {
            try history?.updateLimits(
                entryCount: settings.maximumEntryCount,
                storageBytes: settings.maximumStorageMegabytes * 1024 * 1024
            )
        } catch {
            startupError = error.localizedDescription
        }
    }

    func updateShortcutState() {
        hotKey.unregister()
        registerShortcutIfNeeded()
    }

    func requestAutomaticPastePermission() {
        _ = ClipboardPasteboardService.requestPostEventAccess()
        // macOS may show its own sheet first. Recheck after that interaction and
        // take the person directly to the relevant Privacy pane when needed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard !ClipboardPasteboardService.canPostEvents() else { return }
            ClipboardPasteboardService.openAccessibilitySettings()
        }
    }

    func showQuickPastePanel() {
        guard let history else { return }
        statusBarController.closePopover()
        windowCoordinator.closeAll()
        let destination = pasteDestination()
        quickPastePanel.present(
            history: history,
            settings: settings,
            destination: destination,
            colorScheme: settings.appearance.colorScheme,
            onUse: { [weak self] entry in
                self?.use(entry, destination: destination) ?? .failed("Could not prepare the content.")
            },
            onRequestPermission: { [weak self] in
                self?.requestAutomaticPastePermission()
            }
        )
    }

    func showHistoryWindow() {
        guard let history else { return }
        let destination = pasteDestination()
        quickPastePanel.dismiss()
        windowCoordinator.showHistory(
            history: history,
            settings: settings,
            onUse: { [weak self] entry in
                self?.use(entry, destination: destination) ?? .failed("Could not prepare the content.")
            }
        )
    }

    func showSettingsWindow() {
        quickPastePanel.dismiss()
        windowCoordinator.showSettings(model: self)
    }

    private func configureStatusBar() {
        guard let history else { return }
        statusBarController.configure(
            history: history,
            monitor: monitor,
            settings: settings,
            onOpenHistory: { [weak self] in
                self?.statusBarController.closePopover()
                self?.showHistoryWindow()
            },
            onOpenSettings: { [weak self] in
                self?.statusBarController.closePopover()
                self?.showSettingsWindow()
            }
        )
    }

    private func registerShortcutIfNeeded() {
        guard settings.isShortcutEnabled else { return }
        do {
            try hotKey.register()
            shortcutError = nil
        } catch {
            shortcutError = error.localizedDescription
        }
    }

    private func use(_ entry: ClipboardEntry, destination: NSRunningApplication?) -> QuickPasteFeedback {
        guard let history else { return .failed("History is unavailable.") }
        do {
            try ClipboardPasteboardService.write(entry, from: history)
            try history.recordPaste(for: entry.id)
        } catch {
            return .failed(error.localizedDescription)
        }

        guard settings.isAutoPasteEnabled else { return .copied }
        guard ClipboardPasteboardService.canPostEvents() else { return .copiedNeedsPermission }

        guard let destination else {
            return .copied
        }

        quickPastePanel.dismiss()
        windowCoordinator.closeAll()

        guard destination.activate(options: [.activateAllWindows, .activateIgnoringOtherApps]) else {
            return .copied
        }

        // Let the source window resign key status, then paste on the next run-loop turn.
        // This avoids a perceptible fixed delay while still targeting the restored app.
        DispatchQueue.main.async {
            ClipboardPasteboardService.sendPasteShortcut()
        }
        return .pasted
    }

    private func pasteDestination() -> NSRunningApplication? {
        guard let destination = NSWorkspace.shared.frontmostApplication,
              destination.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return nil
        }
        return destination
    }
}
