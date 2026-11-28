import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import ServiceManagement
import SwiftUI

enum QuickPasteFeedback: Equatable {
    case pasted
    case copied
    case copiedNeedsPermission
    case deleted
    case restored
    case cleared
    case failed(String)

    var message: String {
        switch self {
        case .pasted: "Pasted into the previous app"
        case .copied: "Content copied; press ⌘V to paste"
        case .copiedNeedsPermission: "Content copied. Enable Accessibility to paste automatically."
        case .deleted: "Item removed from history"
        case .restored: "Item restored to history"
        case .cleared: "History cleared"
        case let .failed(message): message
        }
    }

    var shouldDismissPanel: Bool {
        self == .pasted
    }
}

enum ClipboardPasteboardService {
    @MainActor
    @discardableResult
    static func write(
        _ entry: ClipboardEntry,
        from history: HistoryStore,
        mode: PasteMode = .original,
        plainText: String? = nil,
        pasteboard: NSPasteboard = .general
    ) async throws -> Int {
        let span = PerformanceSpan("paste.prepare", bytes: entry.totalSizeBytes)
        defer { span.end() }
        let representations = mode == .original ? try await history.snapshotRepresentations(for: entry) : []
        try Task.checkCancellation()
        let item = NSPasteboardItem()
        switch mode {
        case .original:
            for representation in representations {
                item.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.typeIdentifier))
            }
        case .plainText:
            guard entry.kind == .text || entry.kind == .url else { throw ClipboardPasteError.notTextContent }
            guard let plainText else { throw ClipboardPasteError.textUnavailable }
            item.setString(plainText, forType: .string)
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            throw ClipboardPasteError.couldNotWrite
        }
        return pasteboard.changeCount
    }

    static func canPostEvents() -> Bool {
        CGPreflightPostEventAccess()
    }

    static func requestPostEventAccess() -> Bool {
        CGRequestPostEventAccess()
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    static func sendPasteShortcut() {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

enum ClipboardPasteError: LocalizedError {
    case couldNotWrite
    case notTextContent
    case textUnavailable

    var errorDescription: String? {
        switch self {
        case .couldNotWrite: "Could not restore the clipboard content."
        case .notTextContent: "This item does not contain text that can be pasted without formatting."
        case .textUnavailable: "Could not read the saved text. The clipboard was not changed."
        }
    }
}

enum ClipboardEntryActions {
    static func openURL(for entry: ClipboardEntry) {
        guard let url = URL(string: entry.preview.title) else { return }
        NSWorkspace.shared.open(url)
    }

    static func revealFile(for entry: ClipboardEntry) {
        guard let file = entry.files.first, file.isAvailable else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}

enum LoginItemService {
    private static let metadataMigrationKey = "loginItemMetadataMigration.clipboardBundle.v1"

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func migrateLegacyRegistrationIfNeeded(defaults: UserDefaults = .standard) {
        let installedPath = Bundle.main.bundleURL.standardizedFileURL.path
        guard installedPath == "/Applications/Clipboard.app",
              !defaults.bool(forKey: metadataMigrationKey) else {
            return
        }

        do {
            switch SMAppService.mainApp.status {
            case .enabled, .requiresApproval:
                try SMAppService.mainApp.unregister()
                try SMAppService.mainApp.register()
            case .notFound:
                try? SMAppService.mainApp.unregister()
                try SMAppService.mainApp.register()
            case .notRegistered:
                break
            @unknown default:
                return
            }
            defaults.set(true, forKey: metadataMigrationKey)
        } catch {
            // Keep the migration pending so a later launch can retry safely.
        }
    }
}

final class GlobalHotKeyManager: QuickPasteShortcutRegistering {
    private static let signature: OSType = 0x4C444350 // LDCP
    private static let eventHandler: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return noErr }
        let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
        return manager.handle(event)
    }

    var onPressed: (() -> Void)?
    private(set) var activeConfiguration: ShortcutConfiguration?
    private var hotKeyReference: EventHotKeyRef?
    private var activeIdentifier: EventHotKeyID?
    private var retiredHotKeyReferences: [EventHotKeyRef] = []
    private var eventHandlerReference: EventHandlerRef?
    private var nextIdentifier: UInt32 = 1

    deinit {
        unregister()
    }

    func register(_ configuration: ShortcutConfiguration) throws {
        if configuration == activeConfiguration, hotKeyReference != nil { return }
        if let validationError = configuration.validationError {
            throw GlobalHotKeyError(status: OSStatus(paramErr), configuration: configuration, detail: validationError)
        }
        if eventHandlerReference == nil {
            var eventSpec = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let installStatus = InstallEventHandler(
                GetEventDispatcherTarget(),
                Self.eventHandler,
                1,
                &eventSpec,
                Unmanaged.passUnretained(self).toOpaque(),
                &eventHandlerReference
            )
            guard installStatus == noErr else { throw GlobalHotKeyError(status: installStatus) }
        }

        let candidateIdentifier = EventHotKeyID(signature: Self.signature, id: nextIdentifier)
        nextIdentifier &+= 1
        var reference: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            UInt32(configuration.keyCode),
            configuration.modifiers,
            candidateIdentifier,
            GetEventDispatcherTarget(),
            0,
            &reference
        )
        guard registerStatus == noErr else {
            if hotKeyReference == nil, let eventHandlerReference {
                RemoveEventHandler(eventHandlerReference)
                self.eventHandlerReference = nil
            }
            throw GlobalHotKeyError(status: registerStatus, configuration: configuration)
        }

        if let existingReference = hotKeyReference {
            let unregisterStatus = UnregisterEventHotKey(existingReference)
            guard unregisterStatus == noErr else {
                if let reference, UnregisterEventHotKey(reference) != noErr {
                    retiredHotKeyReferences.append(reference)
                }
                throw GlobalHotKeyError(status: unregisterStatus, configuration: configuration)
            }
        }

        hotKeyReference = reference
        activeIdentifier = candidateIdentifier
        activeConfiguration = configuration
    }

    func unregister() {
        if let hotKeyReference { UnregisterEventHotKey(hotKeyReference) }
        for reference in retiredHotKeyReferences { UnregisterEventHotKey(reference) }
        if let eventHandlerReference { RemoveEventHandler(eventHandlerReference) }
        hotKeyReference = nil
        activeIdentifier = nil
        activeConfiguration = nil
        retiredHotKeyReferences.removeAll()
        eventHandlerReference = nil
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var receivedIdentifier = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &receivedIdentifier
        )
        guard status == noErr,
              receivedIdentifier.signature == Self.signature,
              receivedIdentifier.id == activeIdentifier?.id else { return status }
        // GetEventDispatcherTarget entrega este evento en el run loop principal de la app.
        onPressed?()
        return noErr
    }
}

