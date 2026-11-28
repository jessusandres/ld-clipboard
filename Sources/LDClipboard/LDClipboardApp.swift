import AppKit

@main
@MainActor
final class LDClipboardAppDelegate: NSObject, NSApplicationDelegate {
    // The app is menu-bar-only, so AppKit owns its lifecycle. A SwiftUI Scene
    // would create a launch window even though the UI is presented by the
    // coordinators in ClipboardAppModel.
    private var model: ClipboardAppModel?

    static func main() {
        let application = NSApplication.shared
        if CommandLine.arguments.contains("--diagnostic-smoke") {
            application.setActivationPolicy(.prohibited)
            Task { @MainActor in
                do { try await DiagnosticSmoke.run(); exit(0) }
                catch {
                    FileHandle.standardError.write(Data("Diagnostic smoke failed: \(error)\n".utf8))
                    exit(1)
                }
            }
            application.run()
            return
        }
        let delegate = LDClipboardAppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model?.prepareForTermination()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosted tests exercise isolated stores and pasteboards; do not start production capture.
        guard NSClassFromString("XCTestCase") == nil else { return }
        model = ClipboardAppModel()
    }
}
