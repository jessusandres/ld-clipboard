import Carbon.HIToolbox
import XCTest
@testable import LDClipboard

@MainActor
final class ShortcutConfigurationTests: XCTestCase {
    func testDefaultAndValidationRules() {
        let configuration = ShortcutConfiguration.default
        XCTAssertEqual(configuration.keyCode, UInt16(kVK_ANSI_V))
        XCTAssertEqual(configuration.modifiers, UInt32(cmdKey | shiftKey))
        XCTAssertNil(configuration.validationError)
        XCTAssertTrue(configuration.displayString.hasPrefix("⌘⇧"))
        XCTAssertFalse(configuration.displayString.dropFirst(2).isEmpty)
        XCTAssertTrue(configuration.spokenDescription.contains("Command"))

        XCTAssertNotNil(ShortcutConfiguration(keyCode: UInt16(kVK_ANSI_A), modifiers: 0).validationError)
        XCTAssertNotNil(ShortcutConfiguration(keyCode: UInt16(kVK_Command), modifiers: UInt32(cmdKey)).validationError)
        XCTAssertEqual(
            ShortcutConfiguration(keyCode: UInt16(kVK_Escape), modifiers: UInt32(cmdKey)).validationError,
            "Escape cancels shortcut recording. Choose another key."
        )
        XCTAssertNotNil(ShortcutConfiguration(keyCode: UInt16(kVK_ANSI_Q), modifiers: UInt32(cmdKey)).validationError)
        XCTAssertNil(ShortcutConfiguration(
            keyCode: UInt16(kVK_ANSI_K),
            modifiers: UInt32(cmdKey | controlKey | optionKey | shiftKey)
        ).validationError)
    }

    func testSettingsLoadDefaultRoundTripAndRecoverCorruptShortcut() throws {
        let suiteName = "ClipboardShortcutSettings-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initial = ClipboardSettings(defaults: defaults)
        XCTAssertEqual(initial.shortcutConfiguration, .default)
        let selected = ShortcutConfiguration(keyCode: UInt16(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey))
        initial.shortcutConfiguration = selected
        XCTAssertEqual(ClipboardSettings(defaults: defaults).shortcutConfiguration, selected)

        defaults.set(Data("not-json".utf8), forKey: "shortcutConfiguration.v1")
        XCTAssertEqual(ClipboardSettings(defaults: defaults).shortcutConfiguration, .default)
        let repairedData = try XCTUnwrap(defaults.data(forKey: "shortcutConfiguration.v1"))
        XCTAssertEqual(try JSONDecoder().decode(ShortcutConfiguration.self, from: repairedData), .default)
    }

    func testRegistrationConflictKeepsPreferenceAndCurrentShortcut() {
        let suiteName = "ClipboardShortcutController-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = ClipboardSettings(defaults: defaults)
        let registrar = FakeShortcutRegistrar()
        let controller = ShortcutConfigurationController(settings: settings, registrar: registrar)
        controller.reconcile()
        XCTAssertEqual(registrar.activeConfiguration, .default)
        XCTAssertNil(controller.save(.default))
        XCTAssertEqual(registrar.registerCount, 1, "Saving the current shortcut must not register it twice.")

        let conflict = ShortcutConfiguration(keyCode: UInt16(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey))
        registrar.conflictingConfigurations = [conflict]
        XCTAssertNotNil(controller.save(conflict))
        XCTAssertEqual(settings.shortcutConfiguration, .default)
        XCTAssertEqual(registrar.activeConfiguration, .default)

        settings.isShortcutEnabled = false
        controller.reconcile()
        XCTAssertNil(registrar.activeConfiguration)
        XCTAssertNil(controller.save(conflict))
        XCTAssertEqual(settings.shortcutConfiguration, conflict)
        settings.isShortcutEnabled = true
        registrar.conflictingConfigurations = []
        controller.reconcile()
        XCTAssertEqual(registrar.activeConfiguration, conflict)
    }
}

private final class FakeShortcutRegistrar: QuickPasteShortcutRegistering {
    var onPressed: (() -> Void)?
    private(set) var activeConfiguration: ShortcutConfiguration?
    private(set) var registerCount = 0
    var conflictingConfigurations: Set<ShortcutConfiguration> = []

    func register(_ configuration: ShortcutConfiguration) throws {
        registerCount += 1
        if conflictingConfigurations.contains(configuration) {
            throw GlobalHotKeyError(status: OSStatus(eventHotKeyExistsErr), configuration: configuration)
        }
        activeConfiguration = configuration
    }

    func unregister() {
        activeConfiguration = nil
    }
}
