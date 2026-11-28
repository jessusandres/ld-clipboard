import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ShortcutRecorderSheet: View {
    let model: ClipboardAppModel
    let onSave: (ShortcutConfiguration) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var proposedConfiguration: ShortcutConfiguration?
    @State private var errorMessage: String?
    @State private var modifierHint = "Press the shortcut you want to use."

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Change Global Shortcut")
                .font(.headline)
            Text("Choose a key with Command or Control. Option and Shift are optional.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            ShortcutCaptureView(
                onCapture: { configuration in
                    if let validationError = configuration.validationError {
                        proposedConfiguration = nil
                        errorMessage = validationError
                    } else {
                        proposedConfiguration = configuration
                        errorMessage = nil
                    }
                },
                onModifierChange: { modifierHint = $0 },
                onCancel: { dismiss() }
            )
            .frame(height: 38)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

            if let proposedConfiguration {
                Label(proposedConfiguration.spokenDescription, systemImage: "keyboard")
                    .font(.callout.monospaced())
                    .accessibilityLabel("Shortcut: \(proposedConfiguration.spokenDescription)")
            } else {
                Text(modifierHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Reset to Default") {
                    proposedConfiguration = .default
                    errorMessage = nil
                }
                .accessibilityHint("Proposes Command Shift V. Save to apply it.")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(proposedConfiguration == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onExitCommand { dismiss() }
        .onDisappear { model.endShortcutRecording() }
    }

    private func save() {
        guard let proposedConfiguration else { return }
        if let message = onSave(proposedConfiguration) {
            errorMessage = message
        } else {
            dismiss()
        }
    }
}

private struct ShortcutCaptureView: NSViewRepresentable {
    let onCapture: (ShortcutConfiguration) -> Void
    let onModifierChange: (String) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> ShortcutCaptureNSView {
        let view = ShortcutCaptureNSView()
        view.onCapture = onCapture
        view.onModifierChange = onModifierChange
        view.onCancel = onCancel
        return view
    }

    func updateNSView(_ view: ShortcutCaptureNSView, context: Context) {
        view.onCapture = onCapture
        view.onModifierChange = onModifierChange
        view.onCancel = onCancel
    }
}

private final class ShortcutCaptureNSView: NSView {
    var onCapture: ((ShortcutConfiguration) -> Void)?
    var onModifierChange: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private var resignKeyObserver: NSObjectProtocol?

    override var acceptsFirstResponder: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
            self.resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.onCancel?() }
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            onCancel?()
        } else {
            onCapture?(ShortcutConfiguration(event: event))
        }
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        var symbols = ""
        if flags.contains(.command) { symbols += "⌘" }
        if flags.contains(.control) { symbols += "⌃" }
        if flags.contains(.option) { symbols += "⌥" }
        if flags.contains(.shift) { symbols += "⇧" }
        onModifierChange?(symbols.isEmpty ? "Press the shortcut you want to use." : "\(symbols) …")
    }
}
