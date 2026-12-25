import SwiftUI

struct FolderDetailView: View {
    @Binding var folder: WatchedFolder
    let model: AppModel
    /// Changes whenever files move, so the numbers stay current.
    let refreshKey: UUID?
    let onRemove: () -> Void

    /// Settings waiting in the preview sheet; they only replace `folder` once applied.
    @State private var draft: WatchedFolder?

    @State private var scanFailed = false

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            sortingSection

            Section {
                LabeledContent("Location") {
                    Text(folder.path)
                        .truncationMode(.middle)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
                if scanFailed {
                    Text(WatchedFolder.unreadableMessage).foregroundStyle(.orange)
                } else {
                    LabeledContent("Contents") {
                        if let stats {
                            Text("\(stats.files.formatted()) \(stats.files == 1 ? "file" : "files"), \(stats.bytes.formatted(.byteCount(style: .file)))")
                                .monospacedDigit()
                        } else {
                            ProgressView().controlSize(.small).accessibilityLabel("Counting files")
                        }
                    }
                }
            } footer: {
                SectionButtons {
                    Button("Stop Watching", action: onRemove)
                    Button("Show in Finder") { folder.showInFinder() }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $draft) { proposed in
            PreviewSheet(model: model, draft: proposed, isNew: false) { folder = $0 }
        }
        .navigationTitle(folder.name)
        .task(id: refreshKey) { await scan() }
    }

    private var sortingSection: some View {
        Section {
            Picker("Sort", selection: proposing(\.depth)) {
                Text("Top Level Only").tag(WatchedFolder.Depth.thisFolderOnly)
                Text("Include Subfolders").tag(WatchedFolder.Depth.deep)
            }
            if model.ai.isOn {
                Picker("Folders", selection: proposing(\.aiSort)) {
                    Text("By File Type").tag(WatchedFolder.AISort?.none)
                    Text("AI, Inside Each Type").tag(Optional(aiSort(.subfolders)))
                    Text("AI, by Topic").tag(Optional(aiSort(.ownFolders)))
                }
                if folder.aiSort != nil {
                    Toggle("Read Text Inside Files", isOn: Binding(
                        get: { folder.aiSort?.readsContents ?? false },
                        set: { on in propose { $0.aiSort?.readsContents = on } }
                    ))
                }
                if let error = model.aiErrors[folder.id] {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            LabeledContent("Files to Move") {
                Button("Preview…") { draft = folder }
            }
        } header: {
            Text("Sorting")
        } footer: {
            if let aiFooter { Text(aiFooter).foregroundStyle(.secondary) }
        }
    }

    /// A binding that doesn't change the folder: it opens the preview with the change, applied only on confirm.
    private func proposing<Value>(_ keyPath: WritableKeyPath<WatchedFolder, Value>) -> Binding<Value> {
        Binding(get: { folder[keyPath: keyPath] }, set: { value in propose { $0[keyPath: keyPath] = value } })
    }

    private func propose(_ change: (inout WatchedFolder) -> Void) {
        var proposed = folder
        change(&proposed)
        if proposed != folder { draft = proposed }
    }

    /// The AI setting for a style, keeping the folder's current "read text" choice so the menu tags match.
    private func aiSort(_ style: WatchedFolder.AISort.Style) -> WatchedFolder.AISort {
        .init(style: style, readsContents: folder.aiSort?.readsContents ?? false)
    }

    /// What the AI reads and where it goes. Nil when AI doesn't sort this folder.
    private var aiFooter: String? {
        guard model.ai.isOn, let sort = folder.aiSort else { return nil }
        let source = sort.readsContents ? "names and the start of PDFs and text files" : "names"
        return switch model.ai.provider {
        case .apple: "Apple Intelligence reads file \(source) on this Mac."
        case .openRouter: "File \(source) are sent to OpenRouter (\(model.ai.model?.name ?? "no model chosen yet"))."
        }
    }

    private var stats: FolderStats? { model.folderStats[folder.id] }

    private func scan() async {
        Trace.call()
        let folder = folder
        // Detached so the walk stays off the main thread; cancelled by hand since detached tasks don't inherit it.
        let work = Task.detached(priority: .utility) { FolderScanner.stats(for: folder) }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        scanFailed = result == nil
        model.folderStats[folder.id] = result
    }
}
