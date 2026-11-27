import SwiftUI

/// Menu-bar-only by design: `LSUIElement` keeps it out of the Dock.
@main
struct TuckawayApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra("Tuckaway", systemImage: "tray.full") {
            MenuContent(model: model)
        }

        Settings {
            SettingsView(model: model)
        }
        .windowResizability(.contentMinSize)
    }
}
