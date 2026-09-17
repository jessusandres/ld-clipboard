import AppKit
import Combine
import Foundation

struct HistoryStorageConfiguration: Sendable {
    let rootURL: URL
    var maximumEntryCount = 200
    var maximumStorageBytes = 250 * 1024 * 1024

    static var production: HistoryStorageConfiguration {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        return HistoryStorageConfiguration(rootURL: applicationSupport.appendingPathComponent("LDClipboard", isDirectory: true))
    }
}

enum HistoryStoreError: LocalizedError {
    case representationMissing(UUID)

    var errorDescription: String? {
        switch self {
        case let .representationMissing(id):
            return "Representation \(id.uuidString) was not found."
        }
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [ClipboardEntry] = []

    private var configuration: HistoryStorageConfiguration
    private let fileManager: FileManager
    private let catalogURL: URL
    private let payloadDirectoryURL: URL
    private let thumbnailDirectoryURL: URL

    init(
        configuration: HistoryStorageConfiguration = .production,
        fileManager: FileManager = .default
    ) throws {
        self.configuration = configuration
        self.fileManager = fileManager
        self.catalogURL = configuration.rootURL.appendingPathComponent("history.json")
        self.payloadDirectoryURL = configuration.rootURL.appendingPathComponent("Payloads", isDirectory: true)
        self.thumbnailDirectoryURL = configuration.rootURL.appendingPathComponent("Thumbnails", isDirectory: true)

        try fileManager.createDirectory(at: configuration.rootURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: payloadDirectoryURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: thumbnailDirectoryURL, withIntermediateDirectories: true)
        try load()
    }

    @discardableResult
    func record(
        _ captured: CapturedClipboardItem,
        source: ClipboardSource? = nil,
        capturedAt: Date = .now
    ) throws -> ClipboardEntry {
        if let existingIndex = entries.firstIndex(where: { $0.fingerprint == captured.fingerprint }) {
            entries[existingIndex].capturedAt = capturedAt
            entries[existingIndex].source = source ?? entries[existingIndex].source
            sortEntries()
            try persist()
            return entries.first { $0.fingerprint == captured.fingerprint }!
        }

        let entryID = UUID()
        let representations = try writeRepresentations(captured.representations, for: entryID)
        var preview = captured.preview
        if let thumbnail = ThumbnailGenerator.makeThumbnail(from: captured.representations) {
            let fileName = "\(entryID.uuidString).png"
            try thumbnail.write(to: thumbnailDirectoryURL.appendingPathComponent(fileName), options: .atomic)
            preview.thumbnailFileName = fileName
        }

        let files = captured.fileURLs.map {
            ClipboardFileReference(
                id: UUID(),
                url: $0,
                displayName: $0.lastPathComponent,
                isAvailable: fileManager.fileExists(atPath: $0.path)
            )
        }
        let entry = ClipboardEntry(
            id: entryID,
            capturedAt: capturedAt,
            lastPastedAt: nil,
            pasteCount: 0,
            isPinned: false,
            kind: captured.kind,
            preview: preview,
            source: source,
            representations: representations,
            files: files,
            skippedTypeIdentifiers: captured.skippedTypeIdentifiers,
            fingerprint: captured.fingerprint,
            totalSizeBytes: captured.totalSizeBytes
        )

        entries.append(entry)
        sortEntries()
        try enforceLimits()
        try persist()
        return entry
    }

    func recordPaste(for entryID: ClipboardEntry.ID, at date: Date = .now) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        entries[index].recordPaste(at: date)
        try persist()
    }

