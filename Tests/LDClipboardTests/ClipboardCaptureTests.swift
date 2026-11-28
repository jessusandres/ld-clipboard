import AppKit
import XCTest
@testable import LDClipboard

final class ClipboardCaptureTests: XCTestCase {
    func testClassifierPrefersFilesOverOtherRepresentations() {
        let kind = ClipboardCapture.classify(
            typeIdentifiers: [
                NSPasteboard.PasteboardType.string.rawValue,
                NSPasteboard.PasteboardType.fileURL.rawValue
            ],
            fileURLs: [URL(fileURLWithPath: "/tmp/example.pdf")]
        )

        XCTAssertEqual(kind, .file)
    }

    func testClassifierRecognizesImages() {
        XCTAssertEqual(
            ClipboardCapture.classify(typeIdentifiers: [NSPasteboard.PasteboardType.png.rawValue]),
            .image
        )
    }
    @MainActor
    func testGlobalCaptureBudgetPreservesOrderAndReportsOmissions() throws {
        let board = NSPasteboard(name: .init("CaptureBudget-\(UUID())"))
        defer { board.releaseGlobally() }
        let items = (0..<20).map { index in
            let item = NSPasteboardItem()
            item.setData(Data(repeating: UInt8(index), count: 4), forType: .string)
            item.setData(Data(repeating: 9, count: 4), forType: .html)
            return item
        }
        board.writeObjects(items)
        let policy = ClipboardCapturePolicy(maximumRepresentationBytes: 4, maximumItemBytes: 8, maximumEventBytes: 20)
        let batch = ClipboardCapture.read(from: board, policy: policy)
        XCTAssertEqual(batch.totalSizeBytes, 20)
        XCTAssertEqual(batch.items.count, 3)
        XCTAssertEqual(batch.omittedItems, 17)
        XCTAssertEqual(batch.omittedRepresentations, 35)
        XCTAssertEqual(batch.items.map { $0.representations.first?.data.first }, [0, 1, 2])
        XCTAssertEqual(batch.items.last?.skippedTypeIdentifiers, [NSPasteboard.PasteboardType.html.rawValue])
    }

    @MainActor
    func testRepresentationLimitKeepsUsefulFallback() throws {
        let item = NSPasteboardItem()
        item.setData(Data(repeating: 0, count: 17), forType: .rtf)
        item.setString("ok", forType: .string)
        let result = try XCTUnwrap(ClipboardCapture.capture(item: item, policy: .init(maximumRepresentationBytes: 16)))
        XCTAssertEqual(result.totalSizeBytes, 2)
        XCTAssertEqual(result.skippedTypeIdentifiers, [NSPasteboard.PasteboardType.rtf.rawValue])
        XCTAssertEqual(result.preview.title, "ok")
    }

    @MainActor
    func testExhaustedItemBudgetDoesNotAskProviderForMoreData() throws {
        let item = NSPasteboardItem()
        item.setString("ok", forType: .string)
        let provider = CountingPasteboardProvider()
        item.setDataProvider(provider, forTypes: [.png])
        let captured = try XCTUnwrap(ClipboardCapture.capture(item: item, policy: .init(maximumItemBytes: 2)))
        XCTAssertEqual(provider.requests, 0)
        XCTAssertEqual(captured.skippedTypeIdentifiers, [NSPasteboard.PasteboardType.png.rawValue])
    }

    @MainActor
    func testRejectedDataConsumesReadBudgetBeforeRequestingAnotherFormat() {
        let item = NSPasteboardItem()
        item.setData(Data(repeating: 0, count: 5), forType: .rtf)
        let provider = CountingPasteboardProvider()
        item.setDataProvider(provider, forTypes: [.png])
        let captured = ClipboardCapture.capture(item: item, policy: .init(maximumRepresentationBytes: 4, maximumItemBytes: 4, maximumEventBytes: 4))
        XCTAssertNil(captured)
        XCTAssertEqual(provider.requests, 0)
    }

}

private final class CountingPasteboardProvider: NSObject, NSPasteboardItemDataProvider {
    private(set) var requests = 0
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        requests += 1
        item.setData(Data(repeating: 0, count: 10), forType: type)
    }
}
