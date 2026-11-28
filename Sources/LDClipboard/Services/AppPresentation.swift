import AppKit
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private var makeContent: (() -> NSViewController)?
    private let statusItem = NSStatusBar.system.statusItem(withLength: 16)
    private let popover = NSPopover()

    func configure(
        history: HistoryStore,
        monitor: ClipboardMonitor,
        settings: ClipboardSettings,
        onPauseCapture: @escaping (TimeInterval) -> Void,
        onResumeCapture: @escaping () -> Void,
        onOpenHistory: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        guard let button = statusItem.button else { return }
        button.image = statusBarIcon()
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.target = self
        button.action = #selector(togglePopover)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        popover.behavior = .transient
        popover.contentSize = NSSize(width: 360, height: 375)
        popover.delegate = self
        makeContent = { NSHostingController(
            rootView: MenuBarPopoverView(
                history: history,
                monitor: monitor,
                settings: settings,
                onPauseCapture: onPauseCapture,
                onResumeCapture: onResumeCapture,
                onOpenHistory: onOpenHistory,
                onOpenSettings: onOpenSettings
            )
        ) }
    }

    func popoverDidClose(_ notification: Notification) { popover.contentViewController = nil }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            popover.contentViewController = makeContent?()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func closePopover() {
        popover.performClose(nil)
    }

    private func statusBarIcon() -> NSImage? {
        guard let symbol = NSImage(
            systemSymbolName: "clipboard",
            accessibilityDescription: "Clipboard"
        )?.withSymbolConfiguration(.init(pointSize: 16, weight: .medium)) else {
            return nil
        }

        symbol.size = NSSize(width: 16, height: 16)
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            symbol.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "Clipboard"
        return icon
    }
}

@MainActor
final class ApplicationWindowCoordinator {
    private let presentWindow: (@MainActor (NSWindow) -> Void)?

    init(presentWindow: (@MainActor (NSWindow) -> Void)? = nil) { self.presentWindow = presentWindow }
    private var historyWindow: NSWindow?
    private var settingsWindow: NSWindow?

    func showHistory(
        history: HistoryStore,
        settings: ClipboardSettings,
        onUse: @escaping (ClipboardEntry, PasteMode) async -> QuickPasteFeedback,
        onOwnClipboardWrite: @escaping (Int) -> Void
    ) {
        settingsWindow?.orderOut(nil)
        let activity = PresentationActivity()
        let rootView = ClipboardHistoryView(
            history: history,
            settings: settings,
            onUse: onUse,
            onOwnClipboardWrite: onOwnClipboardWrite
        )
            .environmentObject(activity)
            .preferredColorScheme(settings.appearance.colorScheme)
        let window = window(
            existing: historyWindow,
            title: "History",
            contentSize: NSSize(width: 760, height: 480),
            rootView: rootView
        )
        window.identifier = NSUserInterfaceItemIdentifier("historyWindow")
        (window as? EscapeClosableWindow)?.activity = activity
        historyWindow = window
        present(window)
    }

    func showSettings(model: ClipboardAppModel) {
        historyWindow?.orderOut(nil)
        let rootView = SettingsView(model: model)
            .preferredColorScheme(model.settings.appearance.colorScheme)
        let window = window(
            existing: settingsWindow,
            title: "Settings",
            contentSize: NSSize(width: 560, height: 460),
            rootView: rootView
        )
        settingsWindow = window
        present(window)
    }

    func closeAll() {
        historyWindow?.orderOut(nil)
        settingsWindow?.orderOut(nil)
    }

    private func window<Content: View>(
        existing: NSWindow?,
        title: String,
        contentSize: NSSize,
        rootView: Content
    ) -> NSWindow {
        let window = existing ?? EscapeClosableWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: rootView)
        window.setContentSize(contentSize)
        if existing == nil {
            window.center()
        }
        return window
    }

    private func present(_ window: NSWindow) {
        let span = PerformanceSpan("window.present")
        defer { span.end() }
        if let presentWindow { presentWindow(window); return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

@MainActor
final class PresentationActivity: ObservableObject {
    @Published var isActive = true
}

private final class EscapeClosableWindow: NSWindow {
    var activity = PresentationActivity()

    override func orderOut(_ sender: Any?) {
        activity.isActive = false
        super.orderOut(sender)
        contentViewController = nil
    }

    override func close() {
        activity.isActive = false
        super.close()
        contentViewController = nil
    }

    override func miniaturize(_ sender: Any?) { activity.isActive = false; super.miniaturize(sender) }
    override func deminiaturize(_ sender: Any?) { super.deminiaturize(sender); activity.isActive = true }

    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}