    func setPinned(_ isPinned: Bool, for entryID: ClipboardEntry.ID) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        entries[index].isPinned = isPinned
        try persist()
    }

    func delete(_ entryID: ClipboardEntry.ID) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let entry = entries.remove(at: index)
        try deleteArtifacts(for: entry)
        try persist()
    }

    func clearHistory(keepingPinned: Bool = true) throws {
        let entriesToDelete = entries.filter { !keepingPinned || !$0.isPinned }
        entries.removeAll { entry in entriesToDelete.contains(where: { $0.id == entry.id }) }
        for entry in entriesToDelete {
            try deleteArtifacts(for: entry)
        }
        try persist()
    }

    func refreshFileAvailability() throws {
        var hasChanges = false
        for index in entries.indices {
            for fileIndex in entries[index].files.indices {
                let isAvailable = fileManager.fileExists(atPath: entries[index].files[fileIndex].url.path)
                if entries[index].files[fileIndex].isAvailable != isAvailable {
                    entries[index].files[fileIndex].isAvailable = isAvailable
                    hasChanges = true
                }
            }
        }
        if hasChanges { try persist() }
    }

    func updateLimits(entryCount: Int, storageBytes: Int) throws {
        configuration.maximumEntryCount = max(10, entryCount)
        configuration.maximumStorageBytes = max(10 * 1024 * 1024, storageBytes)
        try enforceLimits()
        try persist()
    }

    func data(for representation: ClipboardRepresentation) throws -> Data {
        let url = payloadDirectoryURL.appendingPathComponent(representation.payloadFileName)
        guard fileManager.fileExists(atPath: url.path) else {
            throw HistoryStoreError.representationMissing(representation.id)
        }
        return try Data(contentsOf: url)
    }

    func thumbnailURL(for entry: ClipboardEntry) -> URL? {
        guard let fileName = entry.preview.thumbnailFileName else { return nil }
        return thumbnailDirectoryURL.appendingPathComponent(fileName)
    }

    private func load() throws {
        guard fileManager.fileExists(atPath: catalogURL.path) else { return }
        let data = try Data(contentsOf: catalogURL)
        entries = try JSONDecoder.history.decode([ClipboardEntry].self, from: data)
        sortEntries()
        try refreshFileAvailability()
    }

    private func writeRepresentations(
        _ capturedRepresentations: [CapturedClipboardRepresentation],
        for entryID: UUID
    ) throws -> [ClipboardRepresentation] {
        try capturedRepresentations.enumerated().map { index, representation in
            let representationID = UUID()
            let fileName = "\(entryID.uuidString)-\(index).bin"
            try representation.data.write(
                to: payloadDirectoryURL.appendingPathComponent(fileName),
                options: .atomic
            )
            return ClipboardRepresentation(
                id: representationID,
                typeIdentifier: representation.typeIdentifier,
                payloadFileName: fileName,
                byteCount: representation.data.count
            )
        }
    }

    private func enforceLimits() throws {
        while entries.count > configuration.maximumEntryCount
            || entries.reduce(0, { $0 + $1.totalSizeBytes }) > configuration.maximumStorageBytes {
            guard let oldestUnpinnedIndex = entries.lastIndex(where: { !$0.isPinned }) else { return }
            let entry = entries.remove(at: oldestUnpinnedIndex)
            try deleteArtifacts(for: entry)
        }
    }

    private func deleteArtifacts(for entry: ClipboardEntry) throws {
        for representation in entry.representations {
            try removeIfPresent(payloadDirectoryURL.appendingPathComponent(representation.payloadFileName))
        }
        if let thumbnailName = entry.preview.thumbnailFileName {
            try removeIfPresent(thumbnailDirectoryURL.appendingPathComponent(thumbnailName))
        }
    }

    private func removeIfPresent(_ url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private func sortEntries() {
        entries.sort { $0.capturedAt > $1.capturedAt }
    }

    private func persist() throws {
        let data = try JSONEncoder.history.encode(entries)
        try data.write(to: catalogURL, options: .atomic)
    }
}

private extension JSONEncoder {
    static let history: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}

private extension JSONDecoder {
    static let history: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

private enum ThumbnailGenerator {
    static func makeThumbnail(from representations: [CapturedClipboardRepresentation]) -> Data? {
        let imageTypes = [
            NSPasteboard.PasteboardType.png.rawValue,
            NSPasteboard.PasteboardType.tiff.rawValue
        ]
        guard let sourceData = representations.first(where: { imageTypes.contains($0.typeIdentifier) })?.data,
              let sourceImage = NSImage(data: sourceData) else {
            return nil
        }

        let sourceSize = sourceImage.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        let scale = min(320 / sourceSize.width, 200 / sourceSize.height, 1)
        let targetSize = NSSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let image = NSImage(size: targetSize)
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        sourceImage.draw(in: NSRect(origin: .zero, size: targetSize))
        image.unlockFocus()

        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }
}
