import Foundation

enum PasteMode: Equatable, Sendable {
    case original
    case plainText
}

enum ClipboardTextExtraction: Sendable {
    case text(String)
    case notText
    case cancelled
    case unavailable(String)
}

struct ClipboardTextPayload: Sendable {
    let typeIdentifier: String
    let url: URL
    var dataSnapshot: Data? = nil
}

struct ClipboardSearchDocument: Sendable {
    let entry: ClipboardEntry
    let payloads: [ClipboardTextPayload]
}

struct ClipboardSearchResult: Sendable {
    let matchingIDs: [UUID]
    let hasIncompleteContent: Bool
}

actor ClipboardTextService {
    static let shared = ClipboardTextService()

    private struct CacheKey: Hashable {
        let id: UUID
        let fingerprint: String
    }

    private struct CacheValue {
        let text: String
        let byteCount: Int
        var lastAccess: UInt64
    }

    private let cacheBudget: Int
    private var cache: [CacheKey: CacheValue] = [:]
    private var allowedCacheKeys: Set<CacheKey>?
    private var cacheBytes = 0
    private var accessCounter: UInt64 = 0

    init(cacheBudget: Int = 32 * 1024 * 1024) {
        self.cacheBudget = max(0, cacheBudget)
    }

    func extractText(
        for entry: ClipboardEntry,
        payloads: [ClipboardTextPayload],
        allowsCacheEviction: Bool = true
    ) -> ClipboardTextExtraction {
        let span = PerformanceSpan("text.extract")
        defer { span.end() }
        guard !Task.isCancelled else { return .cancelled }
        guard entry.kind == .text || entry.kind == .url else { return .notText }
        let key = CacheKey(id: entry.id, fingerprint: entry.fingerprint)
        if let cached = cachedText(for: key) { return .text(cached) }

        let ordered = orderedTextPayloads(payloads)
        guard !ordered.isEmpty else {
            return .unavailable("No saved text representation is available.")
        }

        var lastError: String?
        for (index, payload) in ordered.enumerated() {
            do {
                let data = try payload.dataSnapshot ?? Data(contentsOf: payload.url, options: .mappedIfSafe)
                try Task.checkCancellation()
                guard let text = try decode(data, typeIdentifier: payload.typeIdentifier) else {
                    lastError = "The saved text representation could not be decoded."
                    continue
                }
                if text.isEmpty, index < ordered.count - 1 {
                    continue
                }
                try Task.checkCancellation()
                cacheText(text, for: key, allowsEviction: allowsCacheEviction)
                return .text(text)
            } catch is CancellationError {
                return .cancelled
            } catch {
                lastError = error.localizedDescription
            }
        }
        return .unavailable(lastError ?? "The saved text is unavailable.")
    }

    func search(
        documents: [ClipboardSearchDocument],
        query: String,
        kind: ClipboardEntryKind?,
        pinnedOnly: Bool
    ) -> ClipboardSearchResult {
        let span = PerformanceSpan("text.search", count: documents.count)
        defer { span.end() }
        guard !Task.isCancelled else { return ClipboardSearchResult(matchingIDs: [], hasIncompleteContent: false) }
        let allowedKeys = Set(documents.map { CacheKey(id: $0.entry.id, fingerprint: $0.entry.fingerprint) })
        invalidateCache(except: allowedKeys)
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else {
            return ClipboardSearchResult(
                matchingIDs: documents.compactMap { document in
                    matchesFilters(document.entry, kind: kind, pinnedOnly: pinnedOnly) ? document.entry.id : nil
                },
                hasIncompleteContent: false
            )
        }

        let contentQuery = ClipboardContentQuery(normalizedQuery)
        var matches: [UUID] = []
        var hasIncompleteContent = false
        for document in documents {
            if Task.isCancelled { break }
            let entry = document.entry
            guard matchesFilters(entry, kind: kind, pinnedOnly: pinnedOnly) else { continue }
            if ClipboardHistoryFilter.metadataMatches(entry, query: normalizedQuery) {
                matches.append(entry.id)
                continue
            }
            guard entry.kind == .text || entry.kind == .url else { continue }
            switch extractText(for: entry, payloads: document.payloads, allowsCacheEviction: false) {
            case let .text(text):
                if contentQuery.matches(text) {
                    matches.append(entry.id)
                }
            case .cancelled:
                return ClipboardSearchResult(matchingIDs: [], hasIncompleteContent: false)
            case .notText:
                break
            case .unavailable:
                hasIncompleteContent = true
            }
        }
        return ClipboardSearchResult(matchingIDs: matches, hasIncompleteContent: hasIncompleteContent)
    }

    func retainCache(forEntries entries: [ClipboardEntry]) {
        guard !Task.isCancelled else { return }
        let keys = Set(entries.map { CacheKey(id: $0.id, fingerprint: $0.fingerprint) })
        invalidateCache(except: keys)
    }

    func cachedText(for entry: ClipboardEntry) -> String? {
        cachedText(for: CacheKey(id: entry.id, fingerprint: entry.fingerprint))
    }

    func purgeCache() {
        cache.removeAll(keepingCapacity: false)
        cacheBytes = 0
    }

    func cachedTextByteCount() -> Int {
        cacheBytes
    }

    private func matchesFilters(_ entry: ClipboardEntry, kind: ClipboardEntryKind?, pinnedOnly: Bool) -> Bool {
        guard !pinnedOnly || entry.isPinned else { return false }
        guard let kind else { return true }
        return entry.kind == kind || (kind == .file && entry.kind == .pdf)
    }

    private func orderedTextPayloads(_ payloads: [ClipboardTextPayload]) -> [ClipboardTextPayload] {
        payloads.filter { ClipboardTextTypes.priority($0.typeIdentifier) != nil }
            .sorted { ClipboardTextTypes.priority($0.typeIdentifier)! < ClipboardTextTypes.priority($1.typeIdentifier)! }
    }

    private func decode(_ data: Data, typeIdentifier: String) throws -> String? {
        switch typeIdentifier {
        case "public.utf8-plain-text", "NSStringPboardType":
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
        case "public.rtf":
            guard let richText = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            ) else { return nil }
            return richText.string
        case "public.html":
            guard let html = String(data: data, encoding: .utf8) else { return nil }
            return try HTMLTextDecoder.decode(html)
        case "public.url", "NSURLPboardType":
            return String(data: data, encoding: .utf8)
        default:
            return nil
        }
    }

    private func cachedText(for key: CacheKey) -> String? {
        guard var value = cache[key] else { return nil }
        accessCounter &+= 1
        value.lastAccess = accessCounter
        cache[key] = value
        return value.text
    }

    private func cacheText(_ text: String, for key: CacheKey, allowsEviction: Bool) {
        let byteCount = text.utf8.count
        guard byteCount <= cacheBudget, allowedCacheKeys?.contains(key) ?? true else { return }
        if let oldValue = cache.removeValue(forKey: key) { cacheBytes -= oldValue.byteCount }
        // Full scans do not evict earlier hits to admit later misses in the same scan.
        guard allowsEviction || cacheBytes + byteCount <= cacheBudget else { return }
        while cacheBytes + byteCount > cacheBudget,
              let leastRecentKey = cache.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key {
            cacheBytes -= cache.removeValue(forKey: leastRecentKey)?.byteCount ?? 0
        }
        accessCounter &+= 1
        cache[key] = CacheValue(text: text, byteCount: byteCount, lastAccess: accessCounter)
        cacheBytes += byteCount
    }

    private func invalidateCache(except keys: Set<CacheKey>) {
        allowedCacheKeys = keys
        for key in Array(cache.keys) where !keys.contains(key) {
            cacheBytes -= cache.removeValue(forKey: key)?.byteCount ?? 0
        }
    }
}

