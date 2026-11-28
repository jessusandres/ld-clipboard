import AppKit
import CryptoKit
import Foundation

struct ClipboardCapturePolicy: Sendable {
    var maximumRepresentationBytes = 16 * 1024 * 1024
    var maximumItemBytes = 25 * 1024 * 1024
    var maximumEventBytes = 32 * 1024 * 1024
    var maximumEventItems = 64
}

enum ClipboardCapture {
    static func capture(
        from pasteboard: NSPasteboard = .general,
        policy: ClipboardCapturePolicy = .init()
    ) -> [CapturedClipboardItem] {
        read(from: pasteboard, policy: policy).items.map(prepare)
    }

    static func capture(item: NSPasteboardItem, policy: ClipboardCapturePolicy = .init()) -> CapturedClipboardItem? {
        var readBudget = max(0, policy.maximumEventBytes)
        return read(item: item, policy: policy, remainingBytes: policy.maximumEventBytes, readBudget: &readBudget).map(prepare)
    }

    static func read(from pasteboard: NSPasteboard, policy: ClipboardCapturePolicy = .init()) -> ClipboardCaptureBatch {
        let span = PerformanceSpan("pasteboard.read")
        defer { span.end() }
        var batch = ClipboardCaptureBatch()
        // Drain the autoreleased NSArray first, then drop each item after reading it.
        // NSPasteboardItem can cache even data that our policy rejects.
        var items: [NSPasteboardItem?] = autoreleasepool {
            (pasteboard.pasteboardItems ?? []).map { Optional($0) }
        }
        var remaining = max(0, policy.maximumEventBytes)
        var readBudget = remaining
        for index in items.indices {
            autoreleasepool {
                guard let item = items[index] else { return }
                items[index] = nil
                guard remaining > 0, readBudget > 0, batch.items.count < max(0, policy.maximumEventItems) else {
                    batch.omittedItems += 1
                    batch.omittedRepresentations += item.types.count
                    return
                }
                if let snapshot = read(item: item, policy: policy, remainingBytes: remaining, readBudget: &readBudget) {
                    remaining -= snapshot.totalSizeBytes
                    batch.items.append(snapshot)
                    batch.omittedRepresentations += snapshot.skippedTypeIdentifiers.count
                } else {
                    batch.omittedItems += 1
                    batch.omittedRepresentations += item.types.count
                }
            }
        }
        return batch
    }

    private static func read(item: NSPasteboardItem, policy: ClipboardCapturePolicy, remainingBytes: Int, readBudget: inout Int) -> ClipboardCaptureSnapshot? {
        var representations: [CapturedClipboardRepresentation] = []
        var skipped: [String] = []
        var total = 0
        let limit = max(0, min(policy.maximumItemBytes, remainingBytes))
        var itemReadBudget = max(0, policy.maximumItemBytes)
        for type in item.types {
            // Do not ask providers for more data once the retained-data budget is exhausted.
            let accepted: Data? = autoreleasepool {
                guard total < limit, readBudget > 0, itemReadBudget > 0,
                      let data = item.data(forType: type) ?? item.string(forType: type).map({ Data($0.utf8) }) else { return nil }
                // Rejected data can remain cached by AppKit. Charge every materialized byte,
                // then stop requesting formats/items when the read allowance is exhausted.
                readBudget = max(0, readBudget - data.count)
                itemReadBudget = max(0, itemReadBudget - data.count)
                guard data.count <= policy.maximumRepresentationBytes, data.count <= limit - total else { return nil }
                return data
            }
            guard let data = accepted else {
                skipped.append(type.rawValue)
                continue
            }
            representations.append(.init(typeIdentifier: type.rawValue, data: data))
            total += data.count
        }
        guard !representations.isEmpty else { return nil }
        return ClipboardCaptureSnapshot(representations: representations, skippedTypeIdentifiers: skipped, totalSizeBytes: total)
    }

    static func prepare(_ snapshot: ClipboardCaptureSnapshot) -> CapturedClipboardItem {
        let span = PerformanceSpan("capture.prepare", bytes: snapshot.totalSizeBytes)
        defer { span.end() }
        let representations = snapshot.representations
        let fileURLs = extractFileURLs(from: representations)
        let kind = classify(typeIdentifiers: representations.map(\.typeIdentifier), fileURLs: fileURLs)
        return CapturedClipboardItem(
            kind: kind,
            preview: makePreview(kind: kind, representations: representations, fileURLs: fileURLs),
            representations: representations,
            fileURLs: fileURLs,
            skippedTypeIdentifiers: snapshot.skippedTypeIdentifiers,
            fingerprint: fingerprint(for: representations),
            totalSizeBytes: snapshot.totalSizeBytes
        )
    }

