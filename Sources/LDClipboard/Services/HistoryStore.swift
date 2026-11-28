import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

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

struct PendingClipboardDeletion: Identifiable, Equatable, Sendable {
    let entry: ClipboardEntry
    let expiresAt: Date
    let token: UUID

    var id: UUID { token }
}

enum HistoryStoreError: LocalizedError {
    case representationMissing(UUID)
    case customNameRequiresPinnedEntry
    case customNameTooLong
    case customNameContainsLineBreak
    case entryMissing(UUID)
    case noPendingDeletion
    case deletionExpired
    case restoredEntryExceedsLimits
    case invalidPendingDeletionManifest

    var errorDescription: String? {
        switch self {
        case let .representationMissing(id):
            "Representation \(id.uuidString) was not found."
        case .customNameRequiresPinnedEntry:
            "Pin this item before giving it a name."
        case .customNameTooLong:
            "Names can contain up to 80 characters."
        case .customNameContainsLineBreak:
            "Names must fit on one line."
        case let .entryMissing(id):
            "Clipboard item \(id.uuidString) is no longer in history."
        case .noPendingDeletion:
            "There is no recent item to restore."
        case .deletionExpired:
            "The undo period has expired."
        case .restoredEntryExceedsLimits:
            "There is not enough history capacity to restore this item."
        case .invalidPendingDeletionManifest:
            "A pending deletion record is invalid and was left untouched."
        }
    }
}

struct HistoryStorageMetrics: Sendable {
    var catalogCommits = 0
    var catalogBytesWritten = 0
    var payloadBytesRead = 0
}

final class HistoryStorage {
    private(set) var metrics = HistoryStorageMetrics()
    private(set) var entries: [ClipboardEntry] = []
    private(set) var pendingDeletion: PendingClipboardDeletion?
    private(set) var maintenanceError: String?

    private var configuration: HistoryStorageConfiguration
    private let fileManager: FileManager
    private var batching = false
    private var deferredDeletions: [ClipboardEntry] = []
    private var batchPayloads: [String] = []
    private var batchThumbnails: [String] = []
    private var operationDate: Date = .now
    private let catalogURL: URL
    private let payloadDirectoryURL: URL
    private let thumbnailDirectoryURL: URL
    private let pendingDeletionDirectoryURL: URL

    init(
        configuration: HistoryStorageConfiguration = .production,
        fileManager: FileManager = .default
    ) throws {
        self.configuration = configuration
        self.fileManager = fileManager
        self.catalogURL = configuration.rootURL.appendingPathComponent("history.json")
        self.payloadDirectoryURL = configuration.rootURL.appendingPathComponent("Payloads", isDirectory: true)
        self.thumbnailDirectoryURL = configuration.rootURL.appendingPathComponent("Thumbnails", isDirectory: true)
        self.pendingDeletionDirectoryURL = configuration.rootURL.appendingPathComponent("PendingDeletion", isDirectory: true)

        try fileManager.createDirectory(at: configuration.rootURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: payloadDirectoryURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: thumbnailDirectoryURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: pendingDeletionDirectoryURL, withIntermediateDirectories: true)
        try load()
    }

    func setOperationDate(_ date: Date) { operationDate = date }