enum ClipboardTextTypes {
    static func priority(_ type: String) -> Int? {
        switch type {
        case "public.utf8-plain-text", "NSStringPboardType": 0
        case "public.rtf": 1
        case "public.html": 2
        case "public.url", "NSURLPboardType": 3
        default: nil
        }
    }
}

private enum HTMLTextDecoder {
    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "nbsp": "\u{00a0}", "ensp": "\u{2002}", "emsp": "\u{2003}",
        "ndash": "–", "mdash": "—", "hellip": "…", "copy": "©", "reg": "®",
        "trade": "™", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "aacute": "á", "Aacute": "Á", "eacute": "é", "Eacute": "É", "iacute": "í", "Iacute": "Í",
        "oacute": "ó", "Oacute": "Ó", "uacute": "ú", "Uacute": "Ú", "ntilde": "ñ", "Ntilde": "Ñ",
        "uuml": "ü", "Uuml": "Ü", "auml": "ä", "Auml": "Ä", "ouml": "ö", "Ouml": "Ö",
        "szlig": "ß", "ccedil": "ç", "Ccedil": "Ç", "agrave": "à", "egrave": "è"
    ]

    static func decode(_ html: String) throws -> String {
        var result = ""
        var index = html.startIndex
        var skippedElement: String?
        var hasUnclosedTag = false
        var steps = 0
        func checkCancellation() throws {
            steps &+= 1
            if steps & 1023 == 0 { try Task.checkCancellation() }
        }

        while index < html.endIndex {
            try checkCancellation()
            var tagClose: String.Index?
            if html[index] == "<", !hasUnclosedTag {
                var cursor = html.index(after: index)
                while cursor < html.endIndex, html[cursor] != ">" {
                    try checkCancellation()
                    cursor = html.index(after: cursor)
                }
                if cursor < html.endIndex { tagClose = cursor } else { hasUnclosedTag = true }
            }
            if let closing = tagClose {
                let tagStart = html.index(after: index)
                let rawTag = String(html[tagStart..<closing]).trimmingCharacters(in: .whitespacesAndNewlines)
                let isClosing = rawTag.hasPrefix("/")
                let tagName = rawTag
                    .drop(while: { $0 == "/" || $0.isWhitespace })
                    .prefix(while: { $0.isLetter || $0.isNumber })
                    .lowercased()
                if let activeSkippedElement = skippedElement {
                    if isClosing && tagName == activeSkippedElement { skippedElement = nil }
                } else if tagName == "script" || tagName == "style" || tagName == "head" {
                    if !isClosing { skippedElement = tagName }
                } else if !isClosing && tagName == "br" {
                    result.append("\n")
                } else if !isClosing && ["p", "div", "li", "tr", "h1", "h2", "h3", "blockquote", "pre"].contains(tagName) {
                    if !result.isEmpty, !result.hasSuffix("\n") { result.append("\n") }
                } else if isClosing && ["p", "div", "li", "tr", "h1", "h2", "h3", "blockquote", "pre"].contains(tagName) {
                    if !result.isEmpty, !result.hasSuffix("\n") { result.append("\n") }
                }
                index = html.index(after: closing)
                continue
            }

            if skippedElement != nil {
                index = html.index(after: index)
                continue
            }

            if html[index] == "&" {
                let entityStart = html.index(after: index)
                var cursor = entityStart
                // A nested ampersand or non-entity character ends this candidate.
                // Each scalar belongs to at most one lookahead, including unknown entities.
                while cursor < html.endIndex,
                      html[cursor].isASCIIEntityCharacter {
                    try checkCancellation()
                    cursor = html.index(after: cursor)
                }
                guard cursor < html.endIndex, html[cursor] == ";" else {
                    result.append(html[index])
                    index = html.index(after: index)
                    continue
                }
                let semicolon = cursor
                let entity = String(html[entityStart..<semicolon])
                if let replacement = decodeEntity(entity) {
                    result.append(replacement)
                    index = html.index(after: semicolon)
                    continue
                }
            }
            result.append(html[index])
            index = html.index(after: index)
        }
        return result
    }

    private static func decodeEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X"),
           let value = UInt32(entity.dropFirst(2), radix: 16), let scalar = UnicodeScalar(value) {
            return String(scalar)
        }
        if entity.hasPrefix("#"),
           let value = UInt32(entity.dropFirst(), radix: 10), let scalar = UnicodeScalar(value) {
            return String(scalar)
        }
        return namedEntities[entity]
    }
}

