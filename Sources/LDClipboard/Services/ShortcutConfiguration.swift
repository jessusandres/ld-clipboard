import AppKit
import Combine
import Carbon.HIToolbox
import Foundation

struct ShortcutConfiguration: Codable, Hashable, Sendable {
    var keyCode: UInt16
    var modifiers: UInt32

    static let `default` = ShortcutConfiguration(
        keyCode: UInt16(kVK_ANSI_V),
        modifiers: UInt32(cmdKey | shiftKey)
    )

    init(keyCode: UInt16, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init(event: NSEvent) {
        keyCode = event.keyCode
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        var carbonFlags: UInt32 = 0
        if flags.contains(.command) { carbonFlags |= UInt32(cmdKey) }
        if flags.contains(.control) { carbonFlags |= UInt32(controlKey) }
        if flags.contains(.option) { carbonFlags |= UInt32(optionKey) }
        if flags.contains(.shift) { carbonFlags |= UInt32(shiftKey) }
        modifiers = carbonFlags
    }

    var validationError: String? {
        let allowedModifiers = UInt32(cmdKey | controlKey | optionKey | shiftKey)
        guard modifiers & ~allowedModifiers == 0 else { return "Use Command, Control, Option, or Shift modifiers." }
        guard keyCode < 128, !Self.modifierKeyCodes.contains(keyCode) else {
            return "Choose a regular key, not a modifier key."
        }
        guard modifiers & UInt32(cmdKey | controlKey) != 0 else {
            return "Add Command or Control to the shortcut."
        }
        if keyCode == UInt16(kVK_Escape) {
            return "Escape cancels shortcut recording. Choose another key."
        }
        if Self.isKnownReservedCombination(keyCode: keyCode, modifiers: modifiers) {
            return "That shortcut is reserved by macOS. Choose another combination."
        }
        return nil
    }

    var displayString: String {
        var value = ""
        if modifiers & UInt32(cmdKey) != 0 { value += "⌘" }
        if modifiers & UInt32(controlKey) != 0 { value += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { value += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { value += "⇧" }
        return value + Self.keyName(keyCode)
    }

    var spokenDescription: String {
        var names: [String] = []
        if modifiers & UInt32(cmdKey) != 0 { names.append("Command") }
        if modifiers & UInt32(controlKey) != 0 { names.append("Control") }
        if modifiers & UInt32(optionKey) != 0 { names.append("Option") }
        if modifiers & UInt32(shiftKey) != 0 { names.append("Shift") }
        names.append(Self.keyName(keyCode))
        return names.joined(separator: " + ")
    }

    private static let modifierKeyCodes: Set<UInt16> = [
        UInt16(kVK_Command), UInt16(kVK_RightCommand),
        UInt16(kVK_Shift), UInt16(kVK_RightShift),
        UInt16(kVK_Option), UInt16(kVK_RightOption),
        UInt16(kVK_Control), UInt16(kVK_RightControl),
        UInt16(kVK_CapsLock), UInt16(kVK_Function)
    ]

    private static func isKnownReservedCombination(keyCode: UInt16, modifiers: UInt32) -> Bool {
        let command = UInt32(cmdKey)
        let control = UInt32(controlKey)
        let option = UInt32(optionKey)
        let shift = UInt32(shiftKey)
        if keyCode == UInt16(kVK_Space) && modifiers & (command | control) != 0 { return true }
        if keyCode == UInt16(kVK_Tab) && modifiers & command != 0 { return true }
        if modifiers & command != 0 && [UInt16(kVK_ANSI_Q), UInt16(kVK_ANSI_W), UInt16(kVK_ANSI_H), UInt16(kVK_ANSI_M)].contains(keyCode) {
            return true
        }
        if keyCode == UInt16(kVK_Escape), modifiers & (command | option) == (command | option) { return true }
        if modifiers & command != 0 && modifiers & shift != 0 &&
            [UInt16(kVK_ANSI_3), UInt16(kVK_ANSI_4), UInt16(kVK_ANSI_5)].contains(keyCode) {
            return true
        }
        if modifiers & control != 0 &&
            [UInt16(kVK_UpArrow), UInt16(kVK_DownArrow), UInt16(kVK_LeftArrow), UInt16(kVK_RightArrow)].contains(keyCode) {
            return true
        }
        return false
    }

    private static func keyName(_ keyCode: UInt16) -> String {
        switch keyCode {
        case UInt16(kVK_Return): return "Return"
        case UInt16(kVK_ANSI_KeypadEnter): return "Keypad Enter"
        case UInt16(kVK_Space): return "Space"
        case UInt16(kVK_Delete): return "Delete"
        case UInt16(kVK_ForwardDelete): return "Forward Delete"
        case UInt16(kVK_Escape): return "Escape"
        case UInt16(kVK_LeftArrow): return "←"
        case UInt16(kVK_RightArrow): return "→"
        case UInt16(kVK_UpArrow): return "↑"
        case UInt16(kVK_DownArrow): return "↓"
        default: break
        }
        if let layoutName = keyboardLayoutKeyName(keyCode) {
            return layoutName
        }
        let letters: [UInt16: String] = [
            UInt16(kVK_ANSI_A): "A", UInt16(kVK_ANSI_B): "B", UInt16(kVK_ANSI_C): "C",
            UInt16(kVK_ANSI_D): "D", UInt16(kVK_ANSI_E): "E", UInt16(kVK_ANSI_F): "F",
            UInt16(kVK_ANSI_G): "G", UInt16(kVK_ANSI_H): "H", UInt16(kVK_ANSI_I): "I",
            UInt16(kVK_ANSI_J): "J", UInt16(kVK_ANSI_K): "K", UInt16(kVK_ANSI_L): "L",
            UInt16(kVK_ANSI_M): "M", UInt16(kVK_ANSI_N): "N", UInt16(kVK_ANSI_O): "O",
            UInt16(kVK_ANSI_P): "P", UInt16(kVK_ANSI_Q): "Q", UInt16(kVK_ANSI_R): "R",
            UInt16(kVK_ANSI_S): "S", UInt16(kVK_ANSI_T): "T", UInt16(kVK_ANSI_U): "U",
            UInt16(kVK_ANSI_V): "V", UInt16(kVK_ANSI_W): "W", UInt16(kVK_ANSI_X): "X",
            UInt16(kVK_ANSI_Y): "Y", UInt16(kVK_ANSI_Z): "Z"
        ]
        if let letter = letters[keyCode] { return letter }
        switch keyCode {
        case UInt16(kVK_Return): return "Return"
        case UInt16(kVK_ANSI_KeypadEnter): return "Keypad Enter"
        case UInt16(kVK_Space): return "Space"
        case UInt16(kVK_Delete): return "Delete"
        case UInt16(kVK_ForwardDelete): return "Forward Delete"
        case UInt16(kVK_Escape): return "Escape"
        case UInt16(kVK_LeftArrow): return "←"
        case UInt16(kVK_RightArrow): return "→"
        case UInt16(kVK_UpArrow): return "↑"
        case UInt16(kVK_DownArrow): return "↓"
        default: return "Key \(keyCode)"
        }
    }

    private static func keyboardLayoutKeyName(_ keyCode: UInt16) -> String? {
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutDataProperty = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = unsafeBitCast(layoutDataProperty, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var characterCount = 0
        let status = UCKeyTranslate(
            layout,
            keyCode,
            UInt16(kUCKeyActionDisplay),
            0,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysMask),
            &deadKeyState,
            characters.count,
            &characterCount,
            &characters
        )
        guard status == noErr, characterCount > 0 else { return nil }
        let label = String(decoding: characters.prefix(Int(characterCount)), as: UTF16.self)
        guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return label.uppercased()
    }
}

protocol QuickPasteShortcutRegistering: AnyObject {
    var onPressed: (() -> Void)? { get set }
    var activeConfiguration: ShortcutConfiguration? { get }
    func register(_ configuration: ShortcutConfiguration) throws
    func unregister()
}

@MainActor
final class ShortcutConfigurationController: ObservableObject {
    @Published private(set) var errorMessage: String?
    private let settings: ClipboardSettings
    private let registrar: QuickPasteShortcutRegistering
    private var isSuspended = false

    init(settings: ClipboardSettings, registrar: QuickPasteShortcutRegistering) {
        self.settings = settings
        self.registrar = registrar
    }

    var activeConfiguration: ShortcutConfiguration? { registrar.activeConfiguration }

    func reconcile() {
        guard settings.isShortcutEnabled else {
            registrar.unregister()
            errorMessage = nil
            return
        }
        guard !isSuspended else { return }
        do {
            try registrar.register(settings.shortcutConfiguration)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func save(_ configuration: ShortcutConfiguration) -> String? {
        guard let validationError = configuration.validationError else {
            guard configuration != settings.shortcutConfiguration else {
                errorMessage = nil
                return nil
            }
            if settings.isShortcutEnabled && !isSuspended {
                do {
                    try registrar.register(configuration)
                } catch {
                    errorMessage = error.localizedDescription
                    return error.localizedDescription
                }
            }
            settings.shortcutConfiguration = configuration
            errorMessage = nil
            return nil
        }
        errorMessage = validationError
        return validationError
    }

    func suspendForRecording() {
        guard !isSuspended else { return }
        isSuspended = true
        registrar.unregister()
    }

    func resumeAfterRecording() {
        guard isSuspended else { return }
        isSuspended = false
        reconcile()
    }
}
