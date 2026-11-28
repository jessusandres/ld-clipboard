import Foundation
import os

/// Fixed stage names, durations and byte/count metrics only; never clipboard text or URLs.
struct PerformanceSpan {
    private static let log = OSLog(subsystem: "com.asger.ldclipboard", category: .pointsOfInterest)
    private let name: StaticString
    private let id: OSSignpostID

    init(_ name: StaticString, bytes: Int = 0, count: Int = 0) {
        self.name = name
        id = OSSignpostID(log: Self.log)
        os_signpost(
            .begin, log: Self.log, name: name, signpostID: id, "bytes=%{public}lld count=%{public}lld", Int64(bytes),
            Int64(count))
    }

    func end() { os_signpost(.end, log: Self.log, name: name, signpostID: id) }
}