private extension Character {
    var isASCIIEntityCharacter: Bool {
        unicodeScalars.count == 1 && unicodeScalars.allSatisfy {
            (48...57).contains($0.value) || (65...90).contains($0.value)
                || (97...122).contains($0.value) || $0.value == 35
        }
    }
}

/// Linear matching for entirely ASCII text. Unicode and locale-specific case rules use Foundation.
struct ClipboardContentQuery: Sendable {
    private let query: String
    private let needle: [UInt8]?
    private let failure: [Int]

    init(_ query: String) {
        self.query = query
        let language = Locale.current.languageCode
        guard language != "tr", language != "az", !query.isEmpty, query.utf8.count <= 4096,
              query.utf8.allSatisfy({ $0 < 128 }) else {
            needle = nil
            failure = []
            return
        }
        let bytes = query.utf8.map(Self.fold)
        needle = bytes
        var table = Array(repeating: 0, count: bytes.count)
        var matched = 0
        for index in bytes.indices.dropFirst() {
            while matched > 0, bytes[index] != bytes[matched] { matched = table[matched - 1] }
            if bytes[index] == bytes[matched] { matched += 1 }
            table[index] = matched
        }
        failure = table
    }

    func matches(_ text: String) -> Bool {
        if let needle {
            let result: Bool?? = text.utf8.withContiguousStorageIfAvailable { bytes -> Bool? in
                guard bytes.allSatisfy({ $0 < 128 }) else { return nil }
                var matched = 0
                for byte in bytes {
                    let folded = Self.fold(byte)
                    while matched > 0, folded != needle[matched] { matched = failure[matched - 1] }
                    if folded == needle[matched] { matched += 1 }
                    if matched == needle.count { return true }
                }
                return false
            }
            if let available = result, let match = available { return match }
        }
        return text.localizedCaseInsensitiveContains(query)
    }

    private static func fold(_ byte: UInt8) -> UInt8 { (65...90).contains(byte) ? byte + 32 : byte }
}