    @discardableResult
    func record(
        _ captured: CapturedClipboardItem,
        source: ClipboardSource? = nil,
        capturedAt: Date = .now
    ) throws -> ClipboardEntry {
        if let existingIndex = entries.firstIndex(where: { $0.fingerprint == captured.fingerprint }) {
            var updatedEntries = entries
            updatedEntries[existingIndex].capturedAt = capturedAt
            updatedEntries[existingIndex].source = source ?? updatedEntries[existingIndex].source
            updatedEntries.sort { $0.capturedAt > $1.capturedAt }
            try persist(updatedEntries)
            entries = updatedEntries
            return updatedEntries.first { $0.fingerprint == captured.fingerprint }!
        }

        let projectedStorageBytes = entries.reduce(0) { $0 + $1.totalSizeBytes }
            + (pendingDeletion?.entry.totalSizeBytes ?? 0)
            + captured.totalSizeBytes
        if pendingDeletion != nil,
           (entries.count + 1 > configuration.maximumEntryCount || projectedStorageBytes > configuration.maximumStorageBytes) {
            try finalizePendingDeletion()
        }

        let entryID = UUID()
        var writtenPayloadNames: [String] = []
        var writtenThumbnailName: String?
        var catalogCommitted = false
        do {
            let representations = try writeRepresentations(captured.representations, for: entryID)
            writtenPayloadNames = representations.map(\.payloadFileName)
            if batching { batchPayloads += writtenPayloadNames }
            var preview = captured.preview
            if let thumbnail = ThumbnailGenerator.makeThumbnail(from: captured.representations) {
                let fileName = "\(entryID.uuidString).png"
                try thumbnail.write(to: thumbnailDirectoryURL.appendingPathComponent(fileName), options: .atomic)
                writtenThumbnailName = fileName
                if batching { batchThumbnails.append(fileName) }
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

            var candidate = entries + [entry]
            candidate.sort { $0.capturedAt > $1.capturedAt }
            let evicted = applyingRetention(to: &candidate)
            try persist(candidate)
            entries = candidate
            catalogCommitted = true
            try deleteArtifacts(for: evicted)
            return entry
        } catch {
            if !catalogCommitted {
                for fileName in writtenPayloadNames {
                    try? removeIfPresent(payloadDirectoryURL.appendingPathComponent(fileName))
                }
                if let writtenThumbnailName {
                    try? removeIfPresent(thumbnailDirectoryURL.appendingPathComponent(writtenThumbnailName))
                }
            }
            throw error
        }
    }

    func recordBatch(_ captures: [CapturedClipboardItem], source: ClipboardSource?, capturedAt: Date) throws {
        guard !captures.isEmpty else { return }
        // Pending deletion finalization is durable independently of this transaction.
        if let pendingDeletion {
            var knownFingerprints = Set(entries.map(\.fingerprint))
            let newCaptures = captures.filter { knownFingerprints.insert($0.fingerprint).inserted }
            let projectedBytes = entries.reduce(pendingDeletion.entry.totalSizeBytes) { $0 + $1.totalSizeBytes }
                + newCaptures.reduce(0) { $0 + $1.totalSizeBytes }
            if entries.count + newCaptures.count > configuration.maximumEntryCount || projectedBytes > configuration.maximumStorageBytes {
                try finalizePendingDeletion()
            }
        }
        let previous = entries
        batching = true
        defer {
            batching = false
            deferredDeletions = []
            batchPayloads = []
            batchThumbnails = []
        }
        do {
            for (index, capture) in captures.enumerated() {
                try record(capture, source: source, capturedAt: capturedAt.addingTimeInterval(Double(index) / 1_000_000))
            }
            batching = false
            try persist(entries)
        } catch {
            entries = previous
            for name in batchPayloads { try? removeIfPresent(payloadDirectoryURL.appendingPathComponent(name)) }
            for name in batchThumbnails { try? removeIfPresent(thumbnailDirectoryURL.appendingPathComponent(name)) }
            throw error
        }
        try deleteArtifacts(for: deferredDeletions)
    }

    func recordPaste(for entryID: ClipboardEntry.ID, at date: Date = .now) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        var updatedEntries = entries
        updatedEntries[index].recordPaste(at: date)
        try persist(updatedEntries)
        entries = updatedEntries
    }

