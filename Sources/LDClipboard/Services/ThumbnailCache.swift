import Foundation
import ImageIO

actor ThumbnailCache {
    static let shared = ThumbnailCache()
    private struct Value {
        let image: CGImage?
        let cost: Int
        var access: UInt64
    }
    private let budget: Int
    private var values: [URL: Value] = [:]
    private var bytes = 0
    private var counter: UInt64 = 0

    init(budget: Int = 8 * 1024 * 1024) { self.budget = max(0, budget) }

    func image(at url: URL) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        counter &+= 1
        if var value = values[url] {
            value.access = counter
            values[url] = value
            return value.image
        }
        let span = PerformanceSpan("thumbnail.load")
        defer { span.end() }
        // The actor limits decoding to one image at a time, also for callers from different windows.
        let source = CGImageSourceCreateWithURL(
            url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        let image = source.flatMap {
            CGImageSourceCreateThumbnailAtIndex(
                $0, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 640,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary)
        }
        let cost = image.map { $0.bytesPerRow * $0.height } ?? 128
        guard !Task.isCancelled else { return nil }
        // Missing files may be staged for undo; never retain a failed load across restoration.
        if image != nil, cost <= budget {
            while bytes + cost > budget || values.count >= 256 {
                guard let key = values.min(by: { $0.value.access < $1.value.access })?.key else { break }
                bytes -= values.removeValue(forKey: key)!.cost
            }
            values[url] = Value(image: image, cost: cost, access: counter)
            bytes += cost
        }
        return image
    }

    func retain(urls: Set<URL>) {
        guard !Task.isCancelled else { return }
        for key in Array(values.keys) where !urls.contains(key) {
            bytes -= values.removeValue(forKey: key)!.cost
        }
    }

    func purge() {
        values.removeAll()
        bytes = 0
    }
    func cachedByteCount() -> Int { bytes }
}
