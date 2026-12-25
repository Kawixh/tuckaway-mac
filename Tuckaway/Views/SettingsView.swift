import SwiftUI

struct SettingsView: View {
    static let windowID = "settings"

    /// A page opened from a pane.
    enum Page: Hashable {
        case folder(UUID)
        case rule(String)
    }

    private struct Place: Equatable {
        var pane = SettingsPane.folders
        var path: [Page] = []
    }

    let model: AppModel
    let updater: Updater
    @State private var place = Place()
    /// Where the back and forward buttons lead, nearest last. They cross panes, as in System Settings.
    @State private var back: [Place] = []
    @State private var forward: [Place] = []
    @State private var search = ""
    @FocusState private var isSidebarFocused: Bool

    var body: some View {
        let _ = Trace.render(Self.self)
        NavigationSplitView {
            List(selection: Binding(get: { place.pane }, set: { if let pane = $0 { go(to: Place(pane: pane)) } })) {
                ForEach(SettingsPane.groups, id: \.self) { group in
                    Section {
                        ForEach(group.filter { $0.matches(search) }, id: \.self) { pane in
                            Label {
                                Text(pane.title)
                            } icon: {
                                SettingsIcon(pane: pane, size: 20)
                            }
                        }
                    }
                }
            }
            .focused($isSidebarFocused)
            .overlay {
                if !SettingsPane.allCases.contains(where: { $0.matches(search) }) {
                    Text("No Results").foregroundStyle(.secondary)
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search")
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(232)
        } detail: {
            NavigationStack(path: path) {
                Group {
                    switch place.pane {
                    case .folders: FoldersView(model: model, path: path)
                    case .skipRules: SkipRulesView(model: model, path: path)
                    case .ai: AISettingsView(model: model)
                    case .general: GeneralSettingsView(updater: updater)
                    case .about: AboutView()
                    }
                }
                .toolbar { history }
                .navigationDestination(for: Page.self) { page in
                    opened(page)
                        .navigationBarBackButtonHidden() // the history buttons replace it
                        .toolbar { history } // an opened page brings its own toolbar
                }
            }
            .id(place.pane) // a stack that outlives its pane clears the path when going back to an open page
            .contentMargins(.top, -8, for: .scrollContent) // System Settings starts higher than forms do
            .navigationSplitViewColumnWidth(508)
        }
        // The selected pane is blue only while the sidebar has focus, which would otherwise go to the first control.
        .onAppear { isSidebarFocused = true }
        // The width of System Settings, and any height.
        .frame(width: 740)
        .frame(minHeight: 470, maxHeight: .infinity)
    }

    private var path: Binding<[Page]> {
        Binding(get: { place.path }, set: { go(to: Place(pane: place.pane, path: $0)) })
    }

    @ViewBuilder private func opened(_ page: Page) -> some View {
        switch page {
        case .folder(let id):
            if let folder = model.folders.first(where: { $0.id == id }) {
                FolderDetailView(folder: model.binding(to: folder), model: model, refreshKey: model.activity.first?.id) {
                    path.wrappedValue = []
                    model.remove(folder)
                }
            }
        case .rule(let id):
            if let entry = model.rules.first(where: { $0.id == id }) { RuleDetailView(entry: entry, model: model) }
        }
    }

    // MARK: - History

    private var history: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { step(from: &back, to: &forward) }
                .keyboardShortcut("[")
                .disabled(!back.contains(where: isReachable))
            Button("Forward", systemImage: "chevron.right") { step(from: &forward, to: &back) }
                .keyboardShortcut("]")
                .disabled(!forward.contains(where: isReachable))
        }
    }

    private func go(to new: Place) {
        guard new != place else { return }
        back.append(place)
        forward = []
        place = new
    }

    private func step(from source: inout [Place], to other: inout [Place]) {
        while let next = source.popLast() {
            guard isReachable(next) else { continue }
            other.append(place)
            place = next
            return
        }
    }

    /// False for the page of a folder or rule that's gone, and for where the user already is.
    private func isReachable(_ other: Place) -> Bool {
        other != place && other.path.allSatisfy { page in
            switch page {
            case .folder(let id): model.folders.contains { $0.id == id }
            case .rule(let id): model.rules.contains { $0.id == id }
            }
        }
    }
}
