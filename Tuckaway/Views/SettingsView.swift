import SwiftUI

struct SettingsView: View {
    enum Pane: Hashable {
        case general
        case skipRules
        case developer
        case about
        case folder(UUID)
    }

    @Bindable var model: AppModel
    let updater: Updater
    @State private var selection: Pane? = .general
    @State private var isPickingFolder = false
    /// A picked folder waiting in the preview sheet; it's only added once confirmed.
    @State private var pendingFolder: WatchedFolder?

    var body: some View {
        let _ = Trace.render(Self.self)
        NavigationSplitView {
            List(selection: $selection) {
                Label("General", systemImage: "gearshape").tag(Pane.general)
                Label("Skip Rules", systemImage: "hand.raised").tag(Pane.skipRules)
                Label("Developer", systemImage: "hammer").tag(Pane.developer)
                Label("About", systemImage: "info.circle").tag(Pane.about)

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
                    folder: $model.folders[index], model: model, refreshKey: model.activity.first?.id
                ) { remove(folder) }
                    .id(folder.id)
            } else if selection == .skipRules {
                SkipRulesView(model: model)
            } else if selection == .developer {
                DeveloperView()
            } else if selection == .about {
                AboutView(updater: updater)
            } else {
                GeneralSettingsView(model: model)
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            if let existing = model.folders.first(where: { $0.path == url.path }) {
                selection = .folder(existing.id)
            } else {
                pendingFolder = model.newFolder(at: url)
            }
        }
        .sheet(item: $pendingFolder) { folder in
            PreviewSheet(model: model, draft: folder, isNew: true) { confirmed in
                model.folders.append(confirmed)
                selection = .folder(confirmed.id)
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
        let _ = Trace.render(Self.self)
        Form {
            AISettingsSection(model: model)
            if model.folders.isEmpty {
                Section {
                    Text("Add a folder with the + button. Tuckaway shows what it would move before anything moves.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}
