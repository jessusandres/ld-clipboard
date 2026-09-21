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
    case cleared
    case failed(String)

    var message: String {
        switch self {
        case .pasted: "Pasted into the previous app"
        case .copied: "Content copied; press ⌘V to paste"
        case .copiedNeedsPermission: "Content copied. Enable Accessibility to paste automatically."
        case .deleted: "Item removed from history"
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
    static func write(_ entry: ClipboardEntry, from history: HistoryStore) throws {
        let pasteboard = NSPasteboard.general
        let item = NSPasteboardItem()
        for representation in entry.representations {
            let data = try history.data(for: representation)
            item.setData(data, forType: NSPasteboard.PasteboardType(representation.typeIdentifier))
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            throw ClipboardPasteError.couldNotWrite
        }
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

    var errorDescription: String? {
        switch self {
        case .couldNotWrite: "Could not restore the clipboard content."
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

final class GlobalHotKeyManager {
    private static let identifier = EventHotKeyID(signature: 0x4C444350, id: 1) // LDCP
    private static let eventHandler: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return noErr }
        let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
        return manager.handle(event)
    }

    var onPressed: (() -> Void)?
    private var hotKeyReference: EventHotKeyRef?
    private var eventHandlerReference: EventHandlerRef?

    deinit {
        unregister()
    }

    func register() throws {
        guard hotKeyReference == nil else { return }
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

        var reference: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_V),
            UInt32(cmdKey | shiftKey),
            Self.identifier,
            GetEventDispatcherTarget(),
            0,
            &reference
        )
        guard registerStatus == noErr else {
            if let eventHandlerReference { RemoveEventHandler(eventHandlerReference) }
            self.eventHandlerReference = nil
            throw GlobalHotKeyError(status: registerStatus)
        }
        hotKeyReference = reference
    }

    func unregister() {
        if let hotKeyReference { UnregisterEventHotKey(hotKeyReference) }
        if let eventHandlerReference { RemoveEventHandler(eventHandlerReference) }
        hotKeyReference = nil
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
        guard status == noErr, receivedIdentifier.signature == Self.identifier.signature else { return status }
        // GetEventDispatcherTarget entrega este evento en el run loop principal de la app.
        onPressed?()
        return noErr
    }
}

struct GlobalHotKeyError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        "Could not register ⌘⇧V (code \(status))."
    }
}

@MainActor
final class QuickPastePanelCoordinator {
    private var panel: NSPanel?
    private let panelContentSize = NSSize(width: 760, height: 480)

    func present(
        history: HistoryStore,
        settings: ClipboardSettings,
        destination: NSRunningApplication?,
        colorScheme: ColorScheme?,
        onUse: @escaping (ClipboardEntry) -> QuickPasteFeedback,
        onRequestPermission: @escaping () -> Void
    ) {
        dismiss()
        let panel = NSPanel(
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
            onOpenURL: ClipboardEntryActions.openURL,
            onRevealFile: ClipboardEntryActions.revealFile,
            onRequestPermission: onRequestPermission,
            onDismiss: { [weak self] in self?.dismiss() },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
        .preferredColorScheme(colorScheme)
        .frame(width: panelContentSize.width, height: panelContentSize.height)
        panel.contentViewController = NSHostingController(rootView: view)
        panel.setContentSize(panelContentSize)
        panel.center()
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }
}
