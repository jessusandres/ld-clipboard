import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: ClipboardAppModel
    @ObservedObject private var settings: ClipboardSettings
    @State private var ignoredApplicationID = ""
    @State private var isLoginItemEnabled = false
    @State private var loginItemError: String?
    @State private var canPasteAutomatically = ClipboardPasteboardService.canPostEvents()
    @State private var isRecordingShortcut = false
    @State private var isAddingBundleIdentifier = false
    @State private var resolvedExcludedApplications: [ResolvedApplicationIdentity] = []
    @State private var applicationSelectionError: String?
    @State private var historyActionError: String?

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
            refreshExcludedApplications()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccessibilityPermission()
        }
        .sheet(isPresented: $isRecordingShortcut) {
            ShortcutRecorderSheet(model: model, onSave: model.saveShortcutConfiguration)
        }
        .onChange(of: settings.ignoredBundleIdentifiers) { _ in refreshExcludedApplications() }
    }

    private var general: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Shortcuts & Pasting") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Enable global shortcut", isOn: $settings.isShortcutEnabled)
                            .onChange(of: settings.isShortcutEnabled) { _ in model.updateShortcutState() }
                        HStack {
                            Text("Open Quick Paste")
                            Spacer()
                            Text(settings.shortcutConfiguration.displayString)
                                .font(.callout.monospaced())
                                .accessibilityLabel(settings.shortcutConfiguration.spokenDescription)
                            Button("Change…") {
                                model.beginShortcutRecording()
                                isRecordingShortcut = true
                            }
                        }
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
                        if settings.isCaptureEnabled,
                           let pauseEnd = settings.capturePausedUntil,
                           pauseEnd > .now {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Paused until \(pauseEnd.formatted(date: .omitted, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Resume Now") { model.resumeCaptureNow() }
                                    .font(.caption)
                            }
                        }
                        Text("When capture is paused, Clipboard does not read or save new items.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                GroupBox("Don't capture from these apps") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button("Add Application…", systemImage: "plus") { chooseApplications() }
                            Spacer()
                            Button("Add by Bundle ID…") { isAddingBundleIdentifier.toggle() }
                        }

                        if isAddingBundleIdentifier {
                            HStack {
                                TextField("Bundle ID, e.g. com.1password.1password", text: $ignoredApplicationID)
                                    .textFieldStyle(.roundedBorder)
                                Button("Add") { addBundleIdentifier() }
                                    .disabled(ignoredApplicationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }

                        if resolvedExcludedApplications.isEmpty {
                            Text("Add password managers or other sensitive apps. Exclusions use the detected source app and may not identify browser extensions or background changes.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(resolvedExcludedApplications) { application in
                                HStack {
                                    Image(nsImage: application.icon)
                                        .resizable()
                                        .frame(width: 24, height: 24)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(application.displayName)
                                            .font(.callout)
                                        Text(application.bundleIdentifier)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(role: .destructive) {
                                        settings.removeIgnoredApplication(bundleIdentifier: application.bundleIdentifier)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Remove \(application.displayName) exclusion")
                                }
                            }
                        }
                        if let applicationSelectionError {
                            Text(applicationSelectionError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        Text("Existing exclusions remain active if an app is moved or uninstalled. They are not applied retroactively to saved items.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                        Text("When a limit is reached, the oldest unpinned items are removed first. Pinned items can exceed these limits. The size limit covers saved clipboard data; thumbnails and app files use additional disk space.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                GroupBox("Clear") {
                    VStack(alignment: .leading, spacing: 10) {
                        Button("Clear Unpinned History", role: .destructive) {
                            clearHistory(keepingPinned: true)
                        }
                        Button("Clear All History", role: .destructive) {
                            clearHistory(keepingPinned: false)
                        }
                        if let historyActionError {
                            Text(historyActionError)
                                .font(.caption)
                                .foregroundStyle(.red)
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

    private func chooseApplications() {
        let panel = NSOpenPanel()
        panel.title = "Choose Applications to Exclude"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsOtherFileTypes = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.begin { response in
            let selectedURLs = response == .OK ? panel.urls : []
            Task { @MainActor in
                guard response == .OK else { return }
                var invalidNames: [String] = []
                for url in selectedURLs {
                    do {
                        let identity = try model.applicationIdentityService.resolve(applicationURL: url)
                        settings.addIgnoredApplication(bundleIdentifier: identity.bundleIdentifier)
                    } catch {
                        invalidNames.append(url.lastPathComponent)
                    }
                }
                applicationSelectionError = invalidNames.isEmpty
                    ? nil
                    : "Skipped applications without a valid identifier: \(invalidNames.joined(separator: ", "))."
                refreshExcludedApplications()
            }
        }
    }

    private func addBundleIdentifier() {
        let identifier = ignoredApplicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty else { return }
        settings.addIgnoredApplication(bundleIdentifier: identifier)
        ignoredApplicationID = ""
        isAddingBundleIdentifier = false
        applicationSelectionError = nil
    }

    private func refreshExcludedApplications() {
        resolvedExcludedApplications = model.applicationIdentityService.refresh(
            bundleIdentifiers: settings.ignoredBundleIdentifiers
        )
    }

    private func clearHistory(keepingPinned: Bool) {
        Task { @MainActor in
            do {
                try await model.history?.clearHistory(keepingPinned: keepingPinned)
                historyActionError = nil
            } catch {
                historyActionError = error.localizedDescription
            }
        }
    }
}