    static func classify(
        typeIdentifiers: [String],
        fileURLs: [URL] = []
    ) -> ClipboardEntryKind {
        let types = Set(typeIdentifiers)
        if !fileURLs.isEmpty || types.contains(NSPasteboard.PasteboardType.fileURL.rawValue) {
            return .file
        }
        if types.contains(NSPasteboard.PasteboardType.pdf.rawValue) {
            return .pdf
        }
        if types.contains(NSPasteboard.PasteboardType.png.rawValue)
            || types.contains(NSPasteboard.PasteboardType.tiff.rawValue) {
            return .image
        }
        if types.contains(NSPasteboard.PasteboardType.URL.rawValue) {
            return .url
        }
        if types.contains(NSPasteboard.PasteboardType.string.rawValue)
            || types.contains(NSPasteboard.PasteboardType.rtf.rawValue)
            || types.contains(NSPasteboard.PasteboardType.html.rawValue) {
            return .text
        }
        return .unknown
    }

    private static func makePreview(
        kind: ClipboardEntryKind,
        representations: [CapturedClipboardRepresentation],
        fileURLs: [URL]
    ) -> ClipboardPreview {
        switch kind {
        case .file:
            let firstFile = fileURLs.first
            return ClipboardPreview(
                title: firstFile?.lastPathComponent ?? "File",
                subtitle: firstFile?.deletingLastPathComponent().path,
                textExcerpt: nil,
                thumbnailFileName: nil
            )
        case .url:
            let value = string(for: .URL, in: representations) ?? "Link"
            return ClipboardPreview(
                title: value,
                subtitle: URL(string: value)?.host,
                textExcerpt: nil,
                thumbnailFileName: nil
            )
        case .image:
            return ClipboardPreview(title: "Image", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil)
        case .pdf:
            return ClipboardPreview(title: "PDF Document", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil)
        case .text:
            let text = string(for: .string, in: representations)
                ?? string(for: .rtf, in: representations)
                ?? "Text"
            let normalized = text.replacingOccurrences(of: "\\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let excerpt = String(normalized.prefix(180))
            return ClipboardPreview(
                title: excerpt.isEmpty ? "Text" : String(excerpt.prefix(72)),
                subtitle: nil,
                textExcerpt: excerpt.isEmpty ? nil : excerpt,
                thumbnailFileName: nil
            )
        case .unknown:
            return ClipboardPreview(title: "Content", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil)
        }
    }

    private static func extractFileURLs(
        from representations: [CapturedClipboardRepresentation]
    ) -> [URL] {
        representations.compactMap { representation in
            guard representation.typeIdentifier == NSPasteboard.PasteboardType.fileURL.rawValue,
                  let rawURL = String(data: representation.data, encoding: .utf8) else {
                return nil
            }
            return URL(string: rawURL)
        }
    }

    private static func string(
        for type: NSPasteboard.PasteboardType,
        in representations: [CapturedClipboardRepresentation]
    ) -> String? {
        guard let data = representations.first(where: { $0.typeIdentifier == type.rawValue })?.data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func fingerprint(for representations: [CapturedClipboardRepresentation]) -> String {
        let span = PerformanceSpan("capture.fingerprint", bytes: representations.reduce(0) { $0 + $1.data.count })
        defer { span.end() }
        var hasher = SHA256()
        for representation in representations.sorted(by: { $0.typeIdentifier < $1.typeIdentifier }) {
            hasher.update(data: Data(representation.typeIdentifier.utf8))
            hasher.update(data: representation.data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct ClipboardCaptureSnapshot: Sendable {
    let representations: [CapturedClipboardRepresentation]
    let skippedTypeIdentifiers: [String]
    let totalSizeBytes: Int
}

struct ClipboardCaptureBatch: Sendable {
    var items: [ClipboardCaptureSnapshot] = []
    var omittedItems = 0
    var omittedRepresentations = 0
    var totalSizeBytes: Int { items.reduce(0) { $0 + $1.totalSizeBytes } }
}
