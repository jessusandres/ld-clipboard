import AppKit
import SwiftUI

struct ClipboardHistoryView: View {
    @ObservedObject var history: HistoryStore
    @ObservedObject var settings: ClipboardSettings
    let onUse: (ClipboardEntry) -> QuickPasteFeedback
    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""
    @State private var typeFilter: ClipboardHistoryTypeFilter = .all
    @State private var selectedEntryID: ClipboardEntry.ID?
    @State private var isConfirmingClear = false
    @State private var feedback: String?
    @State private var keyboardMonitor: Any?

    private var filteredEntries: [ClipboardEntry] {
        ClipboardHistoryFilter.entries(history.entries, matching: query, kind: typeFilter.kind)
    }

    private var selectedEntry: ClipboardEntry? {
        filteredEntries.first { $0.id == selectedEntryID }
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
            try? history.refreshFileAvailability()
            selectedEntryID = selectedEntryID ?? filteredEntries.first?.id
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
                                    onSelect: { selectedEntryID = entry.id },
                                    onUse: { use(entry) },
                                    onCopy: { copy(entry) },
                                    onOpenURL: { ClipboardEntryActions.openURL(for: entry) },
                                    onRevealFile: { ClipboardEntryActions.revealFile(for: entry) },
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

    private func copy(_ entry: ClipboardEntry) {
        do {
            try ClipboardPasteboardService.write(entry, from: history)
            try history.recordPaste(for: entry.id)
            feedback = "Content copied to the clipboard"
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func use(_ entry: ClipboardEntry) {
        feedback = onUse(entry).message
    }

    private func togglePin(_ entry: ClipboardEntry) {
        do {
            try history.setPinned(!entry.isPinned, for: entry.id)
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func delete(_ entry: ClipboardEntry) {
        let deletedIndex = filteredEntries.firstIndex { $0.id == entry.id }
        do {
            try history.delete(entry.id)
            if selectedEntryID == entry.id {
                guard !filteredEntries.isEmpty else {
                    selectedEntryID = nil
                    feedback = "Item removed from history"
                    return
                }
                selectedEntryID = filteredEntries[min(deletedIndex ?? 0, filteredEntries.count - 1)].id
            }
            feedback = "Item removed from history"
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func deleteSelectedEntry() {
        guard let selectedEntryID,
              let entry = filteredEntries.first(where: { $0.id == selectedEntryID }) else { return }
        delete(entry)
    }

    private func deleteAllEntries() {
        do {
            try history.clearHistory(keepingPinned: false)
            selectedEntryID = nil
            feedback = "History cleared"
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        guard !filteredEntries.isEmpty else { return }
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

            if event.keyCode == 7, modifiers == [.control, .shift], !history.entries.isEmpty {
                isConfirmingClear = true
                return nil
            }

            if event.keyCode == 7, modifiers == .control, selectedEntryID != nil {
                deleteSelectedEntry()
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
}

struct ClipboardHistoryRow: View {
    let entry: ClipboardEntry
    let thumbnailURL: URL?
    let isSelected: Bool
    let onSelect: () -> Void
    let onUse: () -> Void
    let onCopy: () -> Void
    let onOpenURL: () -> Void
    let onRevealFile: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    let colorTheme: ClipboardColorTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 9) {
            ClipboardEntryArtwork(entry: entry, thumbnailURL: thumbnailURL, size: 34, colorTheme: colorTheme)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(entry.preview.title)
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
        .onTapGesture(perform: onSelect)
        .onTapGesture(count: 2, perform: onUse)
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

struct ClipboardEntryArtwork: View {
    let entry: ClipboardEntry
    let thumbnailURL: URL?
    let size: CGFloat
    let colorTheme: ClipboardColorTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let thumbnailURL,
               let image = NSImage(contentsOf: thumbnailURL) {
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
        kind: ClipboardEntryKind? = nil
    ) -> [ClipboardEntry] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let kindFilteredEntries = kind.map { selectedKind in
            entries.filter { $0.kind == selectedKind || (selectedKind == .file && $0.kind == .pdf) }
        } ?? entries
        guard !normalizedQuery.isEmpty else { return kindFilteredEntries }
        return kindFilteredEntries.filter { entry in
            [
                entry.preview.title,
                entry.preview.subtitle,
                entry.preview.textExcerpt,
                entry.source?.name,
                entry.files.map(\.displayName).joined(separator: " "),
                entry.files.map(\.url.path).joined(separator: " ")
            ]
            .compactMap { $0 }
            .contains { $0.localizedCaseInsensitiveContains(normalizedQuery) }
        }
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