struct GlobalHotKeyError: LocalizedError {
    let status: OSStatus
    var configuration: ShortcutConfiguration? = nil
    var detail: String? = nil

    var errorDescription: String? {
        if let detail { return detail }
        let shortcut = configuration?.spokenDescription ?? "shortcut"
        return "Could not register \(shortcut) (code \(status))."
    }
}

@MainActor
final class QuickPastePanelCoordinator {
    private let presentWindow: (@MainActor (NSWindow) -> Void)?

    init(presentWindow: (@MainActor (NSWindow) -> Void)? = nil) { self.presentWindow = presentWindow }
    private var panel: NSPanel?
    private let panelContentSize = NSSize(width: 760, height: 480)

    func present(
        history: HistoryStore,
        settings: ClipboardSettings,
        destination: NSRunningApplication?,
        colorScheme: ColorScheme?,
        onUse: @escaping (ClipboardEntry, PasteMode) async -> QuickPasteFeedback,
        onOwnClipboardWrite: @escaping (Int) -> Void,
        onRequestPermission: @escaping () -> Void
    ) {
        dismiss()
        let span = PerformanceSpan("panel.present")
        defer { span.end() }
        let panel = QuickPastePanel(
            contentRect: NSRect(origin: .zero, size: panelContentSize),
            styleMask: [.titled, .fullSizeContentView, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.identifier = NSUserInterfaceItemIdentifier("quickPastePanel")
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = panelContentSize
        panel.contentMaxSize = panelContentSize

        let view = QuickPastePanelView(
            history: history,
            settings: settings,
            destinationName: destination?.localizedName,
            onUse: onUse,
            onOwnClipboardWrite: onOwnClipboardWrite,
            onOpenURL: ClipboardEntryActions.openURL,
            onRevealFile: ClipboardEntryActions.revealFile,
            onRequestPermission: onRequestPermission,
            onDismiss: { [weak self] in self?.dismiss() },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
        .environmentObject(panel.activity)
        .preferredColorScheme(colorScheme)
        .frame(width: panelContentSize.width, height: panelContentSize.height)
        panel.contentViewController = NSHostingController(rootView: view)
        panel.setContentSize(panelContentSize)
        panel.center()
        self.panel = panel
        if let presentWindow { presentWindow(panel) }
        else {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private final class QuickPastePanel: NSPanel {
    let activity = PresentationActivity()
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
}
