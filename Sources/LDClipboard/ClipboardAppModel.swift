import Combine
import Foundation
import AppKit

@MainActor
final class ClipboardAppModel: ObservableObject {
    @Published private(set) var history: HistoryStore?
    let settings: ClipboardSettings
    let applicationIdentityService = ApplicationIdentityService()
    let monitor = ClipboardMonitor()
    private let hotKey: QuickPasteShortcutRegistering
    private let shortcutController: ShortcutConfigurationController
    private let quickPastePanel = QuickPastePanelCoordinator()
    private lazy var statusBarController = StatusBarController()
    private let windowCoordinator = ApplicationWindowCoordinator()
    private let now: () -> Date
    private var capturePauseCoordinator: CapturePauseCoordinator?
    private var startupTask: Task<Void, Never>?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var lifecycleObservers: [NSObjectProtocol] = []
    @Published private(set) var startupError: String?
    @Published private(set) var shortcutError: String?

    init(
        settings: ClipboardSettings = ClipboardSettings(),
        historyConfiguration: HistoryStorageConfiguration = .production,
        systemIntegrationEnabled: Bool = true,
        now: @escaping () -> Date = { .now },
        pauseScheduler: CapturePauseScheduling = RunLoopCapturePauseScheduler(),
        shortcutRegistrar: QuickPasteShortcutRegistering = GlobalHotKeyManager()
    ) {
        self.now = now
        self.settings = settings
        hotKey = shortcutRegistrar
        shortcutController = ShortcutConfigurationController(settings: settings, registrar: shortcutRegistrar)
        if systemIntegrationEnabled { LoginItemService.migrateLegacyRegistrationIfNeeded() }
        hotKey.onPressed = { [weak self] in
            self?.showQuickPastePanel()
        }
        capturePauseCoordinator = CapturePauseCoordinator(
            settings: settings,
            now: now,
            scheduler: pauseScheduler
        ) { [weak self] shouldMonitor in
            if shouldMonitor && systemIntegrationEnabled {
                self?.startMonitoring()
            } else {
                self?.monitor.stop()
            }
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler {
            Task {
                await ClipboardTextService.shared.purgeCache()
                await ThumbnailCache.shared.purge()
            }
        }
        pressure.resume()
        memoryPressureSource = pressure
        if systemIntegrationEnabled {
            observeCaptureLifecycle()
            reconcileCaptureState()
            registerShortcutIfNeeded()
        }
        startupTask = Task {
            do {
                var configuration = historyConfiguration
                configuration.maximumEntryCount = settings.maximumEntryCount
                configuration.maximumStorageBytes = settings.maximumStorageMegabytes * 1024 * 1024
                history = try await HistoryStore(configuration: configuration)
            } catch {
                history = nil
                startupError = error.localizedDescription
            }
            if systemIntegrationEnabled {
                reconcileCaptureState()
                configureStatusBar()
            }
        }
    }

    func waitUntilReady() async { await startupTask?.value }

    func prepareForTermination() async {
        await startupTask?.value
        monitor.stop()
        await monitor.waitUntilIdle()
        await history?.flush()
    }

    func startMonitoring() {
        guard let history, settings.shouldCapture(from: nil), !monitor.isRunning else { return }
        monitor.start(shouldCapture: { [weak self] source in
            guard let self else { return false }
            if let pausedUntil = self.settings.capturePausedUntil, pausedUntil <= self.now() {
                self.reconcileCaptureState()
                return false
            }
            return self.settings.shouldCapture(from: source)
        }) { [weak self] captures, source in
            guard let self else { return }
            do {
                try await history.recordSnapshots(captures, source: source, capturedAt: self.now())
            } catch {
                self.startupError = error.localizedDescription
            }
        }
    }

    func updateCaptureState() {
        reconcileCaptureState()
    }

    func pauseCapture(for duration: TimeInterval) {
        capturePauseCoordinator?.pause(for: duration)
    }

    func resumeCaptureNow() {
        capturePauseCoordinator?.resumeNow()
    }

    func reconcileCaptureState(now overrideNow: Date? = nil) {
        capturePauseCoordinator?.reconcile(now: overrideNow)
    }

    func updateHistoryLimits() {
        Task {
            do {
                try await history?.updateLimits(
                    entryCount: settings.maximumEntryCount,
                    storageBytes: settings.maximumStorageMegabytes * 1024 * 1024
                )
            } catch {
                startupError = error.localizedDescription
            }
        }
    }

    func updateShortcutState() {
        shortcutController.reconcile()
        shortcutError = shortcutController.errorMessage
    }

    @discardableResult
    func saveShortcutConfiguration(_ configuration: ShortcutConfiguration) -> String? {
        let error = shortcutController.save(configuration)
        shortcutError = shortcutController.errorMessage
        return error
    }

    func beginShortcutRecording() {
        shortcutController.suspendForRecording()
    }

    func endShortcutRecording() {
        shortcutController.resumeAfterRecording()
        shortcutError = shortcutController.errorMessage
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
            onUse: { [weak self] entry, mode in
                await self?.use(entry, mode: mode, destination: destination) ?? .failed("Could not prepare the content.")
            },
            onOwnClipboardWrite: { [weak self] changeCount in self?.monitor.ignoreChangeCount(changeCount) },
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
            onUse: { [weak self] entry, mode in
                await self?.use(entry, mode: mode, destination: destination) ?? .failed("Could not prepare the content.")
            },
            onOwnClipboardWrite: { [weak self] changeCount in self?.monitor.ignoreChangeCount(changeCount) }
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
            onPauseCapture: { [weak self] duration in self?.pauseCapture(for: duration) },
            onResumeCapture: { [weak self] in self?.resumeCaptureNow() },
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
        shortcutController.reconcile()
        shortcutError = shortcutController.errorMessage
    }

    private func use(
        _ entry: ClipboardEntry,
        mode: PasteMode,
        destination: NSRunningApplication?
    ) async -> QuickPasteFeedback {
        guard let history else { return .failed("History is unavailable.") }
        var plainText: String?
        if mode == .plainText {
            if let cached = await ClipboardTextService.shared.cachedText(for: entry) {
                plainText = cached
            } else {
                let document: ClipboardSearchDocument
                do {
                    document = try await history.snapshotTextDocument(for: entry)
                } catch {
                    return .failed("Could not prepare plain text: \(error.localizedDescription)")
                }
                switch await ClipboardTextService.shared.extractText(for: entry, payloads: document.payloads) {
                case let .text(text):
                    plainText = text
                case .cancelled:
                    return .failed("Text preparation was cancelled.")
                case .notText:
                    return .failed(ClipboardPasteError.notTextContent.localizedDescription)
                case let .unavailable(message):
                    return .failed("Could not prepare plain text: \(message)")
                }
            }
        }

        let changeCount: Int
        do {
            changeCount = try await ClipboardPasteboardService.write(
                entry,
                from: history,
                mode: mode,
                plainText: plainText
            )
            monitor.ignoreChangeCount(changeCount)
            try await history.recordPaste(for: entry.id)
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

    private func observeCaptureLifecycle() {
        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reconcileCaptureState() }
        }
        let activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reconcileCaptureState() }
        }
        let clockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("NSSystemClockDidChange"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reconcileCaptureState() }
        }
        lifecycleObservers = [wakeObserver, activeObserver, clockObserver]
    }
}
