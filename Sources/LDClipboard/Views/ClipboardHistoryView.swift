import AppKit
import SwiftUI

struct ClipboardHistoryView: View {
    @ObservedObject var history: HistoryStore
    @ObservedObject var settings: ClipboardSettings
    let onUse: (ClipboardEntry, PasteMode) async -> QuickPasteFeedback
    let onOwnClipboardWrite: (Int) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var presentation: PresentationActivity
    @StateObject private var searchController = ClipboardSearchController()
    @State private var query = ""
    @State private var typeFilter: ClipboardHistoryTypeFilter = .all
    @State private var pinnedOnly = false
    @State private var selectedEntryID: ClipboardEntry.ID?
    @State private var selectionFallbackIndex = 0
    @State private var shouldScrollToSelection = true
    @State private var isPreparingPaste = false
    @State private var isConfirmingClear = false
    @State private var nameEditingEntry: ClipboardEntry?
    @State private var feedback: String?
    @State private var keyboardMonitor: Any?

    init(history: HistoryStore, settings: ClipboardSettings,
         onUse: @escaping (ClipboardEntry, PasteMode) async -> QuickPasteFeedback,
         onOwnClipboardWrite: @escaping (Int) -> Void,
         searchController: ClipboardSearchController = ClipboardSearchController()) {
        self.history = history
        self.settings = settings
        self.onUse = onUse
        self.onOwnClipboardWrite = onOwnClipboardWrite
        _searchController = StateObject(wrappedValue: searchController)
    }

    private var filteredEntries: [ClipboardEntry] {
        searchController.filteredEntries
    }

    private var selectedEntry: ClipboardEntry? {
        filteredEntries.first { $0.id == selectedEntryID }
    }

