import AppKit
import XCTest
@testable import LDClipboard

@MainActor
final class ApplicationIdentityServiceTests: XCTestCase {
    func testResolvesApplicationBundleIdentifierNameAndIcon() throws {
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        let service = ApplicationIdentityService(
            bundleIdentifierAtURL: { _ in "com.example.editor" },
            applicationURLForIdentifier: { _ in nil },
            displayNameAtURL: { _ in nil },
            iconAtURL: { _ in icon }
        )

        let resolved = try service.resolve(applicationURL: URL(fileURLWithPath: "/Applications/Editor.app"))

        XCTAssertEqual(resolved.bundleIdentifier, "com.example.editor")
        XCTAssertEqual(resolved.displayName, "Editor")
        XCTAssertEqual(resolved.icon, icon)
    }

    func testRejectsNonApplicationAndApplicationWithoutBundleIdentifier() {
        let service = ApplicationIdentityService(
            bundleIdentifierAtURL: { _ in nil },
            applicationURLForIdentifier: { _ in nil },
            displayNameAtURL: { _ in nil },
            iconAtURL: { _ in nil }
        )

        XCTAssertThrowsError(try service.resolve(applicationURL: URL(fileURLWithPath: "/Applications/Editor.app/Contents/Info.plist")))
        XCTAssertThrowsError(try service.resolve(applicationURL: URL(fileURLWithPath: "/Applications/Unknown.app")))
    }

    func testMissingInstalledApplicationRetainsBundleIdentifierFallback() {
        let service = ApplicationIdentityService(
            bundleIdentifierAtURL: { _ in nil },
            applicationURLForIdentifier: { _ in nil },
            displayNameAtURL: { _ in nil },
            iconAtURL: { _ in nil }
        )

        let resolved = service.resolve(bundleIdentifier: "com.example.uninstalled")

        XCTAssertEqual(resolved.bundleIdentifier, "com.example.uninstalled")
        XCTAssertEqual(resolved.displayName, "com.example.uninstalled")
    }

    func testExcludedApplicationPreferencesKeepLegacyIdentifiersAndAvoidDuplicates() {
        let suiteName = "ApplicationIdentitySettings-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["com.legacy.password-manager"], forKey: "ignoredBundleIdentifiers")

        let settings = ClipboardSettings(defaults: defaults)
        settings.addIgnoredApplication(bundleIdentifier: " com.example.editor \n")
        settings.addIgnoredApplication(bundleIdentifier: "com.example.editor")

        XCTAssertEqual(settings.ignoredBundleIdentifiers, ["com.example.editor", "com.legacy.password-manager"])
        XCTAssertFalse(settings.shouldCapture(from: .init(bundleIdentifier: "com.example.editor", name: "Editor")))
        XCTAssertTrue(settings.shouldCapture(from: .init(bundleIdentifier: "com.example.other", name: "Other")))

        let reloaded = ClipboardSettings(defaults: defaults)
        XCTAssertEqual(reloaded.ignoredBundleIdentifiers, settings.ignoredBundleIdentifiers)
        reloaded.removeIgnoredApplication(bundleIdentifier: "com.legacy.password-manager")
        XCTAssertEqual(reloaded.ignoredBundleIdentifiers, ["com.example.editor"])
    }
}
