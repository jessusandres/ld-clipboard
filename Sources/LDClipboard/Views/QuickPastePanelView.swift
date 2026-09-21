import AppKit
import SwiftUI

struct QuickPastePanelView: View {
    @ObservedObject var history: HistoryStore
    @ObservedObject var settings: ClipboardSettings
    let destinationName: String?
    let onUse: (ClipboardEntry) -> QuickPasteFeedback
    let onOpenURL: (ClipboardEntry) -> Void
    let onRevealFile: (ClipboardEntry) -> Void
    let onRequestPermission: () -> Void
    let onDismiss: () -> Void
    let onQuit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool
    @State private var query = ""
    @State private var typeFilter: ClipboardHistoryTypeFilter = .all
    @State private var selectedEntryID: ClipboardEntry.ID?
    @State private var feedback: QuickPasteFeedback?
    @State private var isConfirmingClear = false
    @State private var keyboardMonitor: Any?

    private var filteredEntries: [ClipboardEntry] {
        ClipboardHistoryFilter.entries(history.entries, matching: query, kind: typeFilter.kind)
    }

    private var selectedEntry: ClipboardEntry? {
        filteredEntries.first { $0.id == selectedEntryID } ?? filteredEntries.first
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                toolbar
                HStack(spacing: 0) {
                    entryList
                    Divider()
                    detail
                }
                Divider()
                footer
            }

