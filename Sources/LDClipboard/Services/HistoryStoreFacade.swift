import Combine
import Foundation

private struct HistorySnapshot: Sendable {
    let revision: UInt64
    let entries: [ClipboardEntry]
    let pendingDeletion: PendingClipboardDeletion?
    let maintenanceError: String?
}

/// The storage instance never leaves this queue. Every transaction, read and deletion is serial.
private final class HistoryStorageExecutor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.asger.ldclipboard.storage", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var storage: HistoryStorage?
    private var revision: UInt64 = 0

    func load(configuration: HistoryStorageConfiguration) async throws -> HistorySnapshot {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let span = PerformanceSpan("catalog.load")
                    defer { span.end() }
                    let storage = try HistoryStorage(configuration: configuration)
                    self.storage = storage
                    continuation.resume(returning: self.snapshot(storage))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func run<T: Sendable>(
        at date: Date, _ operation: @escaping @Sendable (HistoryStorage) throws -> T
    ) async -> (Result<T, Error>, HistorySnapshot) {
        await withCheckedContinuation { continuation in
            queue.async {
                let storage = self.storage!
                storage.setOperationDate(date)
                let result = Result { try operation(storage) }
                continuation.resume(returning: (result, self.snapshot(storage)))
            }
        }
    }

    private func snapshot(_ storage: HistoryStorage) -> HistorySnapshot {
        revision &+= 1
        return HistorySnapshot(
            revision: revision, entries: storage.entries,
            pendingDeletion: storage.pendingDeletion, maintenanceError: storage.maintenanceError)
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [ClipboardEntry] = []
    @Published private(set) var pendingDeletion: PendingClipboardDeletion?
    @Published private(set) var maintenanceError: String?

    private let executor = HistoryStorageExecutor()
    private let rootURL: URL
    private let now: () -> Date
    private let scheduler: CapturePauseScheduling
    private var expiryTask: CapturePauseScheduledTask?
    private var revision: UInt64 = 0
    private var cacheMaintenanceTask: Task<Void, Never>?

    init(
        configuration: HistoryStorageConfiguration = .production,
        now: @escaping () -> Date = { .now },
        scheduler: CapturePauseScheduling = RunLoopCapturePauseScheduler()
    ) async throws {
        rootURL = configuration.rootURL
        self.now = now
        self.scheduler = scheduler
        apply(try await executor.load(configuration: configuration))
    }

    @discardableResult
    func record(
        _ captured: CapturedClipboardItem, source: ClipboardSource? = nil, capturedAt: Date = .now
    ) async throws -> ClipboardEntry {
        try await perform { try $0.record(captured, source: source, capturedAt: capturedAt) }
    }

    func recordSnapshots(
        _ snapshots: [ClipboardCaptureSnapshot], source: ClipboardSource?, capturedAt: Date
    ) async throws {
        try await perform { storage in
            try storage.recordBatch(
                snapshots.map(ClipboardCapture.prepare), source: source, capturedAt: capturedAt)
        }
    }

    func recordBatch(
        _ captures: [CapturedClipboardItem], source: ClipboardSource? = nil, capturedAt: Date = .now
    ) async throws {
        try await perform { try $0.recordBatch(captures, source: source, capturedAt: capturedAt) }
    }

    func metrics() async throws -> HistoryStorageMetrics { try await perform { $0.metrics } }

    func flush() async { try? await perform { _ in () } }

    func recordPaste(for id: UUID, at date: Date = .now) async throws {
        try await perform { try $0.recordPaste(for: id, at: date) }
    }

    func setPinned(_ pinned: Bool, for id: UUID) async throws {
        try await perform { try $0.setPinned(pinned, for: id) }
    }

    func setCustomName(_ name: String?, for id: UUID) async throws {
        try await perform { try $0.setCustomName(name, for: id) }
    }

    func delete(_ id: UUID) async throws { try await deleteWithUndo(id) }
    func deleteWithUndo(_ id: UUID) async throws {
        try await perform { try $0.deleteWithUndo(id) }
    }

    @discardableResult
    func undoLastDeletion() async throws -> ClipboardEntry {
        try await perform { try $0.undoLastDeletion() }
    }

    func finalizePendingDeletion() async throws {
        try await perform { try $0.finalizePendingDeletion() }
    }

    func clearHistory(keepingPinned: Bool = true) async throws {
        try await perform { try $0.clearHistory(keepingPinned: keepingPinned) }
        await ClipboardTextService.shared.purgeCache()
        await ThumbnailCache.shared.purge()
    }

    func refreshFileAvailability() async throws {
        try await perform { try $0.refreshFileAvailability() }
    }

    func updateLimits(entryCount: Int, storageBytes: Int) async throws {
        try await perform { try $0.updateLimits(entryCount: entryCount, storageBytes: storageBytes) }
    }

    func data(for representation: ClipboardRepresentation) async throws -> Data {
        try await perform { try $0.data(for: representation) }
    }

    func snapshotTextDocument(for entry: ClipboardEntry) async throws -> ClipboardSearchDocument {
        try await perform { try $0.snapshotTextDocument(for: entry) }
    }

    func snapshotRepresentations(for entry: ClipboardEntry) async throws
        -> [CapturedClipboardRepresentation]
    {
        try await perform { try $0.snapshotRepresentations(for: entry) }
    }

    func searchDocument(for entry: ClipboardEntry) -> ClipboardSearchDocument {
        ClipboardSearchDocument(
            entry: entry,
            payloads: entry.representations
                .filter { ClipboardTextTypes.priority($0.typeIdentifier) != nil }
                .map {
                    ClipboardTextPayload(
                        typeIdentifier: $0.typeIdentifier,
                        url: rootURL.appendingPathComponent("Payloads").appendingPathComponent(
                            $0.payloadFileName))
                })
    }

    func thumbnailURL(for entry: ClipboardEntry) -> URL? {
        entry.preview.thumbnailFileName.map {
            rootURL.appendingPathComponent("Thumbnails").appendingPathComponent($0)
        }
    }

    private func perform<T: Sendable>(_ operation: @escaping @Sendable (HistoryStorage) throws -> T)
        async throws -> T
    {
        let (result, snapshot) = await executor.run(at: now(), operation)
        apply(snapshot)
        return try result.get()
    }

    private func apply(_ snapshot: HistorySnapshot) {
        guard snapshot.revision > revision else { return }
        revision = snapshot.revision
        if entries != snapshot.entries {
            let oldContent = entries.map { ($0.id, $0.fingerprint, $0.preview.thumbnailFileName) }
            let newContent = snapshot.entries.map {
                ($0.id, $0.fingerprint, $0.preview.thumbnailFileName)
            }
            let changedContent = !oldContent.elementsEqual(newContent, by: { $0 == $1 })
            entries = snapshot.entries
            if changedContent {
                let retainedEntries = entries
                let urls = Set(entries.compactMap { thumbnailURL(for: $0) })
                cacheMaintenanceTask?.cancel()
                cacheMaintenanceTask = Task {
                    guard !Task.isCancelled else { return }
                    await ClipboardTextService.shared.retainCache(forEntries: retainedEntries)
                    guard !Task.isCancelled else { return }
                    await ThumbnailCache.shared.retain(urls: urls)
                }
            }
        }
        maintenanceError = snapshot.maintenanceError
        if pendingDeletion != snapshot.pendingDeletion {
            pendingDeletion = snapshot.pendingDeletion
            expiryTask?.cancel()
            expiryTask = nil
            if let pending = pendingDeletion {
                scheduleExpiry(pending, delay: max(0, pending.expiresAt.timeIntervalSince(now())))
            }
        }
    }

    private func scheduleExpiry(_ pending: PendingClipboardDeletion, delay: TimeInterval) {
        expiryTask = scheduler.schedule(after: delay) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.pendingDeletion?.token == pending.token else { return }
                // Check the token again on the serial worker, after earlier queued mutations.
                do {
                    try await self.perform { storage in
                        guard storage.pendingDeletion?.token == pending.token else { return }
                        try storage.finalizePendingDeletion()
                    }
                } catch {
                    guard self.pendingDeletion?.token == pending.token else { return }
                    self.maintenanceError = error.localizedDescription
                    self.scheduleExpiry(pending, delay: 1)
                }
            }
        }
    }
}
