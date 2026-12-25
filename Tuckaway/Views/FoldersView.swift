import SwiftUI

/// The watched folders. Clicking one opens its settings.
struct FoldersView: View {
    let model: AppModel
    @Binding var path: [SettingsView.Page]
    @State private var isPickingFolder = false
    /// A picked folder waiting in the preview sheet; it's only added once confirmed.
    @State private var pendingFolder: WatchedFolder?

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            SettingsHeader(pane: .folders, text: "Tuckaway sorts the files in these folders, and new ones as they arrive. You see what would move before you add a folder.")
            Section {
                if model.folders.isEmpty {
                    Text("No Folders").foregroundStyle(.secondary)
                }
                ForEach(model.folders) { folder in
                    NavigationLink(value: SettingsView.Page.folder(folder.id)) { row(folder) }
                        .contextMenu {
                            Button("Show in Finder") { folder.showInFinder() }
                            Button("Stop Watching") { model.remove(folder) }
                        }
                }
            } footer: {
                SectionButtons {
                    Button("Add Folder…") { isPickingFolder = true }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Folders")
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            if let existing = model.folders.first(where: { $0.path == url.path }) {
                path = [.folder(existing.id)]
            } else {
                pendingFolder = model.newFolder(at: url)
            }
        }
        .sheet(item: $pendingFolder) { folder in
            PreviewSheet(model: model, draft: folder, isNew: true) { confirmed in
                model.folders.append(confirmed)
                path = [.folder(confirmed.id)]
            }
        }
    }

    private func row(_ folder: WatchedFolder) -> some View {
        Label {
            Text(folder.name)
        } icon: {
            Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path))
                .resizable()
                .frame(width: 24, height: 24)
        }
        .help(folder.path)
    }
}

/// Buttons under a group, on the right, where System Settings puts them.
struct SectionButtons<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack {
            Spacer()
            buttons
        }
        .font(.body)
    }
}

extension WatchedFolder {
    @MainActor func showInFinder() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }
}
