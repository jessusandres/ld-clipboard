import Combine
import Foundation

@MainActor
final class ClipboardSearchController: ObservableObject {
    @Published private(set) var matchingIDs: [UUID] = []
    @Published private(set) var filteredEntries: [ClipboardEntry] = []
    @Published private(set) var isSearching = false
    @Published private(set) var hasIncompleteContent = false

    private let service: ClipboardTextService
    private var searchTask: Task<Void, Never>?
    private var generation = 0
    private var latestEntries: [ClipboardEntry] = []
    private var previousEntries: [ClipboardEntry] = []
    private var previousQuery: String?
    private var previousKind: ClipboardEntryKind?
    private var previousPinnedOnly = false

    init(service: ClipboardTextService = .shared) { self.service = service }

    func update(entries: [ClipboardEntry], history: HistoryStore, query: String,
                kind: ClipboardEntryKind?, pinnedOnly: Bool) {
        latestEntries = entries
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchableEntries = entries.map { entry in
            var entry = entry
            entry.pasteCount = 0
            entry.lastPastedAt = nil
            for index in entry.files.indices { entry.files[index].isAvailable = false }
            return entry
        }
        if previousQuery == normalizedQuery, previousKind == kind, previousPinnedOnly == pinnedOnly,
           previousEntries == searchableEntries {
            materialize(matchingIDs)
            return
        }
        previousQuery = normalizedQuery
        previousKind = kind
        previousPinnedOnly = pinnedOnly
        previousEntries = searchableEntries
        searchTask?.cancel()
        generation += 1
        let requestGeneration = generation
        hasIncompleteContent = false
        if normalizedQuery.isEmpty {
            let ids = ClipboardHistoryFilter.entries(entries, matching: "", kind: kind, pinnedOnly: pinnedOnly).map(\.id)
            isSearching = false
            materialize(ids)
            matchingIDs = ids
            searchTask = nil
            return
        }

        matchingIDs = []
        filteredEntries = []
        isSearching = true
        let service = self.service
        searchTask = Task { [weak self, weak history] in
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            guard !Task.isCancelled, let history else { return }
            // The captured catalog is coherent with the publication that requested this search.
            let documents = entries.map { history.searchDocument(for: $0) }
            let result = await service.search(documents: documents, query: normalizedQuery, kind: kind, pinnedOnly: pinnedOnly)
            guard !Task.isCancelled, let self, self.generation == requestGeneration else { return }
            self.hasIncompleteContent = result.hasIncompleteContent
            self.isSearching = false
            self.materialize(result.matchingIDs)
            self.matchingIDs = result.matchingIDs
            self.searchTask = nil
        }
    }

    func cancel() {
        generation += 1
        searchTask?.cancel()
        searchTask = nil
        previousQuery = nil
        isSearching = false
        latestEntries = []
        previousEntries = []
        filteredEntries = []
        matchingIDs = []
    }

    private func materialize(_ ids: [UUID]) {
        let matching = Set(ids)
        filteredEntries = latestEntries.filter { matching.contains($0.id) }
    }
}
