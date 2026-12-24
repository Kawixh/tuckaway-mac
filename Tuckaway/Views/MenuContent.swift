import SwiftUI

struct MenuContent: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings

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
            openSettings()
            // openSettings() leaves an already open window where it is, so raise it once any new window exists.
            DispatchQueue.main.async {
                let window = NSApp.windows.first { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" }
                window?.makeKeyAndOrderFront(nil)
                window?.orderFrontRegardless() // works even if macOS declines the activation
            }
        }
        .keyboardShortcut(",")

        Button("Show Logs in Finder") {
            Trace.writeSummary()
            NSWorkspace.shared.activateFileViewerSelecting([Trace.file])
        }

        Button("Quit Tuckaway") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func short(_ name: String) -> String {
        name.count <= 24 ? name : name.prefix(21) + "…"
    }
}
