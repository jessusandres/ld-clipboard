import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var history: HistoryStore
    @ObservedObject var monitor: ClipboardMonitor
    @ObservedObject var settings: ClipboardSettings
    let onOpenHistory: () -> Void
    let onOpenSettings: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var visibleEntries: [ClipboardEntry] {
        Array(history.entries.prefix(4))
    }

    private var listHeight: CGFloat {
        guard !visibleEntries.isEmpty else { return 0 }
        return min(CGFloat(visibleEntries.count) * 53 + 16, 228)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clipboard")
                        .font(.headline)
                    Text("\(history.entries.count) \(history.entries.count == 1 ? "saved item" : "saved items")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: monitor.isRunning ? "record.circle.fill" : "pause.circle")
                    .foregroundStyle(monitor.isRunning ? .green : .secondary)
                    .accessibilityLabel(monitor.isRunning ? "Capture active" : "Capture paused")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            if history.entries.isEmpty {
                EmptyHistoryView(compact: true)
                .frame(height: 165)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(visibleEntries) { entry in
                            CompactClipboardEntryRow(
                                entry: entry,
                                thumbnailURL: history.thumbnailURL(for: entry),
                                colorTheme: settings.colorTheme
                            )
                        }
                    }
                    .padding(8)
                }
                .frame(height: listHeight)
            }

            Divider()

            HStack(spacing: 14) {
                Button("Open History…") {
                    onOpenHistory()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)

                Button("Settings…") {
                    onOpenSettings()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Quit Clipboard")
                .accessibilityLabel("Quit Clipboard")
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .frame(width: 360)
        .background(ClipboardTheme.surface(for: colorScheme))
        .preferredColorScheme(settings.appearance.colorScheme)
    }
}

private struct CompactClipboardEntryRow: View {
    let entry: ClipboardEntry
    let thumbnailURL: URL?
    let colorTheme: ClipboardColorTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            ClipboardEntryArtwork(entry: entry, thumbnailURL: thumbnailURL, size: 34, colorTheme: colorTheme)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.preview.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(entry.preview.subtitle ?? entry.source?.name ?? entry.kind.localizedName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(entry.capturedAt, style: .relative)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .background(ClipboardTheme.surface(for: colorScheme))
    }
}
