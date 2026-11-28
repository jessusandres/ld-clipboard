import Foundation
import XCTest
@testable import LDClipboard

final class ClipboardTextServiceTests: XCTestCase {
    func testPlainTextExtractionPreservesFullUnicodeAndLineBreaks() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = String(repeating: "early text ", count: 30) + "\n最後の行 😀"
        let payload = try makePayload("plain.txt", type: "public.utf8-plain-text", text: text, in: directory)
        let entry = makeEntry(kind: .text, title: "Long note", payload: payload)

        let result = await ClipboardTextService(cacheBudget: 0).extractText(for: entry, payloads: [payload])
        guard case let .text(extracted) = result else {
            return XCTFail("Expected text, got \(result)")
        }
        XCTAssertEqual(extracted, text)
    }

    func testRTFHTMLAndURLRepresentationsDecodeToText() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let rtf = try makePayload(
            "rich.rtf",
            type: "public.rtf",
            text: #"{\rtf1\ansi Caf\'e9 {\b bold}\par final line}"#,
            in: directory
        )
        let html = try makePayload(
            "page.html",
            type: "public.html",
            text: "<html><head><title>ignored</title></head><body><p>Caf&eacute; <b>hello</b><br>world &amp; friends</p></body></html>",
            in: directory
        )
        let url = try makePayload("link.url", type: "public.url", text: "https://example.com/path", in: directory)
        let service = ClipboardTextService(cacheBudget: 0)

        guard case let .text(rtfText) = await service.extractText(for: makeEntry(kind: .text, title: "Rich", payload: rtf), payloads: [rtf]) else {
            return XCTFail("Expected RTF text")
        }
        guard case let .text(htmlText) = await service.extractText(for: makeEntry(kind: .text, title: "HTML", payload: html), payloads: [html]) else {
            return XCTFail("Expected HTML text")
        }
        guard case let .text(urlText) = await service.extractText(for: makeEntry(kind: .url, title: "Link", payload: url), payloads: [url]) else {
            return XCTFail("Expected URL text")
        }

        XCTAssertTrue(rtfText.contains("Café"))
        XCTAssertTrue(rtfText.contains("bold"))
        XCTAssertTrue(rtfText.contains("final line"))
        XCTAssertFalse(rtfText.contains("\\rtf"))
        XCTAssertTrue(htmlText.contains("Café hello\nworld & friends"))
        XCTAssertFalse(htmlText.contains("<b>"))
        XCTAssertFalse(htmlText.contains("ignored"))
        XCTAssertEqual(urlText, "https://example.com/path")
    }

    func testHTMLExtractionPreservesConsecutiveLineBreaks() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let html = try makePayload(
            "lines.html",
            type: "public.html",
            text: "<p>first<br><br>third</p>",
            in: directory
        )
        let entry = makeEntry(kind: .text, title: "Lines", payload: html)

        let result = await ClipboardTextService(cacheBudget: 0).extractText(for: entry, payloads: [html])

        guard case let .text(text) = result else { return XCTFail("Expected HTML text") }
        XCTAssertTrue(text.contains("first\n\nthird"))
    }

    func testSearchFindsContentAfterPreviewAndAppliesPinnedAndTypeFilters() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let longText = String(repeating: "ordinary words ", count: 30) + "Needle near the very end 🚀"
        let payload = try makePayload("long.txt", type: "public.utf8-plain-text", text: longText, in: directory)
        let pinned = makeEntry(kind: .text, title: "Long note", payload: payload, pinned: true)
        let unpinned = makeEntry(kind: .text, title: "Another note", payload: payload)
        let pdf = makeEntry(kind: .pdf, title: "Needle PDF", payload: nil)
        let documents = [
            ClipboardSearchDocument(entry: pinned, payloads: [payload]),
            ClipboardSearchDocument(entry: unpinned, payloads: [payload]),
            ClipboardSearchDocument(entry: pdf, payloads: [])
        ]

        let result = await ClipboardTextService().search(
            documents: documents,
            query: "NEEDLE NEAR THE VERY END",
            kind: .text,
            pinnedOnly: true
        )

        XCTAssertEqual(result.matchingIDs, [pinned.id])
        XCTAssertFalse(result.hasIncompleteContent)
    }

    func testEmptyQueryDoesNotReadPayloadsAndMissingPayloadKeepsMetadataSearch() async throws {
        let missing = ClipboardTextPayload(
            typeIdentifier: "public.utf8-plain-text",
            url: URL(fileURLWithPath: "/path/that/does/not/exist")
        )
        let entry = makeEntry(kind: .text, title: "Invoice 482", payload: missing)
        let document = ClipboardSearchDocument(entry: entry, payloads: [missing])
        let service = ClipboardTextService()

        let empty = await service.search(documents: [document], query: "", kind: nil, pinnedOnly: false)
        let metadata = await service.search(documents: [document], query: "invoice", kind: nil, pinnedOnly: false)
        let content = await service.search(documents: [document], query: "not in metadata", kind: nil, pinnedOnly: false)

        XCTAssertEqual(empty.matchingIDs, [entry.id])
        XCTAssertFalse(empty.hasIncompleteContent)
        XCTAssertEqual(metadata.matchingIDs, [entry.id])
        XCTAssertFalse(metadata.hasIncompleteContent)
        XCTAssertTrue(content.matchingIDs.isEmpty)
        XCTAssertTrue(content.hasIncompleteContent)
    }

    func testEvictedTextIsReadAgainAndRemainsSearchable() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstPayload = try makePayload("first.txt", type: "public.utf8-plain-text", text: "alpha one", in: directory)
        let secondPayload = try makePayload("second.txt", type: "public.utf8-plain-text", text: "omega two", in: directory)
        let first = makeEntry(kind: .text, title: "First", payload: firstPayload)
        let second = makeEntry(kind: .text, title: "Second", payload: secondPayload)
        let documents = [
            ClipboardSearchDocument(entry: first, payloads: [firstPayload]),
            ClipboardSearchDocument(entry: second, payloads: [secondPayload])
        ]
        let service = ClipboardTextService(cacheBudget: 12)

        let firstSearch = await service.search(documents: documents, query: "alpha", kind: nil, pinnedOnly: false)
        let secondSearch = await service.search(documents: documents, query: "omega", kind: nil, pinnedOnly: false)
        let repeatedSearch = await service.search(documents: documents, query: "alpha", kind: nil, pinnedOnly: false)

        XCTAssertEqual(firstSearch.matchingIDs, [first.id])
        XCTAssertEqual(secondSearch.matchingIDs, [second.id])
        XCTAssertEqual(repeatedSearch.matchingIDs, [first.id])
    }

    func testImagesAreNeverExtractedAsText() async {
        let image = makeEntry(kind: .image, title: "Photo", payload: nil)
        let result = await ClipboardTextService().extractText(for: image, payloads: [])
        guard case .notText = result else { return XCTFail("An image must not become plain text.") }
    }

    @MainActor
    func testSearchControllerPublishesOnlyTheLatestQuery() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = try await HistoryStore(configuration: .init(rootURL: directory))
        var ids: [UUID] = []
        for (index, text) in ["older query marker", "current query marker"].enumerated() {
            let entry = try await history.record(CapturedClipboardItem(
                kind: .text,
                preview: ClipboardPreview(title: "Entry \(index)", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
                representations: [.init(typeIdentifier: "public.utf8-plain-text", data: Data(text.utf8))],
                fileURLs: [],
                skippedTypeIdentifiers: [],
                fingerprint: "query-race-\(index)",
                totalSizeBytes: text.utf8.count
            ))
            ids.append(entry.id)
        }
        let controller = ClipboardSearchController()

        controller.update(entries: history.entries, history: history, query: "older query", kind: nil, pinnedOnly: false)
        controller.update(entries: history.entries, history: history, query: "current query", kind: nil, pinnedOnly: false)
        try await Task.sleep(nanoseconds: 400_000_000)

        XCTAssertEqual(controller.matchingIDs, [ids[1]])
        XCTAssertFalse(controller.isSearching)
        controller.cancel()
    }

    @MainActor
    func testPastePreparationUsesSnapshotIfHistoryIsDeletedDuringTextExtraction() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = try await HistoryStore(configuration: .init(rootURL: directory))
        let text = "This content remains available to the in-flight paste."
        let entry = try await history.record(CapturedClipboardItem(
            kind: .text,
            preview: ClipboardPreview(title: "Snapshot", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
            representations: [.init(typeIdentifier: "public.utf8-plain-text", data: Data(text.utf8))],
            fileURLs: [],
            skippedTypeIdentifiers: [],
            fingerprint: "paste-snapshot",
            totalSizeBytes: text.utf8.count
        ))
        let snapshot = try await history.snapshotTextDocument(for: entry)
        try await history.deleteWithUndo(entry.id)

        let result = await ClipboardTextService(cacheBudget: 0).extractText(for: entry, payloads: snapshot.payloads)

        guard case let .text(extracted) = result else { return XCTFail("Expected the deletion-safe paste snapshot to remain readable.") }
        XCTAssertEqual(extracted, text)
        XCTAssertNil(history.entries.first { $0.id == entry.id })
        XCTAssertNotNil(history.pendingDeletion)
    }

    func testSearchColdAndWarmLatencyForRepresentativeHistories() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let typicalText = String(repeating: "ordinary copied words ", count: 48)
        let typicalPayload = try makePayload("typical.txt", type: "public.utf8-plain-text", text: typicalText, in: directory)
        let largeText = String(repeating: "x", count: 15 * 1024 * 1024 - 32) + "needle after limit"
        let largePayload = try makePayload("large.txt", type: "public.utf8-plain-text", text: largeText, in: directory)

        for count in [200, 2_000] {
            let typicalDocuments = (0..<count).map { index in
                ClipboardSearchDocument(
                    entry: makeEntry(kind: .text, title: "Entry \(index)", payload: typicalPayload),
                    payloads: [typicalPayload]
                )
            }
            let largeDocument = ClipboardSearchDocument(
                entry: makeEntry(kind: .text, title: "Near-limit item", payload: largePayload),
                payloads: [largePayload]
            )
            let documents = typicalDocuments + [largeDocument]
            let service = ClipboardTextService()

            let coldStart = Date.now
            let coldResult = await service.search(
                documents: documents,
                query: "needle after limit",
                kind: nil,
                pinnedOnly: false
            )
            let coldMilliseconds = Date.now.timeIntervalSince(coldStart) * 1_000

            let warmStart = Date.now
            let warmResult = await service.search(
                documents: documents,
                query: "needle after limit",
                kind: nil,
                pinnedOnly: false
            )
            let warmMilliseconds = Date.now.timeIntervalSince(warmStart) * 1_000
            let trackedCacheBytes = await service.cachedTextByteCount()

            XCTAssertEqual(coldResult.matchingIDs, [largeDocument.entry.id])
            XCTAssertEqual(warmResult.matchingIDs, [largeDocument.entry.id])
            print("SEARCH_BENCHMARK entries=\(count + 1) bytes_per_typical=\(typicalText.utf8.count) bytes_near_limit=\(largeText.utf8.count) cold_ms=\(Int(coldMilliseconds)) warm_ms=\(Int(warmMilliseconds)) cached_text_bytes=\(trackedCacheBytes)")
        }
    }

    func testHTMLDelimiterScalingBenchmark() async throws {
        let service = ClipboardTextService(cacheBudget: 0)
        for delimiter in ["<", "&"] {
            for count in [1_000, 2_000, 4_000] {
                let text = String(repeating: delimiter, count: count)
                let payload = ClipboardTextPayload(typeIdentifier: "public.html", url: URL(fileURLWithPath: "/unused"), dataSnapshot: Data(text.utf8))
                let entry = makeEntry(kind: .text, title: "Synthetic", payload: payload)
                var samples: [Double] = []
                for _ in 0..<30 {
                    let start = ContinuousClock.now
                    let result = await service.extractText(for: entry, payloads: [payload])
                    let elapsed = start.duration(to: .now)
                    samples.append(Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15)
                    guard case let .text(decoded) = result else { return XCTFail("Expected complete malformed HTML") }
                    XCTAssertEqual(decoded, text)
                }
                samples.sort()
                print("HTML_BENCHMARK delimiter=\(delimiter) n=\(count) runs=30 p50_ms=\(samples[14]) p95_ms=\(samples[28]) min_ms=\(samples[0]) max_ms=\(samples[29])")
            }
        }
    }

    func testHTMLUnknownEntitiesUnicodeAndSkippedElements() async throws {
        let html = "<head>secret</head><style>ignore</style><script>hidden</script><p>😀 &unknown; &&amp; &#x1F680; &#00065;<br><br>é</p>tail<"
        let payload = ClipboardTextPayload(typeIdentifier: "public.html", url: URL(fileURLWithPath: "/unused"), dataSnapshot: Data(html.utf8))
        let result = await ClipboardTextService().extractText(for: makeEntry(kind: .text, title: "HTML", payload: payload), payloads: [payload])
        guard case let .text(text) = result else { return XCTFail("Expected decoded HTML") }
        XCTAssertEqual(text, "😀 &unknown; && 🚀 A\n\né\ntail<")
    }

    func testCancellationInsideLargeHTMLDoesNotCachePartialTextOrBlockNextExtraction() async throws {
        let service = ClipboardTextService()
        let payload = ClipboardTextPayload(typeIdentifier: "public.html", url: URL(fileURLWithPath: "/unused"), dataSnapshot: Data(repeating: 60, count: 16 * 1024 * 1024))
        let entry = makeEntry(kind: .text, title: "Large HTML", payload: payload)
        let task = Task.detached { await service.extractText(for: entry, payloads: [payload]) }
        try await Task.sleep(nanoseconds: 2_000_000)
        task.cancel()
        let result = await task.value
        guard case .cancelled = result else { return XCTFail("Expected cancellation during HTML processing") }
        let bytes = await service.cachedTextByteCount()
        XCTAssertEqual(bytes, 0)
        let plain = ClipboardTextPayload(typeIdentifier: "public.utf8-plain-text", url: URL(fileURLWithPath: "/unused"), dataSnapshot: Data("ready".utf8))
        let next = await service.extractText(for: makeEntry(kind: .text, title: "Plain", payload: plain), payloads: [plain])
        guard case .text("ready") = next else { return XCTFail("Next extraction must proceed") }
    }

    func testSearchLargerThanCachePreservesEarlierCachedDocumentsAndPurgeReleasesText() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = ClipboardTextService(cacheBudget: 12)
        let payloads = try (0..<3).map { try makePayload("\($0).txt", type: "public.utf8-plain-text", text: "text \($0)", in: directory) }
        let documents = payloads.map { ClipboardSearchDocument(entry: makeEntry(kind: .text, title: "Note", payload: $0), payloads: [$0]) }
        _ = await service.search(documents: documents, query: "no match", kind: nil, pinnedOnly: false)
        for payload in payloads.prefix(2) { try FileManager.default.removeItem(at: payload.url) }
        let next = await service.search(documents: documents, query: "no match", kind: nil, pinnedOnly: false)
        XCTAssertFalse(next.hasIncompleteContent)
        await service.purgeCache()
        let bytes = await service.cachedTextByteCount()
        XCTAssertEqual(bytes, 0)
    }

    @MainActor
    func testPasteStatisticsDoNotRestartSearchAndPublishedSnapshotIsUsed() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = try await HistoryStore(configuration: .init(rootURL: directory))
        let entry = makeEntry(kind: .text, title: "needle", payload: nil)
        let controller = ClipboardSearchController(service: ClipboardTextService())
        // This entry is supplied by a publication and intentionally absent from history.entries.
        controller.update(entries: [entry], history: history, query: "needle", kind: nil, pinnedOnly: false)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(controller.matchingIDs, [entry.id])
        var pasted = entry
        pasted.recordPaste()
        controller.update(entries: [pasted], history: history, query: "needle", kind: nil, pinnedOnly: false)
        XCTAssertFalse(controller.isSearching)
        XCTAssertEqual(controller.filteredEntries.first?.pasteCount, 1)
        controller.cancel()
        XCTAssertTrue(controller.filteredEntries.isEmpty)
    }

    func testCompiledContentQueryPreservesFoundationUnicodeAndASCIISemantics() {
        let texts = ["ABC def", "prefix\0AbC suffix", "Café Straße İı K", "e\u{0301}", "👨‍👩‍👧‍👦 😀", "", String(repeating: "a", count: 100_000) + "b"]
        let queries = ["abc", "DEF", "\0a", "SS", "k", "i", "é", "e", "😀", "", "missing", String(repeating: "a", count: 1_000) + "b"]
        for text in texts {
            for query in queries {
                XCTAssertEqual(ClipboardContentQuery(query).matches(text), text.localizedCaseInsensitiveContains(query))
            }
        }
    }

    private func makeEntry(
        kind: ClipboardEntryKind,
        title: String,
        payload: ClipboardTextPayload?,
        pinned: Bool = false
    ) -> ClipboardEntry {
        let representation = payload.map {
            ClipboardRepresentation(
                id: UUID(),
                typeIdentifier: $0.typeIdentifier,
                payloadFileName: $0.url.lastPathComponent,
                byteCount: 0
            )
        }
        return ClipboardEntry(
            id: UUID(),
            capturedAt: .now,
            lastPastedAt: nil,
            pasteCount: 0,
            isPinned: pinned,
            kind: kind,
            preview: ClipboardPreview(title: title, subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
            source: nil,
            representations: representation.map { [$0] } ?? [],
            files: [],
            skippedTypeIdentifiers: [],
            fingerprint: UUID().uuidString,
            totalSizeBytes: 0
        )
    }

    private func makePayload(
        _ fileName: String,
        type: String,
        text: String,
        in directory: URL
    ) throws -> ClipboardTextPayload {
        let url = directory.appendingPathComponent(fileName)
        try Data(text.utf8).write(to: url)
        return ClipboardTextPayload(typeIdentifier: type, url: url)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