            if isConfirmingClear {
                clearConfirmation
            }
        }
        .frame(width: 760, height: 480)
        .background(ClipboardTheme.historyCanvas(for: colorScheme))
        .onAppear {
            try? history.refreshFileAvailability()
            selectedEntryID = filteredEntries.first?.id
            DispatchQueue.main.async { isSearchFocused = true }
            installKeyboardMonitor()
        }
        .onDisappear(perform: removeKeyboardMonitor)
        .onChange(of: query) { _ in
            selectedEntryID = filteredEntries.first?.id
            feedback = nil
        }
        .onChange(of: typeFilter) { _ in
            selectedEntryID = filteredEntries.first?.id
            feedback = nil
        }
        .onMoveCommand(perform: moveSelection)
        .onExitCommand(perform: onDismiss)
    }

    private var clearConfirmation: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.48 : 0.2)
                .ignoresSafeArea()
                .onTapGesture { isConfirmingClear = false }

            VStack(spacing: 14) {
                Image(systemName: "clipboard")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 31, height: 31)
                    .background(ClipboardTheme.accent(for: settings.colorTheme, colorScheme: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text("Clear all history?")
                    .font(.headline.weight(.semibold))

                Text("This will remove every item, including pinned ones.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 9) {
                    Button("Cancel") {
                        isConfirmingClear = false
                    }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)

                    Button("Clear All", role: .destructive) {
                        isConfirmingClear = false
                        deleteAllEntries()
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(ClipboardTheme.accent(for: settings.colorTheme, colorScheme: colorScheme))
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(22)
            .frame(width: 340)
            .background(ClipboardTheme.historySurface(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(ClipboardTheme.historyControl(for: colorScheme), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 26, y: 12)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
        .zIndex(10)
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            Button(action: onDismiss) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 25, height: 25)
            }
            .buttonStyle(.plain)
            .background(ClipboardTheme.historyControl(for: colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityLabel("Close Quick Paste")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Type to filter items…", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)
                    .onSubmit(useSelectedEntry)
                    .accessibilityLabel("Filter items")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            Picker("Type", selection: $typeFilter) {
                ForEach(ClipboardHistoryTypeFilter.allCases) { filter in
                    Text(filter.label).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 150)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(ClipboardTheme.historyControl(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("Filter by type")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(ClipboardTheme.historySurface(for: colorScheme))
    }

    private var entryList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Today")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 7)

        if filteredEntries.isEmpty {
            EmptyHistoryView(compact: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { scrollView in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredEntries) { entry in
                            ClipboardHistoryRow(
                                entry: entry,
                                thumbnailURL: history.thumbnailURL(for: entry),
                                isSelected: entry.id == selectedEntryID,
                                onSelect: {
                                    selectedEntryID = entry.id
                                    feedback = nil
                                },
                                onUse: { use(entry) },
                                onCopy: { copy(entry) },
                                onOpenURL: { onOpenURL(entry) },
                                onRevealFile: { onRevealFile(entry) },
                                onTogglePin: { togglePin(entry) },
                                onDelete: { delete(entry) },
                                colorTheme: settings.colorTheme
                            )
                            .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .onChange(of: selectedEntryID) { entryID in
                    guard let entryID else { return }
                    withAnimation(.easeInOut(duration: 0.16)) {
                        scrollView.scrollTo(entryID, anchor: .center)
                    }
                }
            }
        }
        }
        .frame(width: 286)
        .background(ClipboardTheme.historySurface(for: colorScheme))
    }

    @ViewBuilder
    private var detail: some View {
        if let selectedEntry {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 13) {
                        ClipboardEntryArtwork(
                            entry: selectedEntry,
                            thumbnailURL: history.thumbnailURL(for: selectedEntry),
                            size: 54,
                            colorTheme: settings.colorTheme
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selectedEntry.preview.title)
                                .font(.headline)
                                .lineLimit(2)
                            Text(destinationName.map { "Destination: \($0)" } ?? "Ready to paste")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(selectedEntry.kind.localizedName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    Divider()

                    if let excerpt = selectedEntry.preview.textExcerpt {
                        Text(excerpt)
                            .font(.body)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .lineLimit(8)
                    }

                    detailMetadata(for: selectedEntry)

                    HStack(spacing: 8) {
                        Button("Paste") { use(selectedEntry) }
                            .keyboardShortcut(.return, modifiers: [])
                            .buttonStyle(.borderedProminent)
                            .tint(ClipboardTheme.accent(for: settings.colorTheme, colorScheme: colorScheme))
                        if selectedEntry.kind == .url {
                            Button("Open Link") { onOpenURL(selectedEntry) }
                                .buttonStyle(.bordered)
                        } else if let file = selectedEntry.files.first {
                            Button(file.isAvailable ? "Show in Finder" : "File Unavailable") {
                                onRevealFile(selectedEntry)
                            }
                            .buttonStyle(.bordered)
                            .disabled(!file.isAvailable)
                        }
                    }

                    if let feedback {
                        Text(feedback.message)
                            .font(.caption)
                            .foregroundStyle(isErrorFeedback(feedback) ? .red : .secondary)
                    }

                    if feedback == .copiedNeedsPermission {
                        HStack {
                            Text("Enable Accessibility to paste automatically.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Grant Access") { onRequestPermission() }
                                .font(.caption)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(ClipboardTheme.historyCanvas(for: colorScheme))
        } else {
            EmptyHistoryView(compact: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ClipboardTheme.historyCanvas(for: colorScheme))
        }
    }

    private func detailMetadata(for entry: ClipboardEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            detailRow("Source", value: entry.source?.name ?? "Unknown")
            detailRow("Type", value: entry.kind.localizedName)
            if let excerpt = entry.preview.textExcerpt {
                detailRow("Characters", value: "\(excerpt.count)")
            }
            detailRow("Copied", value: entry.capturedAt.formatted(date: .abbreviated, time: .shortened))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func detailRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Label("Clipboard History", systemImage: "clipboard")
            Spacer()
            if let destinationName {
                Text("Paste into \(destinationName)")
                    .foregroundStyle(.secondary)
            }
            Button("Clear All") {
                isConfirmingClear = true
            }
            .buttonStyle(.plain)
            .foregroundStyle(ClipboardTheme.accent(for: settings.colorTheme, colorScheme: colorScheme))
            .disabled(history.entries.isEmpty)
            Divider().frame(height: 14)
            Text("↑↓ navigate  ·  ↵ paste  ·  ⌃⇧X clear all")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(ClipboardTheme.historySurface(for: colorScheme))
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        guard !filteredEntries.isEmpty else { return }
        let currentIndex = filteredEntries.firstIndex { $0.id == selectedEntryID } ?? 0
        let nextIndex: Int
        switch direction {
        case .up, .left:
            nextIndex = max(0, currentIndex - 1)
        case .down, .right:
            nextIndex = min(filteredEntries.count - 1, currentIndex + 1)
        @unknown default:
            return
        }
        selectedEntryID = filteredEntries[nextIndex].id
        feedback = nil
    }

    private func useSelectedEntry() {
        guard let selectedEntry else { return }
        use(selectedEntry)
    }

    private func use(_ entry: ClipboardEntry) {
        let result = onUse(entry)
        feedback = result
    }

    private func copy(_ entry: ClipboardEntry) {
        do {
            try ClipboardPasteboardService.write(entry, from: history)
            try history.recordPaste(for: entry.id)
            feedback = .copied
        } catch {
            feedback = .failed(error.localizedDescription)
        }
    }

    private func togglePin(_ entry: ClipboardEntry) {
        do {
            try history.setPinned(!entry.isPinned, for: entry.id)
        } catch {
            feedback = .failed(error.localizedDescription)
        }
    }

    private func delete(_ entry: ClipboardEntry) {
        let deletedIndex = filteredEntries.firstIndex { $0.id == entry.id }
        do {
            try history.delete(entry.id)
            guard !filteredEntries.isEmpty else {
                selectedEntryID = nil
                feedback = .deleted
                return
            }
            if selectedEntryID == entry.id {
                selectedEntryID = filteredEntries[min(deletedIndex ?? 0, filteredEntries.count - 1)].id
            }
            feedback = .deleted
        } catch {
            feedback = .failed(error.localizedDescription)
        }
    }

    private func deleteSelectedEntry() {
        guard let selectedEntry else { return }
        delete(selectedEntry)
    }

    private func deleteAllEntries() {
        do {
            try history.clearHistory(keepingPinned: false)
            selectedEntryID = nil
            feedback = .cleared
        } catch {
            feedback = .failed(error.localizedDescription)
        }
    }

    private func installKeyboardMonitor() {
        guard keyboardMonitor == nil else { return }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if isConfirmingClear {
                return event
            }

            if event.window?.identifier?.rawValue == "quickPastePanel",
               event.keyCode == 7,
               modifiers == [.control, .shift],
               !history.entries.isEmpty {
                isConfirmingClear = true
                return nil
            }

            if event.window?.identifier?.rawValue == "quickPastePanel",
               event.keyCode == 7,
               modifiers == .control {
                deleteSelectedEntry()
                return nil
            }

            guard event.window?.identifier?.rawValue == "quickPastePanel",
                  !event.modifierFlags.contains(.command),
                  !event.modifierFlags.contains(.option),
                  !event.modifierFlags.contains(.control),
                  !event.modifierFlags.contains(.shift) else {
                return event
            }

            switch event.keyCode {
            case 126: // Flecha arriba
                moveSelection(.up)
                return nil
            case 125: // Flecha abajo
                moveSelection(.down)
                return nil
            case 53: // Escape
                onDismiss()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyboardMonitor() {
        guard let keyboardMonitor else { return }
        NSEvent.removeMonitor(keyboardMonitor)
        self.keyboardMonitor = nil
    }

    private func isErrorFeedback(_ feedback: QuickPasteFeedback) -> Bool {
        if case .failed = feedback { return true }
        return false
    }
}

private struct QuickPasteRow: View {
    let entry: ClipboardEntry
    let thumbnailURL: URL?
    let isSelected: Bool
    let onSelect: () -> Void
    let onUse: () -> Void
    let onOpenURL: () -> Void
    let onRevealFile: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    let colorTheme: ClipboardColorTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 13) {
            ClipboardEntryArtwork(entry: entry, thumbnailURL: thumbnailURL, size: 48, colorTheme: colorTheme)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.preview.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(entry.preview.subtitle ?? entry.source?.name ?? entry.kind.localizedName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Paste", action: onUse)
                .buttonStyle(.borderless)
                .foregroundStyle(ClipboardTheme.accent(for: colorTheme, colorScheme: colorScheme))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Paste", action: onUse)
            if entry.kind == .url {
                Button("Open Link", action: onOpenURL)
            }
            if let file = entry.files.first {
                Button("Show in Finder", action: onRevealFile)
                    .disabled(!file.isAvailable)
            }
            Button(entry.isPinned ? "Unpin" : "Pin", action: onTogglePin)
            Divider()
            Button("Remove from History", role: .destructive, action: onDelete)
        }
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? ClipboardTheme.rowSelection(for: colorScheme, theme: colorTheme) : .clear)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isSelected ? ClipboardTheme.accentBorder(for: colorTheme, colorScheme: colorScheme) : .clear, lineWidth: 1)
        }
    }
}
