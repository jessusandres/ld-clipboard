import AppKit
import Foundation

// Separate synthetic provider: its source buffers are outside the receiver's measured footprint.
guard CommandLine.arguments.count == 3, let count = Int(CommandLine.arguments[2]), (1...20).contains(count) else { exit(2) }
let board = NSPasteboard(name: .init(CommandLine.arguments[1]))
let items = (0..<count).map { index in
    let item = NSPasteboardItem()
    item.setData(Data(repeating: UInt8(65 + index), count: 16 * 1024 * 1024), forType: .string)
    item.setData(Data(repeating: 32, count: 9 * 1024 * 1024), forType: .html)
    return item
}
board.clearContents()
guard board.writeObjects(items) else { exit(1) }
FileHandle.standardOutput.write(Data([82]))
RunLoop.current.run()
