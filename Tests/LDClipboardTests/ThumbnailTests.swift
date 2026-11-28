import AppKit
import ImageIO
import XCTest

@testable import LDClipboard

final class ThumbnailTests: XCTestCase {
    func testDownsamplingPreservesProportionAndTransparency() throws {
        let source = try imageData(width: 4_000, height: 2_000)
        let data = try XCTUnwrap(
            ThumbnailGenerator.makeThumbnail(from: [.init(typeIdentifier: "public.png", data: source)]))
        let image = try decode(data)
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 320)
        XCTAssertTrue(
            [CGImageAlphaInfo.premultipliedLast, .premultipliedFirst, .first, .last].contains(
                image.alphaInfo))
    }

    func testSmallImageIsNotUpscaledAndCorruptPreferredImageFallsBack() throws {
        let data = try XCTUnwrap(
            ThumbnailGenerator.makeThumbnail(from: [
                .init(typeIdentifier: "public.png", data: Data([1, 2, 3])),
                .init(
                    typeIdentifier: "public.tiff",
                    data: try imageData(width: 40, height: 20, type: "public.tiff")),
            ]))
        let image = try decode(data)
        XCTAssertEqual(image.width, 40)
        XCTAssertEqual(image.height, 20)
    }

    func testOrientationIsAppliedBeforeSizing() throws {
        let data = try imageData(width: 800, height: 400, type: "public.tiff", orientation: 6)
        let result = try XCTUnwrap(
            ThumbnailGenerator.makeThumbnail(from: [.init(typeIdentifier: "public.tiff", data: data)]))
        let image = try decode(result)
        XCTAssertEqual(image.width, 200)
        XCTAssertEqual(image.height, 400)
    }

    func testCacheUsesDecodedCostAndPurgesDeletedArtifacts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("thumbnail.png")
        try imageData(width: 40, height: 20).write(to: url)
        let cache = ThumbnailCache(budget: 10_000)
        let initial = await cache.image(at: url)
        XCTAssertNotNil(initial)
        let cost = await cache.cachedByteCount()
        XCTAssertGreaterThanOrEqual(cost, 40 * 20 * 4)
        XCTAssertLessThanOrEqual(cost, 10_000)
        try FileManager.default.removeItem(at: url)
        let cached = await cache.image(at: url)
        XCTAssertNotNil(cached)
        await cache.retain(urls: [])
        let cleared = await cache.cachedByteCount()
        XCTAssertEqual(cleared, 0)
        let missing = await cache.image(at: url)
        XCTAssertNil(missing)
    }

    private func imageData(width: Int, height: Int, type: String = "public.png", orientation: Int = 1)
        throws -> Data
    {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.3, blue: 0.1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(
            destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }
}
