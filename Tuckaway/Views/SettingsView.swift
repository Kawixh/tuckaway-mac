import SwiftUI

struct SettingsView: View {
    enum Pane: Hashable {
        case general
        case folder(UUID)
    }

    @Bindable var model: AppModel
    @State private var selection: Pane? = .general
    @State private var isPickingFolder = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("General", systemImage: "gearshape").tag(Pane.general)

                Section("Folders") {
                    ForEach(model.folders) { folder in
                        Label(folder.name, systemImage: "folder")
                            .tag(Pane.folder(folder.id))
                            .contextMenu {
                                Button("Remove \(folder.name)", role: .destructive) { remove(folder) }
                            }
                    }
                }
            }
            .onDeleteCommand { if let folder = selectedFolder { remove(folder) } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    addButton
                    Spacer()
                }
                .padding(10)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            if let folder = selectedFolder, let index = model.folders.firstIndex(of: folder) {
                FolderDetailView(
                    folder: $model.folders[index], refreshKey: model.activity.first?.id,
                    ai: model.ai, aiError: model.aiErrors[folder.id]
                ) { remove(folder) }
                    .id(folder.id)
            } else {
                GeneralSettingsView(model: model)
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            model.add(urls)
            if let last = urls.last, let added = model.folders.first(where: { $0.path == last.path }) {
                selection = .folder(added.id)
            }
        }
    }

    @ViewBuilder private var addButton: some View {
        let button = Button("Add Folder…", systemImage: "plus") { isPickingFolder = true }
            .labelStyle(.iconOnly)
            .help("Add a folder to watch")
        if #available(macOS 26, *) {
            button.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
        } else {
            button.buttonStyle(.borderless)
        }
    }

    private var selectedFolder: WatchedFolder? {
        guard case .folder(let id) = selection else { return nil }
        return model.folders.first { $0.id == id }
    }

    private func remove(_ folder: WatchedFolder) {
        if selection == .folder(folder.id) { selection = .general }
        model.remove(folder)
    }
}

private struct GeneralSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Dry run", isOn: $model.dryRun)
            } footer: {
                Text("Lists what would move in the menu bar without moving anything.")
                    .foregroundStyle(.secondary)
            }
            AISettingsSection(model: model)
            if model.folders.isEmpty {
                Section {
                    Text("Add a folder with the + button and Tuckaway sorts its files into Images, Documents, Archives and more.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}
