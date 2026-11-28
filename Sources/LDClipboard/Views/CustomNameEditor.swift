import SwiftUI

struct CustomNameEditor: View {
    let entry: ClipboardEntry
    let onSave: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool
    @State private var isSaving = false
    @State private var name: String
    @State private var errorMessage: String?

    init(entry: ClipboardEntry, onSave: @escaping (String) async -> String?) {
        self.entry = entry
        self.onSave = onSave
        _name = State(initialValue: entry.customName ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(entry.customName == nil ? "Name Pinned Item" : "Rename Item")
                .font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .accessibilityLabel("Custom item name")
                .onSubmit { save() }
                .onChange(of: name) { updatedName in
                    if updatedName.count > 80 {
                        name = String(updatedName.prefix(80))
                        errorMessage = "Names can contain up to 80 characters."
                    } else {
                        errorMessage = nil
                    }
                }
            HStack {
                Text("\(name.count)/80")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(name.count) of 80 characters")
                Spacer()
                if entry.customName != nil {
                    Button("Remove Name") { save("") }
                }
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.count > 80 || isSaving)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { isFocused = true }
        .onExitCommand { dismiss() }
    }

    private func save(_ value: String? = nil) {
        guard !isSaving else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            guard let message = await onSave(value ?? name) else {
                dismiss()
                return
            }
            errorMessage = message
        }
    }
}
