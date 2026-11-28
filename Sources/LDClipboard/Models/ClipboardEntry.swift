import Foundation

enum ClipboardEntryKind: String, Codable, CaseIterable, Sendable {
    case text
    case url
    case image
    case file
    case pdf
    case unknown
}

struct ClipboardEntry: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var capturedAt: Date
    var lastPastedAt: Date?
    var pasteCount: Int
    var isPinned: Bool
    var customName: String? = nil
    var kind: ClipboardEntryKind
    var preview: ClipboardPreview
    var source: ClipboardSource?
    var representations: [ClipboardRepresentation]
    var files: [ClipboardFileReference]
    var skippedTypeIdentifiers: [String]
    var fingerprint: String
    var totalSizeBytes: Int

    var displayTitle: String {
        customName ?? preview.title
    }

    mutating func recordPaste(at date: Date = .now) {
        lastPastedAt = date
        pasteCount += 1
    }
}

struct ClipboardPreview: Codable, Hashable, Sendable {
    var title: String
    var subtitle: String?
    var textExcerpt: String?
    var thumbnailFileName: String?
}

struct ClipboardSource: Codable, Hashable, Sendable {
    var bundleIdentifier: String?
    var name: String
}

struct ClipboardRepresentation: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    let typeIdentifier: String
    let payloadFileName: String
    let byteCount: Int
}

struct ClipboardFileReference: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    let url: URL
    let displayName: String
    var isAvailable: Bool
}

struct CapturedClipboardItem: Sendable {
    let kind: ClipboardEntryKind
    let preview: ClipboardPreview
    let representations: [CapturedClipboardRepresentation]
    let fileURLs: [URL]
    let skippedTypeIdentifiers: [String]
    let fingerprint: String
    let totalSizeBytes: Int
}

struct CapturedClipboardRepresentation: Sendable {
    let typeIdentifier: String
    let data: Data
}
