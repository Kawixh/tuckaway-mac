import SwiftUI

struct MenuContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = Trace.render(Self.self)
        Text(model.statusText)

        Button("Organize Now") { model.organizeNow() }
            .keyboardShortcut("o")
            .disabled(model.folders.isEmpty)

        if !model.activity.isEmpty {
            Menu("Recently Moved") {
                ForEach(model.activity.prefix(10)) { item in
                    Button("\(short(item.fileName)) → \(item.category)") { model.reveal(item) }
                }
            }
        }

        Divider()

        Button("Settings…") {
            // A menu bar app is never frontmost, so bring it forward or the window opens behind others.
            NSApp.activate()
            openWindow(id: SettingsView.windowID)
            // openWindow leaves an already open window where it is, so raise it once any new window exists.
            DispatchQueue.main.async {
                let window = NSApp.settingsWindow
                window?.makeKeyAndOrderFront(nil)
                window?.orderFrontRegardless() // works even if macOS declines the activation
            }
        }
        .keyboardShortcut(",")

        Button("Quit Tuckaway") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func short(_ name: String) -> String {
        name.count <= 24 ? name : name.prefix(21) + "…"
    }
}