    func setPinned(_ isPinned: Bool, for entryID: ClipboardEntry.ID) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        var updatedEntries = entries
        updatedEntries[index].isPinned = isPinned
        try persist(updatedEntries)
        entries = updatedEntries
    }

    func setCustomName(_ name: String?, for entryID: ClipboardEntry.ID) throws {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else {
            throw HistoryStoreError.entryMissing(entryID)
        }
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedName, !trimmedName.isEmpty {
            guard entries[index].isPinned || entries[index].customName != nil else {
                throw HistoryStoreError.customNameRequiresPinnedEntry
            }
            guard !trimmedName.contains(where: \.isNewline) else {
                throw HistoryStoreError.customNameContainsLineBreak
            }
            guard trimmedName.count <= 80 else { throw HistoryStoreError.customNameTooLong }
        }

        var updatedEntries = entries
        updatedEntries[index].customName = trimmedName?.isEmpty == true ? nil : trimmedName
        try persist(updatedEntries)
        entries = updatedEntries
    }

    /// Removes an item from the visible catalog immediately and keeps its files recoverable for eight seconds.
    func delete(_ entryID: ClipboardEntry.ID) throws {
        try deleteWithUndo(entryID)
    }

    func deleteWithUndo(_ entryID: ClipboardEntry.ID) throws {
        guard let entry = entries.first(where: { $0.id == entryID }) else { return }
        try finalizePendingDeletion()

        let token = UUID()
        let expiresAt = operationDate.addingTimeInterval(8)
        let directory = pendingDeletionDirectoryURL.appendingPathComponent(token.uuidString, isDirectory: true)
        let assets = artifactNames(for: entry)
        let manifest = PendingDeletionManifest(token: token, entry: entry, expiresAt: expiresAt, assets: assets)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        var preservePendingDirectory = false
        do {
            try writeManifest(manifest, in: directory)
            var movedAssets: [PendingDeletionAsset] = []
            do {
                for asset in assets {
                    let source = activeURL(for: asset)
                    guard fileManager.fileExists(atPath: source.path) else { continue }
                    let destinationDirectory = directory.appendingPathComponent(asset.kind.directoryName, isDirectory: true)
                    try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
                    try fileManager.moveItem(at: source, to: destinationDirectory.appendingPathComponent(asset.fileName))
                    movedAssets.append(asset)
                }

                let candidate = entries.filter { $0.id != entryID }
                try persist(candidate)
                entries = candidate
                let pending = PendingClipboardDeletion(entry: entry, expiresAt: expiresAt, token: token)
                pendingDeletion = pending
            } catch {
                do {
                    try rollbackMovedAssets(movedAssets, from: directory)
                    try? removeIfPresent(directory)
                } catch {
                    preservePendingDirectory = true
                    maintenanceError = error.localizedDescription
                }
                throw error
            }
        } catch {
            if !preservePendingDirectory { try? removeIfPresent(directory) }
            throw error
        }
    }

    @discardableResult
    func undoLastDeletion() throws -> ClipboardEntry {
        guard let pending = pendingDeletion else { throw HistoryStoreError.noPendingDeletion }
        guard pending.expiresAt > operationDate else {
            try finalizePendingDeletion()
            throw HistoryStoreError.deletionExpired
        }

        let manifest = try readManifest(for: pending)
        let pendingDirectory = pendingDirectoryURL(for: pending.token)
        var candidate = entries
        let restoredEntry: ClipboardEntry

        if let activeIndex = candidate.firstIndex(where: { $0.fingerprint == manifest.entry.fingerprint }) {
            candidate[activeIndex] = refreshAvailability(for: merge(manifest.entry, into: candidate[activeIndex]))
            restoredEntry = candidate[activeIndex]
        } else {
            let availableEntry = refreshAvailability(for: manifest.entry)
            candidate.append(availableEntry)
            candidate.sort { $0.capturedAt > $1.capturedAt }
            restoredEntry = availableEntry
        }

        let evicted = applyingRetention(to: &candidate, protecting: restoredEntry.id, includingPendingDeletion: false)
        let projectedBytes = candidate.reduce(0) { $0 + $1.totalSizeBytes }
        guard candidate.contains(where: { $0.id == restoredEntry.id }),
              candidate.count <= configuration.maximumEntryCount,
              projectedBytes <= configuration.maximumStorageBytes else {
            throw HistoryStoreError.restoredEntryExceedsLimits
        }
        candidate.sort { $0.capturedAt > $1.capturedAt }

        var restoredAssets: [PendingDeletionAsset] = []
        do {
            if !entries.contains(where: { $0.fingerprint == manifest.entry.fingerprint }) {
                for asset in manifest.assets {
                    let staged = stagedURL(for: asset, in: pendingDirectory)
                    guard fileManager.fileExists(atPath: staged.path) else { continue }
                    let destination = activeURL(for: asset)
                    if fileManager.fileExists(atPath: destination.path) {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    try fileManager.moveItem(at: staged, to: destination)
                    restoredAssets.append(asset)
                }
            }
            try persist(candidate)
        } catch {
            rollbackRestoredAssets(restoredAssets, to: pendingDirectory)
            throw error
        }

        entries = candidate
        pendingDeletion = nil
        maintenanceError = nil
        do {
            try deleteArtifacts(for: evicted)
        } catch {
            maintenanceError = error.localizedDescription
        }
        do {
            try removeIfPresent(pendingDirectory)
        } catch {
            maintenanceError = error.localizedDescription
        }
        return restoredEntry
    }

    /// Finalizes the pending deletion and frees its staged files.
    func finalizePendingDeletion() throws {
        guard let pending = pendingDeletion else { return }
        do {
            try removeIfPresent(pendingDirectoryURL(for: pending.token))
        } catch {
            throw error
        }
        pendingDeletion = nil
        maintenanceError = nil
    }

    func clearHistory(keepingPinned: Bool = true) throws {
        try finalizePendingDeletion()
        let entriesToDelete = entries.filter { !keepingPinned || !$0.isPinned }
        let candidate = entries.filter { keepingPinned && $0.isPinned }
        try persist(candidate)
        entries = candidate
        try deleteArtifacts(for: entriesToDelete)
    }

    func refreshFileAvailability() throws {
        var updatedEntries = entries
        var hasChanges = false
        for index in updatedEntries.indices {
            for fileIndex in updatedEntries[index].files.indices {
                let isAvailable = fileManager.fileExists(atPath: updatedEntries[index].files[fileIndex].url.path)
                if updatedEntries[index].files[fileIndex].isAvailable != isAvailable {
                    updatedEntries[index].files[fileIndex].isAvailable = isAvailable
                    hasChanges = true
                }
            }
        }
        if hasChanges {
            try persist(updatedEntries)
            entries = updatedEntries
        }
    }

    func updateLimits(entryCount: Int, storageBytes: Int) throws {
        let oldConfiguration = configuration
        configuration.maximumEntryCount = max(10, entryCount)
        configuration.maximumStorageBytes = max(10 * 1024 * 1024, storageBytes)
        var catalogCommitted = false
        do {
            let estimatedUsage = entries.reduce(0) { $0 + $1.totalSizeBytes }
                + (pendingDeletion?.entry.totalSizeBytes ?? 0)
            if entries.count > configuration.maximumEntryCount || estimatedUsage > configuration.maximumStorageBytes {
                try finalizePendingDeletion()
            }
            var candidate = entries
            let evicted = applyingRetention(to: &candidate)
            try persist(candidate)
            entries = candidate
            catalogCommitted = true
            try deleteArtifacts(for: evicted)
        } catch {
            if !catalogCommitted { configuration = oldConfiguration }
            throw error
        }
    }

    func data(for representation: ClipboardRepresentation) throws -> Data {
        let span = PerformanceSpan("payload.read", bytes: representation.byteCount)
        defer { span.end() }
        let url = payloadDirectoryURL.appendingPathComponent(representation.payloadFileName)
        guard fileManager.fileExists(atPath: url.path) else {
            throw HistoryStoreError.representationMissing(representation.id)
        }
        let data = try Data(contentsOf: url)
        metrics.payloadBytesRead += data.count
        return data
    }

    func searchDocument(for entry: ClipboardEntry) -> ClipboardSearchDocument {
        ClipboardSearchDocument(
            entry: entry,
            payloads: entry.representations.filter { ClipboardTextTypes.priority($0.typeIdentifier) != nil }.map {
                ClipboardTextPayload(
                    typeIdentifier: $0.typeIdentifier,
                    url: payloadDirectoryURL.appendingPathComponent($0.payloadFileName)
                )
            }
        )
    }

    /// Takes an in-memory snapshot before asynchronous paste preparation can yield to deletion or cleanup.
    func snapshotTextDocument(for entry: ClipboardEntry) throws -> ClipboardSearchDocument {
        guard entries.contains(where: { $0.id == entry.id }) else { throw HistoryStoreError.entryMissing(entry.id) }
        return ClipboardSearchDocument(
            entry: entry,
            payloads: entry.representations.filter { ClipboardTextTypes.priority($0.typeIdentifier) != nil }.map { representation in
                ClipboardTextPayload(
                    typeIdentifier: representation.typeIdentifier,
                    url: payloadDirectoryURL.appendingPathComponent(representation.payloadFileName),
                    dataSnapshot: try? data(for: representation)
                )
            }
        )
    }

    func snapshotRepresentations(for entry: ClipboardEntry) throws -> [CapturedClipboardRepresentation] {
        guard entries.contains(where: { $0.id == entry.id }) else { throw HistoryStoreError.entryMissing(entry.id) }
        return try entry.representations.map { .init(typeIdentifier: $0.typeIdentifier, data: try data(for: $0)) }
    }

    func thumbnailURL(for entry: ClipboardEntry) -> URL? {
        guard let fileName = entry.preview.thumbnailFileName else { return nil }
        return thumbnailDirectoryURL.appendingPathComponent(fileName)
    }

    private func load() throws {
        if fileManager.fileExists(atPath: catalogURL.path) {
            let data = try Data(contentsOf: catalogURL)
            entries = try JSONDecoder.history.decode([ClipboardEntry].self, from: data)
            sortEntries()
        }
        try reconcilePendingDeletionDirectories()
        try refreshFileAvailability()
    }

    private func reconcilePendingDeletionDirectories() throws {
        let directories = try fileManager.contentsOfDirectory(
            at: pendingDeletionDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        for directory in directories {
            guard let manifest = try? decodeManifest(in: directory),
                  UUID(uuidString: directory.lastPathComponent) == manifest.token,
                  Self.isValid(manifest) else {
                NSLog("LDClipboard: preserved an unreadable pending deletion at %@", directory.path)
                maintenanceError = HistoryStoreError.invalidPendingDeletionManifest.localizedDescription
                continue
            }
            for asset in manifest.assets {
                let active = activeURL(for: asset)
                let staged = stagedURL(for: asset, in: directory)
                let isReferenced = isReferenced(asset)
                if isReferenced {
                    if fileManager.fileExists(atPath: staged.path), !fileManager.fileExists(atPath: active.path) {
                        try fileManager.moveItem(at: staged, to: active)
                    } else if fileManager.fileExists(atPath: staged.path), fileManager.fileExists(atPath: active.path) {
                        try removeIfPresent(staged)
                    }
                } else {
                    try removeIfPresent(staged)
                    try removeIfPresent(active)
                }
            }
            try removeIfPresent(directory)
        }
    }

    private func writeRepresentations(
        _ capturedRepresentations: [CapturedClipboardRepresentation],
        for entryID: UUID
    ) throws -> [ClipboardRepresentation] {
        let span = PerformanceSpan("payload.write", bytes: capturedRepresentations.reduce(0) { $0 + $1.data.count })
        defer { span.end() }
        var writtenFileNames: [String] = []
        do {
            return try capturedRepresentations.enumerated().map { index, representation in
                let representationID = UUID()
                let fileName = "\(entryID.uuidString)-\(index).bin"
                try representation.data.write(
                    to: payloadDirectoryURL.appendingPathComponent(fileName),
                    options: .atomic
                )
                writtenFileNames.append(fileName)
                return ClipboardRepresentation(
                    id: representationID,
                    typeIdentifier: representation.typeIdentifier,
                    payloadFileName: fileName,
                    byteCount: representation.data.count
                )
            }
        } catch {
            for fileName in writtenFileNames {
                try? removeIfPresent(payloadDirectoryURL.appendingPathComponent(fileName))
            }
            throw error
        }
    }

    @discardableResult
    private func applyingRetention(
        to candidate: inout [ClipboardEntry],
        protecting protectedID: UUID? = nil,
        includingPendingDeletion: Bool = true
    ) -> [ClipboardEntry] {
        var evicted: [ClipboardEntry] = []
        let pendingBytes = includingPendingDeletion ? (pendingDeletion?.entry.totalSizeBytes ?? 0) : 0
        var totalBytes = candidate.reduce(pendingBytes) { $0 + $1.totalSizeBytes }
        var count = candidate.count
        var victimIDs: Set<UUID> = []
        for entry in candidate.reversed() {
            guard count > configuration.maximumEntryCount || totalBytes > configuration.maximumStorageBytes else { break }
            guard !entry.isPinned, entry.id != protectedID else { continue }
            evicted.append(entry)
            victimIDs.insert(entry.id)
            count -= 1
            totalBytes -= entry.totalSizeBytes
        }
        candidate.removeAll { victimIDs.contains($0.id) }
        return evicted
    }

    private func artifactNames(for entry: ClipboardEntry) -> [PendingDeletionAsset] {
        let payloads = entry.representations.map {
            PendingDeletionAsset(kind: .payload, fileName: $0.payloadFileName)
        }
        let thumbnail = entry.preview.thumbnailFileName.map {
            PendingDeletionAsset(kind: .thumbnail, fileName: $0)
        }
        return (payloads + (thumbnail.map { [$0] } ?? [])).filter {
            Self.isSafeFileName($0) && fileManager.fileExists(atPath: activeURL(for: $0).path)
        }
    }

    private func deleteArtifacts(for entries: [ClipboardEntry]) throws {
        if batching { deferredDeletions += entries; return }
        for entry in entries { try deleteArtifacts(for: entry) }
    }

    private func deleteArtifacts(for entry: ClipboardEntry) throws {
        for representation in entry.representations {
            guard Self.isSafeFileName(representation.payloadFileName) else { continue }
            try removeIfPresent(payloadDirectoryURL.appendingPathComponent(representation.payloadFileName))
        }
        if let thumbnailName = entry.preview.thumbnailFileName, Self.isSafeFileName(thumbnailName) {
            try removeIfPresent(thumbnailDirectoryURL.appendingPathComponent(thumbnailName))
        }
    }

    private func merge(_ deleted: ClipboardEntry, into active: ClipboardEntry) -> ClipboardEntry {
        var merged = active
        merged.capturedAt = max(active.capturedAt, deleted.capturedAt)
        if deleted.capturedAt > active.capturedAt { merged.source = deleted.source ?? active.source }
        merged.isPinned = active.isPinned || deleted.isPinned
        merged.pasteCount = active.pasteCount + deleted.pasteCount
        merged.lastPastedAt = [active.lastPastedAt, deleted.lastPastedAt].compactMap { $0 }.max()
        merged.customName = active.customName ?? deleted.customName
        return merged
    }

    private func refreshAvailability(for entry: ClipboardEntry) -> ClipboardEntry {
        var refreshed = entry
        for index in refreshed.files.indices {
            refreshed.files[index].isAvailable = fileManager.fileExists(atPath: refreshed.files[index].url.path)
        }
        return refreshed
    }

    private func rollbackMovedAssets(_ assets: [PendingDeletionAsset], from directory: URL) throws {
        for asset in assets.reversed() {
            let staged = stagedURL(for: asset, in: directory)
            guard fileManager.fileExists(atPath: staged.path) else { continue }
            try fileManager.moveItem(at: staged, to: activeURL(for: asset))
        }
    }

    private func rollbackRestoredAssets(_ assets: [PendingDeletionAsset], to directory: URL) {
        for asset in assets.reversed() {
            let active = activeURL(for: asset)
            guard fileManager.fileExists(atPath: active.path) else { continue }
            let stagingDirectory = directory.appendingPathComponent(asset.kind.directoryName, isDirectory: true)
            do {
                try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
                try fileManager.moveItem(at: active, to: stagingDirectory.appendingPathComponent(asset.fileName))
            } catch {
                maintenanceError = error.localizedDescription
            }
        }
    }

    private func isReferenced(_ asset: PendingDeletionAsset) -> Bool {
        switch asset.kind {
        case .payload:
            entries.contains { $0.representations.contains { $0.payloadFileName == asset.fileName } }
        case .thumbnail:
            entries.contains { $0.preview.thumbnailFileName == asset.fileName }
        }
    }

    private func activeURL(for asset: PendingDeletionAsset) -> URL {
        activeURL(for: asset.kind, fileName: asset.fileName)
    }

    private func activeURL(for kind: PendingDeletionAsset.Kind, fileName: String) -> URL {
        (kind == .payload ? payloadDirectoryURL : thumbnailDirectoryURL).appendingPathComponent(fileName)
    }

    private func stagedURL(for asset: PendingDeletionAsset, in directory: URL) -> URL {
        directory.appendingPathComponent(asset.kind.directoryName, isDirectory: true).appendingPathComponent(asset.fileName)
    }

    private func pendingDirectoryURL(for token: UUID) -> URL {
        pendingDeletionDirectoryURL.appendingPathComponent(token.uuidString, isDirectory: true)
    }

    private func writeManifest(_ manifest: PendingDeletionManifest, in directory: URL) throws {
        let data = try JSONEncoder.history.encode(manifest)
        try data.write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
    }

    private func readManifest(for pending: PendingClipboardDeletion) throws -> PendingDeletionManifest {
        let directory = pendingDirectoryURL(for: pending.token)
        let manifest = try decodeManifest(in: directory)
        guard manifest.entry.id == pending.entry.id,
              UUID(uuidString: directory.lastPathComponent) == manifest.token,
              Self.isValid(manifest) else {
            throw HistoryStoreError.invalidPendingDeletionManifest
        }
        return manifest
    }

    private func decodeManifest(in directory: URL) throws -> PendingDeletionManifest {
        let data = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        return try JSONDecoder.history.decode(PendingDeletionManifest.self, from: data)
    }

    private func removeIfPresent(_ url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private static func isSafeFileName(_ asset: PendingDeletionAsset) -> Bool {
        isSafeFileName(asset.fileName)
    }

    private static func isValid(_ manifest: PendingDeletionManifest) -> Bool {
        guard manifest.entry.representations.allSatisfy({ isSafeFileName($0.payloadFileName) }),
              manifest.entry.preview.thumbnailFileName.map(isSafeFileName) ?? true else { return false }
        let expectedAssets = Set(
            manifest.entry.representations.map { "payload:\($0.payloadFileName)" }
                + (manifest.entry.preview.thumbnailFileName.map { ["thumbnail:\($0)"] } ?? [])
        )
        let actualAssets = manifest.assets.map { "\($0.kind.rawValue):\($0.fileName)" }
        guard Set(actualAssets).count == actualAssets.count,
              manifest.assets.allSatisfy(Self.isSafeFileName),
              actualAssets.allSatisfy(expectedAssets.contains) else { return false }
        guard manifest.entry.representations.allSatisfy({
            $0.payloadFileName.hasPrefix("\(manifest.entry.id.uuidString)-")
        }) else { return false }
        if let thumbnail = manifest.entry.preview.thumbnailFileName,
           thumbnail != "\(manifest.entry.id.uuidString).png" {
            return false
        }
        return true
    }

    private static func isSafeFileName(_ fileName: String) -> Bool {
        !fileName.isEmpty && fileName != "." && fileName != ".." && URL(fileURLWithPath: fileName).lastPathComponent == fileName
    }

    private func sortEntries() {
        entries.sort { $0.capturedAt > $1.capturedAt }
    }

    private func persist(_ entries: [ClipboardEntry]? = nil) throws {
        if batching { return }
        let span = PerformanceSpan("catalog.commit")
        defer { span.end() }
        let data = try JSONEncoder.history.encode(entries ?? self.entries)
        try data.write(to: catalogURL, options: .atomic)
        metrics.catalogCommits += 1
        metrics.catalogBytesWritten += data.count
    }
}

private struct PendingDeletionManifest: Codable {
    let token: UUID
    let entry: ClipboardEntry
    let expiresAt: Date
    let assets: [PendingDeletionAsset]
}

private struct PendingDeletionAsset: Codable {
    enum Kind: String, Codable {
        case payload
        case thumbnail

        var directoryName: String { rawValue == "payload" ? "Payloads" : "Thumbnails" }
    }

    let kind: Kind
    let fileName: String
}

private extension JSONEncoder {
    static var history: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = []
        return encoder
    }
}

private extension JSONDecoder {
    static var history: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

enum ThumbnailGenerator {
    // Source dimensions are inspected without decoding. Only a bounded first-frame thumbnail is requested.
    static let maximumSourcePixels = 24_000_000
    static let maximumSourceDimension = 16_384

    static func makeThumbnail(from representations: [CapturedClipboardRepresentation]) -> Data? {
        let span = PerformanceSpan("thumbnail.generate")
        defer { span.end() }
        for representation in representations where ["public.png", "public.tiff"].contains(representation.typeIdentifier) {
            guard let source = CGImageSourceCreateWithData(representation.data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= maximumSourceDimension, height <= maximumSourceDimension,
                  width <= maximumSourcePixels / height else { continue }
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let rotated = (5...8).contains(orientation)
            let displayWidth = rotated ? height : width
            let displayHeight = rotated ? width : height
            // 320 x 200 points at 2x, preserving alpha and EXIF orientation.
            let scale = min(640 / Double(displayWidth), 400 / Double(displayHeight), 1)
            let maxPixelSize = max(1, Int(ceil(Double(max(width, height)) * scale)))
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { continue }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, nil)
            if CGImageDestinationFinalize(destination) { return output as Data }
        }
        return nil
    }
}
