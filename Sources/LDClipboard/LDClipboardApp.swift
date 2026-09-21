import AppKit
import SwiftUI

@main
struct LDClipboardApp: App {
    @StateObject private var model = ClipboardAppModel()

    var body: some Scene {
        // AppKit owns every visible window. Keeping only a non-presented scene
        // prevents SwiftUI from creating a second History window underneath.
        Settings {
            EmptyView()
                .environmentObject(model)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    model.showSettingsWindow()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
