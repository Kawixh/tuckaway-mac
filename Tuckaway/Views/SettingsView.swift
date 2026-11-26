import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var isPickingFolder = false

    var body: some View {
        Form {
            Section {
                if model.folders.isEmpty {
                    Text("Add a folder and Tuckaway sorts its files into Images, Documents, Archives and more.")
                        .foregroundStyle(.secondary)
                }
                ForEach($model.folders) { $folder in
                    FolderRow(folder: $folder) { model.remove(folder) }
                }
            } header: {
                Text("Folders")
            } footer: {
                HStack {
                    Spacer()
                    Button("Add Folder…") { isPickingFolder = true }
                }
            }

            Section {
                Toggle("Dry run", isOn: $model.dryRun)
            } footer: {
                Text("Lists what would move in the menu bar without moving anything.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .frame(minHeight: 300)
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.add(urls) }
        }
    }
}

private struct FolderRow: View {
    @Binding var folder: WatchedFolder
    let onRemove: () -> Void

    var body: some View {
        LabeledContent {
            Picker("Depth", selection: $folder.depth) {
                Text("This folder only").tag(WatchedFolder.Depth.thisFolderOnly)
                Text("Deep").tag(WatchedFolder.Depth.deep)
            }
            .labelsHidden()
            .fixedSize()

            Button(action: onRemove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Stop watching this folder")
            .accessibilityLabel("Remove \(folder.name)")
        } label: {
            Label {
                Text(folder.name)
                Text(folder.path)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: "folder")
            }
        }
    }
}
