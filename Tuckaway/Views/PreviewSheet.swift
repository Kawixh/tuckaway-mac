import SwiftUI

/// Shows what Tuckaway would do to a folder before anything moves, with the settings still adjustable.
/// Used before adding a folder and before changing how an existing one is sorted.
struct PreviewSheet: View {
    let model: AppModel
    let isNew: Bool
    let onConfirm: (WatchedFolder) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: WatchedFolder
    @State private var plan: Preview.Plan?
    @State private var stage: Preview.Stage?
    @State private var failure: String?

    init(model: AppModel, draft: WatchedFolder, isNew: Bool, onConfirm: @escaping (WatchedFolder) -> Void) {
        self.model = model
        self.isNew = isNew
        self.onConfirm = onConfirm
        _draft = State(initialValue: draft)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            results
            Divider()
            footer
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 520, idealHeight: 600)
        .task(id: draft) { await refresh() }
    }

    // MARK: - Layout

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isNew ? "Add \(draft.name)?" : "Preview Changes to \(draft.name)")
                    .font(.headline)
                Text("Nothing moves until you confirm.")
                    .foregroundStyle(.secondary)
            }
            Form {
                Picker("Sort", selection: $draft.depth) {
                    Text("Top level only").tag(WatchedFolder.Depth.thisFolderOnly)
                    Text("Include subfolders").tag(WatchedFolder.Depth.deep)
                }
                if model.ai.isOn {
                    Picker("Folders", selection: aiChoice) {
                        Text("By file type").tag(AIChoice.off)
                        Text("AI, inside each type").tag(AIChoice.subfolders)
                        Text("AI, by topic").tag(AIChoice.ownFolders)
                    }
                    if draft.aiSort != nil {
                        Toggle("Read text inside files", isOn: Binding(
                            get: { draft.aiSort?.readsContents ?? false },
                            set: { draft.aiSort?.readsContents = $0 }
                        ))
                    }
                }
            }
            .formStyle(.columns)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var results: some View {
        if let failure {
            ContentUnavailableView {
                Label("Couldn't Preview", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure)
            } actions: {
                Button("Try Again") { Task { await refresh() } }
            }
        } else if let plan, stage == nil {
            if plan.moves.isEmpty {
                ContentUnavailableView(
                    "Already Tidy", systemImage: "checkmark.circle",
                    description: Text("Nothing in \(draft.name) would move. New files will be sorted as they arrive.")
                )
            } else {
                List {
                    ForEach(groups(plan), id: \.folder) { group in
                        Section {
                            ForEach(group.moves, id: \.source) { move in
                                MoveRow(move: move, root: plan.root)
                            }
                        } header: {
                            Label {
                                Text(group.folder)
                                Text("\(group.moves.count)").monospacedDigit().foregroundStyle(.secondary)
                            } icon: {
                                Image(systemName: "folder")
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        } else {
            ProgressView(progressText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack {
            Text(summary)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(isNew ? "Add Folder" : "Apply") {
                onConfirm(draft)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    // MARK: - State

    private enum AIChoice { case off, subfolders, ownFolders }

    private var aiChoice: Binding<AIChoice> {
        Binding {
            switch draft.aiSort?.style {
            case nil: .off
            case .subfolders: .subfolders
            case .ownFolders: .ownFolders
            }
        } set: { choice in
            let readsContents = draft.aiSort?.readsContents ?? false
            switch choice {
            case .off: draft.aiSort = nil
            case .subfolders: draft.aiSort = .init(style: .subfolders, readsContents: readsContents)
            case .ownFolders: draft.aiSort = .init(style: .ownFolders, readsContents: readsContents)
            }
        }
    }

    private var progressText: String {
        switch stage {
        case .asking(let who): "Asking \(who) where files go…"
        case .reading, nil: "Looking through \(draft.name)…"
        }
    }

    private var summary: String {
        guard let plan, stage == nil, failure == nil else { return "" }
        let folders = Set(plan.moves.map { $0.destination.deletingLastPathComponent() }).count
        var text = "\(plan.moves.count.formatted()) \(plan.moves.count == 1 ? "file" : "files") into \(folders.formatted()) \(folders == 1 ? "folder" : "folders")"
        if plan.usedAI, plan.fileCount > plan.moves.count {
            text += ". AI previewed the first \(plan.moves.count) of \(plan.fileCount.formatted()) files"
        }
        return text
    }

    private func refresh() async {
        // Settings can change in quick succession; only preview the one the user stops on.
        guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        failure = nil
        do {
            let result = try await Preview.plan(for: draft, ai: model.ai, apiKey: model.openRouterKey) { stage in
                await MainActor.run { self.stage = stage }
            }
            plan = result
            stage = nil
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
            stage = nil
        }
    }

    /// Moves grouped by destination folder, shown relative to the watched folder: "Images", "Documents/Invoices".
    private func groups(_ plan: Preview.Plan) -> [(folder: String, moves: [Move])] {
        Dictionary(grouping: plan.moves) { relative($0.destination.deletingLastPathComponent(), to: plan.root) }
            .map { (folder: $0.key, moves: $0.value) }
            .sorted { $0.moves.count > $1.moves.count }
    }
}

private func relative(_ url: URL, to root: URL) -> String {
    let path = url.path, base = root.path
    return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
}

private struct MoveRow: View {
    let move: Move
    let root: URL

    var body: some View {
        let from = move.source.deletingLastPathComponent()
        VStack(alignment: .leading, spacing: 1) {
            Text(move.destination.lastPathComponent)
            if from.path != root.path {
                Text("from \(relative(from, to: root))").font(.caption).foregroundStyle(.secondary)
            } else if move.destination.lastPathComponent != move.source.lastPathComponent {
                Text("renamed from \(move.source.lastPathComponent)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
