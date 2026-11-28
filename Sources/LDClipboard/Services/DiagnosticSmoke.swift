import AppKit
import Foundation
import ImageIO
import SwiftUI

/// Explicit diagnostic entry point. All persistence, preferences and pasteboard writes are isolated.
@MainActor
enum DiagnosticSmoke {
    static func run() async throws {
        let start = ContinuousClock.now
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LDClipboard-Smoke-\(UUID())")
        let suite = "LDClipboard-Smoke-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let board = NSPasteboard(name: .init("LDClipboard-Smoke-\(UUID())"))
        defer {
            board.clearContents()
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let history = try await HistoryStore(configuration: .init(rootURL: directory))
        let settings = ClipboardSettings(defaults: defaults)
        let html = Data("<p>Diagnostic &amp; Unicode 😀<br>complete</p>".utf8)
        let text = CapturedClipboardItem(kind: .text,
            preview: .init(title: "Synthetic diagnostic", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
            representations: [.init(typeIdentifier: "public.html", data: html)], fileURLs: [], skippedTypeIdentifiers: [],
            fingerprint: "smoke-html", totalSizeBytes: html.count)
        let entry = try await history.record(text)
        try await history.setPinned(true, for: entry.id)
        try await history.setCustomName("Synthetic name", for: entry.id)
        let service = ClipboardTextService()
        let document = try await history.snapshotTextDocument(for: entry)
        guard case let .text(extracted) = await service.extractText(for: entry, payloads: document.payloads),
              extracted == "Diagnostic & Unicode 😀\ncomplete\n" else { throw Failure.incorrectText }
        _ = try await ClipboardPasteboardService.write(entry, from: history, pasteboard: board)
        guard board.data(forType: .html) == html else { throw Failure.incorrectOriginalPaste }
        _ = try await ClipboardPasteboardService.write(entry, from: history, mode: .plainText, plainText: extracted, pasteboard: board)
        guard board.string(forType: .string) == extracted,
              board.pasteboardItems?.first?.types == [.string] else { throw Failure.incorrectPlainPaste }

        let context = CGContext(data: nil, width: 2000, height: 1000, bitsPerComponent: 8, bytesPerRow: 8000,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.4, green: 0.6, blue: 0.8, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1000))
        let png = NSMutableData()
        let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination),
              ThumbnailGenerator.makeThumbnail(from: [.init(typeIdentifier: "public.png", data: png as Data)]) != nil else {
            throw Failure.incorrectImage
        }
        let corpus = (0..<200).map { index in
            CapturedClipboardItem(kind: .text, preview: .init(title: "Synthetic \(index)", subtitle: nil, textExcerpt: nil, thumbnailFileName: nil),
                                  representations: [.init(typeIdentifier: "public.utf8-plain-text", data: Data(repeating: 120, count: 16384))],
                                  fileURLs: [], skippedTypeIdentifiers: [], fingerprint: "smoke-\(index)", totalSizeBytes: 16384)
        }
        try await history.recordBatch(corpus)
        let controller = ClipboardSearchController(service: service)
        let activity = PresentationActivity()
        let window = NSWindow(contentRect: .init(x: -10000, y: -10000, width: 760, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: ClipboardHistoryView(history: history, settings: settings,
            onUse: { _, _ in .copied }, onOwnClipboardWrite: { _ in }, searchController: controller).environmentObject(activity))
        window.contentView?.layoutSubtreeIfNeeded()
        defer { activity.isActive = false; controller.cancel(); window.contentViewController = nil; window.close() }
        let documents = history.entries.map { history.searchDocument(for: $0) }
        let searchStart = ContinuousClock.now
        let matches = await service.search(documents: documents, query: "complete", kind: nil, pinnedOnly: false)
        guard matches.matchingIDs == [entry.id], !matches.hasIncompleteContent else { throw Failure.incorrectSearch }
        let searchMilliseconds = milliseconds(searchStart)
        try await history.deleteWithUndo(entry.id)
        let restored = try await history.undoLastDeletion()
        guard restored.id == entry.id, restored.customName == "Synthetic name" else { throw Failure.incorrectRestore }
        let reloaded = try await HistoryStore(configuration: .init(rootURL: directory))
        guard reloaded.entries.count == history.entries.count else { throw Failure.incorrectRestore }
        let result: [String: Any] = ["event": "diagnostic_smoke", "milliseconds": milliseconds(start),
                                     "search_ms": searchMilliseconds, "entries": history.entries.count]
        let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(json + Data([10]))
    }

    private static func milliseconds(_ start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now).components
        return Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
    }

    private enum Failure: Error {
        case incorrectText, incorrectOriginalPaste, incorrectPlainPaste, incorrectImage, incorrectSearch, incorrectRestore
    }
}