    private var selectedIndex: Int? {
        filteredEntries.firstIndex { $0.id == selectedEntryID }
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
        .frame(minWidth: 720, minHeight: 480)
        .background(ClipboardTheme.historyCanvas(for: colorScheme))
        .onAppear {
            Task { try? await history.refreshFileAvailability() }
            refreshSearch()
            installKeyboardMonitor()
        }
        .onDisappear {
            removeKeyboardMonitor()
            searchController.cancel()
        }
        .onReceive(presentation.$isActive) { active in
            if active {
                refreshSearch()
                installKeyboardMonitor()
            } else {
                removeKeyboardMonitor()
                searchController.cancel()
            }
        }
        .onReceive(history.$entries) { entries in
            guard presentation.isActive else { return }
            refreshSearch(entries: entries)
        }
        .onChange(of: query) { _ in
            shouldScrollToSelection = true
            selectionFallbackIndex = 0
            refreshSearch()
            feedback = nil
        }
        .onChange(of: typeFilter) { _ in
            shouldScrollToSelection = true
            selectionFallbackIndex = 0
            refreshSearch()
            feedback = nil
        }
        .onChange(of: pinnedOnly) { _ in
            shouldScrollToSelection = true
            selectionFallbackIndex = 0
            refreshSearch()
            feedback = nil
        }
        .onChange(of: searchController.matchingIDs) { ids in
            if searchController.isSearching { return }
            if let selectedEntryID, ids.contains(selectedEntryID) { return }
            selectedEntryID = ids.isEmpty ? nil : ids[min(selectionFallbackIndex, ids.count - 1)]
            shouldScrollToSelection = true
        }
        .sheet(item: $nameEditingEntry) { entry in
            CustomNameEditor(entry: entry) { name in
                do {
                    try await history.setCustomName(name, for: entry.id)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
        }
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

                Text("This will remove every item, including pinned ones. The current clipboard will not change.")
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
            Button {
                NSApplication.shared.keyWindow?.performClose(nil)
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 25, height: 25)
            }
            .buttonStyle(.plain)
            .background(ClipboardTheme.historyControl(for: colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityLabel("Close history")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Type to filter items…", text: $query)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Filter items")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filter")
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

            Button {
                pinnedOnly.toggle()
            } label: {
                Label("Pinned", systemImage: pinnedOnly ? "pin.fill" : "pin")
                    .font(.caption)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(ClipboardTheme.historyControl(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(pinnedOnly ? ClipboardTheme.accent(for: settings.colorTheme, colorScheme: colorScheme) : .secondary)
            .accessibilityLabel("Pinned only")
            .accessibilityValue(pinnedOnly ? "On" : "Off")
            if searchController.isSearching {
                ProgressView().controlSize(.small).accessibilityLabel("Searching")
            } else if searchController.hasIncompleteContent {
                Image(systemName: "exclamationmark.magnifyingglass")
                    .foregroundStyle(.secondary)
                    .help("Some saved content could not be searched.")
            }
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
                emptyListState
            } else {
                ScrollViewReader { scrollView in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(filteredEntries) { entry in
                                ClipboardHistoryRow(
                                    entry: entry,
                                    thumbnailURL: history.thumbnailURL(for: entry),
                                    isSelected: entry.id == selectedEntryID,
                                    isPreparingPaste: isPreparingPaste,
                                    onSelect: {
                                        shouldScrollToSelection = false
                                        selectedEntryID = entry.id
                                    },
                                    onUse: { mode in use(entry, mode: mode) },
                                    onCopy: { copy(entry) },
                                    onOpenURL: { ClipboardEntryActions.openURL(for: entry) },
                                    onRevealFile: { ClipboardEntryActions.revealFile(for: entry) },
                                    onTogglePin: { togglePin(entry) },
                                    onDelete: { delete(entry) },
                                    onEditName: { nameEditingEntry = entry },
                                    onRemoveName: { removeCustomName(entry) },
                                    colorTheme: settings.colorTheme
                                )
                                .id(entry.id)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    }
                    .onChange(of: selectedEntryID) { entryID in
                        guard shouldScrollToSelection, let entryID else { return }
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
    private var emptyListState: some View {
        if searchController.isSearching {
            VStack(spacing: 8) {
                ProgressView()
                Text("Searching saved content…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if pinnedOnly && !history.entries.contains(where: \.isPinned) {
            VStack(spacing: 8) {
                Label("No pinned items yet", systemImage: "pin")
                Text("Use an item’s context menu to pin it.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if pinnedOnly || !query.isEmpty || !history.entries.isEmpty {
            VStack(spacing: 8) {
                Text("No matching items")
                if searchController.hasIncompleteContent {
                    Text("Some saved content could not be searched.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(.secondary)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyHistoryView(compact: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
                            Text(selectedEntry.displayTitle)
                                .font(.headline)
                                .lineLimit(2)
                            Text(selectedEntry.source?.name ?? selectedEntry.kind.localizedName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if selectedEntry.isPinned {
                                Label("Pinned", systemImage: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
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
                        Button("Copy to Clipboard") { copy(selectedEntry) }
                            .buttonStyle(.borderedProminent)
                            .tint(ClipboardTheme.accent(for: settings.colorTheme, colorScheme: colorScheme))
                            .disabled(isPreparingPaste || searchController.isSearching)
                        Button("Paste as Plain Text") { use(selectedEntry, mode: .plainText) }
                            .buttonStyle(.bordered)
                            .disabled(isPreparingPaste || searchController.isSearching || !supportsPlainText(selectedEntry))
                        if selectedEntry.isPinned || selectedEntry.customName != nil {
                            Button(selectedEntry.customName == nil ? "Set Name…" : "Rename…") {
                                nameEditingEntry = selectedEntry
                            }
                            .buttonStyle(.bordered)
                            .disabled(isPreparingPaste || searchController.isSearching)
                        }
                        if selectedEntry.customName != nil {
                            Button("Remove Name") { removeCustomName(selectedEntry) }
                                .buttonStyle(.bordered)
                        }
                        if selectedEntry.kind == .url {
                            Button("Open Link") { ClipboardEntryActions.openURL(for: selectedEntry) }
                                .buttonStyle(.bordered)
                        } else if let file = selectedEntry.files.first {
                            Button(file.isAvailable ? "Show in Finder" : "File Unavailable") {
                                ClipboardEntryActions.revealFile(for: selectedEntry)
                            }
                            .buttonStyle(.bordered)
                            .disabled(!file.isAvailable)
                        }
                    }

                    if let feedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if isPreparingPaste {
                        ProgressView("Preparing paste…")
                            .font(.caption)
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
        VStack(spacing: 0) {
            if let pending = history.pendingDeletion {
                HStack(spacing: 10) {
                    Text("Item removed")
                    Spacer()
                    Button("Undo") { undoDeletion() }
                }
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(ClipboardTheme.historySurface(for: colorScheme))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Item removed: \(pending.entry.displayTitle)")
            }
            if selectedEntry == nil, feedback == "Item restored to history" {
                Label("Item restored to history", systemImage: "arrow.uturn.backward")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(ClipboardTheme.historySurface(for: colorScheme))
            }
            if let maintenanceError = history.maintenanceError {
                Text(maintenanceError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
            }
            HStack(spacing: 12) {
                Label("Clipboard History", systemImage: "clipboard")
                Spacer()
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
    }

    private func undoDeletion() {
        Task { @MainActor in
            do {
                let restored = try await history.undoLastDeletion()
                selectedEntryID = restored.id
                shouldScrollToSelection = true
                feedback = "Item restored to history"
            } catch {
                feedback = error.localizedDescription
            }
        }
    }

    private func copy(_ entry: ClipboardEntry) {
        Task { @MainActor in
            do {
                let changeCount = try await ClipboardPasteboardService.write(entry, from: history)
                onOwnClipboardWrite(changeCount)
                try await history.recordPaste(for: entry.id)
                feedback = "Content copied to the clipboard"
            } catch {
                feedback = error.localizedDescription
            }
        }
    }

    private func use(_ entry: ClipboardEntry, mode: PasteMode = .original) {
        guard !isPreparingPaste, !searchController.isSearching else { return }
        isPreparingPaste = true
        Task { @MainActor in
            let result = await onUse(entry, mode)
            feedback = result.message
            isPreparingPaste = false
        }
    }

    private func togglePin(_ entry: ClipboardEntry) {
        Task { @MainActor in
            selectionFallbackIndex = selectedIndex ?? 0
            do {
                try await history.setPinned(!entry.isPinned, for: entry.id)
            } catch {
                feedback = error.localizedDescription
            }
        }
    }

    private func removeCustomName(_ entry: ClipboardEntry) {
        Task { @MainActor in
            do {
                try await history.setCustomName(nil, for: entry.id)
                feedback = nil
            } catch {
                feedback = error.localizedDescription
            }
        }
    }

    private func delete(_ entry: ClipboardEntry) {
        Task { @MainActor in
            let deletedIndex = filteredEntries.firstIndex { $0.id == entry.id }
            do {
                try await history.deleteWithUndo(entry.id)
                if selectedEntryID == entry.id {
                    guard !filteredEntries.isEmpty else {
                        selectedEntryID = nil
                        return
                    }
                    selectedEntryID = filteredEntries[min(deletedIndex ?? 0, filteredEntries.count - 1)].id
                }
            } catch {
                feedback = error.localizedDescription
            }
        }
    }

    private func deleteSelectedEntry() {
        guard let selectedEntryID,
              let entry = filteredEntries.first(where: { $0.id == selectedEntryID }) else { return }
        delete(entry)
    }

    private func deleteAllEntries() {
        Task { @MainActor in
            do {
                try await history.clearHistory(keepingPinned: false)
                selectedEntryID = nil
                feedback = "History cleared"
            } catch {
                feedback = error.localizedDescription
            }
        }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        guard !filteredEntries.isEmpty else { return }
        shouldScrollToSelection = true
        guard let currentIndex = filteredEntries.firstIndex(where: { $0.id == selectedEntryID }) else {
            selectedEntryID = direction == .up ? filteredEntries.last?.id : filteredEntries.first?.id
            feedback = nil
            return
        }

        switch direction {
        case .up, .left:
            selectedEntryID = filteredEntries[max(0, currentIndex - 1)].id
        case .down, .right:
            selectedEntryID = filteredEntries[min(filteredEntries.count - 1, currentIndex + 1)].id
        @unknown default:
            return
        }
        feedback = nil
    }

    private func useSelectedEntry() {
        guard let selectedEntry else { return }
        use(selectedEntry)
    }

    private func refreshSearch(entries: [ClipboardEntry]? = nil) {
        searchController.update(
            entries: entries ?? history.entries,
            history: history,
            query: query,
            kind: typeFilter.kind,
            pinnedOnly: pinnedOnly
        )
    }

    private func installKeyboardMonitor() {
        guard keyboardMonitor == nil else { return }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard event.window?.identifier?.rawValue == "historyWindow" else {
                return event
            }

            if isConfirmingClear {
                return event
            }
            if nameEditingEntry != nil { return event }

            if event.keyCode == 6, modifiers == .command,
               event.window?.identifier?.rawValue == "historyWindow",
               history.pendingDeletion != nil,
               nameEditingEntry == nil,
               !isTextEditing(event) {
                undoDeletion()
                return nil
            }

            if event.keyCode == 7, modifiers == [.control, .shift], !history.entries.isEmpty {
                isConfirmingClear = true
                return nil
            }

            if event.keyCode == 7, modifiers == .control, selectedEntryID != nil {
                deleteSelectedEntry()
                return nil
            }

            if modifiers == [.shift], [36, 76].contains(event.keyCode) {
                guard !searchController.isSearching,
                      let selectedEntry,
                      supportsPlainText(selectedEntry) else { return nil }
                use(selectedEntry, mode: .plainText)
                return nil
            }

            guard modifiers.isEmpty else { return event }
            switch event.keyCode {
            case 126:
                moveSelection(.up)
                return nil
            case 125:
                moveSelection(.down)
                return nil
            case 36, 76:
                useSelectedEntry()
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

    private func isTextEditing(_ event: NSEvent) -> Bool {
        guard let window = event.window else { return false }
        return window.firstResponder is NSTextView || window.firstResponder is NSTextField
    }
}

struct ClipboardHistoryRow: View {
    let entry: ClipboardEntry
    let thumbnailURL: URL?
    let isSelected: Bool
    let isPreparingPaste: Bool
    let onSelect: () -> Void
    let onUse: (PasteMode) -> Void
    let onCopy: () -> Void
    let onOpenURL: () -> Void
    let onRevealFile: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    let onEditName: () -> Void
    let onRemoveName: () -> Void
    let colorTheme: ClipboardColorTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 9) {
            ClipboardEntryArtwork(entry: entry, thumbnailURL: thumbnailURL, size: 34, colorTheme: colorTheme)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(entry.displayTitle)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    if entry.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(entry.preview.subtitle ?? entry.source?.name ?? entry.kind.localizedName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            ClipboardRowClickHandler(onSelect: onSelect, onUse: { onUse(.original) })
                .accessibilityHidden(true)
        }
        .contextMenu {
            contextActions
        }
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? ClipboardTheme.historySelection(for: colorScheme, theme: colorTheme) : .clear)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? ClipboardTheme.accentBorder(for: colorTheme, colorScheme: colorScheme).opacity(0.7) : .clear, lineWidth: 1)
        }
    }

    @ViewBuilder
    private var contextActions: some View {
        Button("Copy to Clipboard", action: onCopy)
        Button("Paste as Plain Text", action: { onUse(.plainText) })
            .disabled(isPreparingPaste || !supportsPlainText(entry))
        if entry.kind == .url {
            Button("Open Link", action: onOpenURL)
        }
        if let file = entry.files.first {
            Button("Show in Finder", action: onRevealFile)
                .disabled(!file.isAvailable)
        }
        Button(entry.isPinned ? "Unpin" : "Pin", action: onTogglePin)
        if entry.isPinned || entry.customName != nil {
            Button(entry.customName == nil ? "Set Name…" : "Rename…", action: onEditName)
            if entry.customName != nil {
                Button("Remove Name", action: onRemoveName)
            }
        }
        Divider()
        Button("Remove from History", role: .destructive, action: onDelete)
    }

    @ViewBuilder
    private var rowAction: some View {
        if entry.kind == .url {
            Button("Open Link", action: onOpenURL)
                .buttonStyle(.bordered)
        } else if let file = entry.files.first {
            Button(file.isAvailable ? "Show in Finder" : "File Unavailable", action: onRevealFile)
                .buttonStyle(.bordered)
                .disabled(!file.isAvailable)
        } else {
            Button("Copy", action: onCopy)
                .buttonStyle(.borderless)
                .foregroundStyle(ClipboardTheme.accent(for: colorTheme, colorScheme: colorScheme))
        }
    }
}

func supportsPlainText(_ entry: ClipboardEntry) -> Bool {
    entry.kind == .text || entry.kind == .url
}

private struct ClipboardRowClickHandler: NSViewRepresentable {
    let onSelect: () -> Void
    let onUse: () -> Void

    func makeNSView(context: Context) -> ClipboardRowClickView {
        let view = ClipboardRowClickView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ClipboardRowClickView, context: Context) {
        view.onSelect = onSelect
        view.onUse = onUse
    }
}

final class ClipboardRowClickView: NSView {
    var onSelect: () -> Void = {}
    var onUse: () -> Void = {}
    private var isDoubleClick = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        // AppKit counts clicks using the system's double-click settings.
        // Selection happens immediately, without waiting for another click.
        isDoubleClick = event.clickCount == 2
        onSelect()
    }

    override func mouseDragged(with event: NSEvent) {
        isDoubleClick = false
    }

    override func mouseUp(with event: NSEvent) {
        let shouldUse = isDoubleClick && visibleRect.contains(convert(event.locationInWindow, from: nil))
        isDoubleClick = false
        if shouldUse { onUse() }
    }
}

struct ClipboardEntryArtwork: View {
    let entry: ClipboardEntry
    let thumbnailURL: URL?
    let size: CGFloat
    let colorTheme: ClipboardColorTheme
    @Environment(\.colorScheme) private var colorScheme

    @State private var loadedImage: NSImage?
    @State private var loadedURL: URL?

    var body: some View {
        Group {
            if loadedURL == thumbnailURL, let image = loadedImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: entry.kind.symbolName)
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(ClipboardTheme.accent(for: colorTheme, colorScheme: colorScheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ClipboardTheme.previewBackground(for: colorScheme))
            }
        }
        .task(id: thumbnailURL) {
            loadedImage = nil
            loadedURL = nil
            guard let thumbnailURL, let image = await ThumbnailCache.shared.image(at: thumbnailURL), !Task.isCancelled else { return }
            loadedImage = NSImage(cgImage: image, size: .zero)
            loadedURL = thumbnailURL
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 40 ? 10 : 7, style: .continuous))
    }
}

struct EmptyHistoryView: View {
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 7 : 12) {
            Image(systemName: "clipboard")
                .font(.system(size: compact ? 25 : 38))
                .foregroundStyle(.secondary)
            Text("Your history is empty")
                .font(compact ? .callout.weight(.medium) : .headline)
            Text(compact ? "Copy something to see it here." : "Copy text, an image, or a file to get started.")
                .font(compact ? .caption : .callout)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding()
    }
}

enum ClipboardHistoryFilter {
    static func entries(
        _ entries: [ClipboardEntry],
        matching query: String,
        kind: ClipboardEntryKind? = nil,
        pinnedOnly: Bool = false
    ) -> [ClipboardEntry] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let kindFilteredEntries = kind.map { selectedKind in
            entries.filter { $0.kind == selectedKind || (selectedKind == .file && $0.kind == .pdf) }
        } ?? entries
        let pinnedFilteredEntries = pinnedOnly ? kindFilteredEntries.filter(\.isPinned) : kindFilteredEntries
        guard !normalizedQuery.isEmpty else { return pinnedFilteredEntries }
        return pinnedFilteredEntries.filter { metadataMatches($0, query: normalizedQuery) }
    }

    static func metadataMatches(_ entry: ClipboardEntry, query: String) -> Bool {
        [
            entry.customName,
            entry.preview.title,
            entry.preview.subtitle,
            entry.preview.textExcerpt,
            entry.source?.name,
            entry.files.map(\.displayName).joined(separator: " "),
            entry.files.map(\.url.path).joined(separator: " ")
        ]
        .compactMap { $0 }
        .contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

enum ClipboardHistoryTypeFilter: String, CaseIterable, Identifiable {
    case all
    case text
    case url
    case image
    case file

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "All Types"
        case .text: "Text"
        case .url: "Links"
        case .image: "Images"
        case .file: "Files"
        }
    }

    var kind: ClipboardEntryKind? {
        switch self {
        case .all: nil
        case .text: .text
        case .url: .url
        case .image: .image
        case .file: .file
        }
    }
}

extension ClipboardEntryKind {
    var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .url: "link"
        case .image: "photo"
        case .file: "doc"
        case .pdf: "doc.richtext"
        case .unknown: "doc.questionmark"
        }
    }

    var localizedName: String {
        switch self {
        case .text: "Text"
        case .url: "Link"
        case .image: "Image"
        case .file: "File"
        case .pdf: "PDF"
        case .unknown: "Content"
        }
    }

}
