import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: ClipboardAppModel
    @ObservedObject private var settings: ClipboardSettings
    @State private var ignoredApplicationID = ""
    @State private var isLoginItemEnabled = false
    @State private var loginItemError: String?
    @State private var canPasteAutomatically = ClipboardPasteboardService.canPostEvents()

    init(model: ClipboardAppModel) {
        self.model = model
        _settings = ObservedObject(wrappedValue: model.settings)
    }

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gear") }
            privacy
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
            storage
                .tabItem { Label("History", systemImage: "internaldrive") }
        }
        .frame(width: 520, height: 400)
        .padding(20)
        .onAppear {
            isLoginItemEnabled = LoginItemService.isEnabled
            refreshAccessibilityPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccessibilityPermission()
        }
    }

    private var general: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Shortcuts & Pasting") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Use ⌘⇧V to open history", isOn: $settings.isShortcutEnabled)
                            .onChange(of: settings.isShortcutEnabled) { _ in model.updateShortcutState() }
                        Toggle("Paste automatically when selected", isOn: $settings.isAutoPasteEnabled)
                        HStack {
                            Text("Paste permission")
                            Spacer()
                            if canPasteAutomatically {
                                Label("Granted", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else {
                                Button("Grant Access") {
                                    model.requestAutomaticPastePermission()
                                }
                            }
                        }
                        if let shortcutError = model.shortcutError {
                            Text(shortcutError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                GroupBox("Appearance") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Mode", selection: $settings.appearance) {
                            ForEach(ClipboardAppearance.allCases) { appearance in
                                Text(appearance.label).tag(appearance)
                            }
                        }
                        .pickerStyle(.segmented)

                        Picker("Color", selection: $settings.colorTheme) {
                            ForEach(ClipboardColorTheme.allCases) { theme in
                                Text(theme.label).tag(theme)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                GroupBox("Launch") {
                    VStack(alignment: .leading, spacing: 8) {
                        Button(isLoginItemEnabled ? "Don't open at login" : "Open Clipboard at login") {
                            setLoginItem(!isLoginItemEnabled)
                        }
                        if let loginItemError {
                            Text(loginItemError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .padding(4)
        }
    }

    private var privacy: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Capture") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Save copied content", isOn: $settings.isCaptureEnabled)
                            .onChange(of: settings.isCaptureEnabled) { _ in model.updateCaptureState() }
                        Text("When capture is paused, Clipboard does not read or save new items.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                GroupBox("Don't capture from these apps") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            TextField("Bundle ID, e.g. com.1password.1password", text: $ignoredApplicationID)
                            Button("Add") {
                                settings.addIgnoredApplication(bundleIdentifier: ignoredApplicationID)
                                ignoredApplicationID = ""
                            }
                            .disabled(ignoredApplicationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if settings.ignoredBundleIdentifiers.isEmpty {
                            Text("Add password managers or other sensitive apps.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(settings.ignoredBundleIdentifiers, id: \.self) { identifier in
                                HStack {
                                    Text(identifier)
                                        .font(.callout.monospaced())
                                    Spacer()
                                    Button(role: .destructive) {
                                        settings.removeIgnoredApplication(bundleIdentifier: identifier)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
            .padding(4)
        }
    }

    private var storage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Retention") {
                    VStack(alignment: .leading, spacing: 10) {
                        Stepper("Maximum items: \(settings.maximumEntryCount)", value: $settings.maximumEntryCount, in: 10...2_000, step: 10)
                            .onChange(of: settings.maximumEntryCount) { _ in model.updateHistoryLimits() }
                        Stepper("Maximum storage: \(settings.maximumStorageMegabytes) MB", value: $settings.maximumStorageMegabytes, in: 10...2_048, step: 10)
                            .onChange(of: settings.maximumStorageMegabytes) { _ in model.updateHistoryLimits() }
                        Text("When a limit is reached, the oldest unpinned items are removed first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                GroupBox("Clear") {
                    VStack(alignment: .leading, spacing: 10) {
                        Button("Clear Unpinned History", role: .destructive) {
                            try? model.history?.clearHistory(keepingPinned: true)
                        }
                        Button("Clear All History", role: .destructive) {
                            try? model.history?.clearHistory(keepingPinned: false)
                        }
                        Text("These actions never clear the current clipboard.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(4)
        }
    }

    private func setLoginItem(_ enabled: Bool) {
        do {
            try LoginItemService.setEnabled(enabled)
            isLoginItemEnabled = enabled
            loginItemError = nil
        } catch {
            loginItemError = error.localizedDescription
        }
    }

    private func refreshAccessibilityPermission() {
        canPasteAutomatically = ClipboardPasteboardService.canPostEvents()
    }
}
