import AppKit
import XCTest
@testable import LDClipboard

final class ClipboardRowClickTests: XCTestCase {
    @MainActor
    func testSingleClickSelectsImmediatelyWithoutPasting() throws {
        let view = ClipboardRowClickView(frame: NSRect(x: 0, y: 0, width: 260, height: 50))
        var selections = 0
        var pastes = 0
        view.onSelect = { selections += 1 }
        view.onUse = { pastes += 1 }

        view.mouseDown(with: try event(.leftMouseDown, clickCount: 1))
        XCTAssertEqual(selections, 1, "Selection must happen before mouseDown returns.")
        XCTAssertEqual(pastes, 0)
        view.mouseUp(with: try event(.leftMouseUp, clickCount: 1))
        XCTAssertEqual(pastes, 0)
    }

    @MainActor
    func testNativeDoubleClickPastesOnceOnRelease() throws {
        let view = ClipboardRowClickView(frame: NSRect(x: 0, y: 0, width: 260, height: 50))
        var pastes = 0
        view.onUse = { pastes += 1 }

        view.mouseDown(with: try event(.leftMouseDown, clickCount: 1))
        view.mouseUp(with: try event(.leftMouseUp, clickCount: 1))
        view.mouseDown(with: try event(.leftMouseDown, clickCount: 2))
        XCTAssertEqual(pastes, 0)
        view.mouseUp(with: try event(.leftMouseUp, clickCount: 2))
        XCTAssertEqual(pastes, 1)

        view.mouseDown(with: try event(.leftMouseDown, clickCount: 3))
        view.mouseUp(with: try event(.leftMouseUp, clickCount: 3))
        XCTAssertEqual(pastes, 1, "A third click must not paste again.")
    }

    @MainActor
    func testDraggingOrReleasingOutsideRowDoesNotPaste() throws {
        _ = NSApplication.shared
        let view = ClipboardRowClickView(frame: NSRect(x: 0, y: 0, width: 260, height: 50))
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        defer { window.orderOut(nil) }
        var pastes = 0
        view.onUse = { pastes += 1 }

        view.mouseDown(with: try event(.leftMouseDown, clickCount: 2))
        view.mouseDragged(with: try event(.leftMouseDragged, clickCount: 2))
        view.mouseUp(with: try event(.leftMouseUp, clickCount: 2))
        XCTAssertEqual(pastes, 0)

        view.mouseDown(with: try event(.leftMouseDown, clickCount: 2))
        view.mouseUp(with: try event(
            .leftMouseUp,
            clickCount: 2,
            location: NSPoint(x: 300, y: 80),
            windowNumber: window.windowNumber
        ))
        XCTAssertEqual(pastes, 0)
    }

    private func event(
        _ type: NSEvent.EventType,
        clickCount: Int,
        location: NSPoint = NSPoint(x: 10, y: 10),
        windowNumber: Int = 0
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: 1
        ))
    }
}
