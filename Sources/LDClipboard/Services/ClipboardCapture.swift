import AppKit
import CryptoKit
import Foundation

struct ClipboardCapturePolicy: Sendable {
    var maximumRepresentationBytes = 16 * 1024 * 1024
    var maximumItemBytes = 25 * 1024 * 1024
}

enum ClipboardCapture {
    static func capture(
        from pasteboard: NSPasteboard = .general,
        policy: ClipboardCapturePolicy = .init()
    ) -> [CapturedClipboardItem] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.compactMap { capture(item: $0, policy: policy) }
    }

    static func capture(
        item: NSPasteboardItem,
        policy: ClipboardCapturePolicy = .init()
    ) -> CapturedClipboardItem? {
        var representations: [CapturedClipboardRepresentation] = []
        var skippedTypeIdentifiers: [String] = []
        var totalSizeBytes = 0

        for type in item.types {
            guard let data = item.data(forType: type)
                ?? item.string(forType: type).map({ Data($0.utf8) }) else {
                skippedTypeIdentifiers.append(type.rawValue)
                continue
            }

            let exceedsRepresentationLimit = data.count > policy.maximumRepresentationBytes
            let exceedsItemLimit = totalSizeBytes + data.count > policy.maximumItemBytes
            guard !exceedsRepresentationLimit, !exceedsItemLimit else {
                skippedTypeIdentifiers.append(type.rawValue)
                continue
            }

            representations.append(.init(typeIdentifier: type.rawValue, data: data))
            totalSizeBytes += data.count
        }

        guard !representations.isEmpty else { return nil }

        let typeIdentifiers = representations.map(\.typeIdentifier)
        let fileURLs = extractFileURLs(from: representations)
        let kind = classify(typeIdentifiers: typeIdentifiers, fileURLs: fileURLs)
        let preview = makePreview(
            kind: kind,
            representations: representations,
            fileURLs: fileURLs
        )

        return CapturedClipboardItem(
            kind: kind,
            preview: preview,
            representations: representations,
            fileURLs: fileURLs,
            skippedTypeIdentifiers: skippedTypeIdentifiers,
            fingerprint: fingerprint(for: representations),
            totalSizeBytes: totalSizeBytes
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
        var hasher = SHA256()
        for representation in representations.sorted(by: { $0.typeIdentifier < $1.typeIdentifier }) {
            hasher.update(data: Data(representation.typeIdentifier.utf8))
            hasher.update(data: representation.data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
