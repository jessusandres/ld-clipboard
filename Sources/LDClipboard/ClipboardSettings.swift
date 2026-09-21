import SwiftUI

enum ClipboardAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: Self { self }

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum ClipboardColorTheme: String, CaseIterable, Identifiable, Sendable {
    case defaultTheme
    case gray
    case burgundy

    var id: Self { self }

    var label: String {
        switch self {
        case .defaultTheme: "Default"
        case .gray: "Gray"
        case .burgundy: "Burgundy"
        }
    }
}

@MainActor
final class ClipboardSettings: ObservableObject {
    private enum Key {
        static let captureEnabled = "captureEnabled"
        static let autoPasteEnabled = "autoPasteEnabled"
        static let shortcutEnabled = "shortcutEnabled"
        static let appearance = "appearance"
        static let colorTheme = "colorTheme"
        static let maximumEntryCount = "maximumEntryCount"
        static let maximumStorageMegabytes = "maximumStorageMegabytes"
        static let ignoredBundleIdentifiers = "ignoredBundleIdentifiers"
    }

    private let defaults: UserDefaults

    @Published var isCaptureEnabled: Bool { didSet { defaults.set(isCaptureEnabled, forKey: Key.captureEnabled) } }
    @Published var isAutoPasteEnabled: Bool { didSet { defaults.set(isAutoPasteEnabled, forKey: Key.autoPasteEnabled) } }
    @Published var isShortcutEnabled: Bool { didSet { defaults.set(isShortcutEnabled, forKey: Key.shortcutEnabled) } }
    @Published var appearance: ClipboardAppearance { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
    @Published var colorTheme: ClipboardColorTheme { didSet { defaults.set(colorTheme.rawValue, forKey: Key.colorTheme) } }
    @Published var maximumEntryCount: Int { didSet { defaults.set(maximumEntryCount, forKey: Key.maximumEntryCount) } }
    @Published var maximumStorageMegabytes: Int { didSet { defaults.set(maximumStorageMegabytes, forKey: Key.maximumStorageMegabytes) } }
    @Published private(set) var ignoredBundleIdentifiers: [String] { didSet { defaults.set(ignoredBundleIdentifiers, forKey: Key.ignoredBundleIdentifiers) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isCaptureEnabled = defaults.object(forKey: Key.captureEnabled) as? Bool ?? true
        isAutoPasteEnabled = defaults.object(forKey: Key.autoPasteEnabled) as? Bool ?? true
        isShortcutEnabled = defaults.object(forKey: Key.shortcutEnabled) as? Bool ?? true
        appearance = ClipboardAppearance(rawValue: defaults.string(forKey: Key.appearance) ?? "system") ?? .system
        colorTheme = ClipboardColorTheme(rawValue: defaults.string(forKey: Key.colorTheme) ?? "defaultTheme") ?? .defaultTheme
        maximumEntryCount = defaults.object(forKey: Key.maximumEntryCount) as? Int ?? 200
        maximumStorageMegabytes = defaults.object(forKey: Key.maximumStorageMegabytes) as? Int ?? 250
        ignoredBundleIdentifiers = defaults.stringArray(forKey: Key.ignoredBundleIdentifiers) ?? []
    }

    func shouldCapture(from source: ClipboardSource?) -> Bool {
        isCaptureEnabled && !ignoredBundleIdentifiers.contains(source?.bundleIdentifier ?? "")
    }

    func addIgnoredApplication(bundleIdentifier: String) {
        let normalized = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !ignoredBundleIdentifiers.contains(normalized) else { return }
        ignoredBundleIdentifiers.append(normalized)
        ignoredBundleIdentifiers.sort()
    }

    func removeIgnoredApplication(bundleIdentifier: String) {
        ignoredBundleIdentifiers.removeAll { $0 == bundleIdentifier }
    }
}
