import SwiftUI

/// Menu-bar-only by design: `LSUIElement` keeps it out of the Dock.
@main
struct TuckawayApp: App {
    @State private var model = AppModel()
    @State private var updater = Updater()

    var body: some Scene {
        MenuBarExtra("Tuckaway", systemImage: "tray.full") {
            MenuContent(model: model)
        }

        // Not a Settings scene: that can't be resized or minimized, and centers the title above the toolbar.
        Window("Settings", id: SettingsView.windowID) {
            SettingsView(model: model, updater: updater)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 740, height: 680)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}
