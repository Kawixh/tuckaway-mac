import SwiftUI

struct FolderDetailView: View {
    @Binding var folder: WatchedFolder
    let model: AppModel
    /// Changes whenever files move, so the numbers stay current.
    let refreshKey: UUID?
    let onRemove: () -> Void

    /// Settings waiting in the preview sheet; they only replace `folder` once applied.
    @State private var draft: WatchedFolder?

    @State private var stats: FolderStats?
    /// False while `stats` holds a running tally from the first count.
    @State private var isComplete = false
    @State private var isScanning = false
    @State private var scanFailed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            Section {
                LabeledContent("Location") {
                    Text(folder.path)
                        .truncationMode(.middle)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
            }

            sortingSection

            Section {
                if scanFailed {
                    Text(WatchedFolder.unreadableMessage)
                        .foregroundStyle(.secondary)
                } else {
                    stat("Size", stats.map { $0.bytes.formatted(.byteCount(style: .file)) })
                    stat("Files", stats.map { $0.files.formatted() })
                    stat("Folders", stats.map { $0.folders.formatted() })
                }
            } header: {
                HStack {
                    Text("Contents")
                    Spacer()
                    if isScanning {
                        ProgressView().controlSize(.mini)
                        Text(isComplete ? "Updating…" : "Counting…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }

            if !scanFailed {
                Section("Categories") {
                    if let stats, stats.categories.isEmpty {
                        Text(isComplete ? "No files yet" : "Looking for files…").foregroundStyle(.secondary)
                    } else if stats == nil {
                        Text("Looking for files…").foregroundStyle(.secondary)
                    }
                    ForEach(categories, id: \.key) { category, tally in
                        LabeledContent {
                            Text("\(tally.files.formatted()) \(tally.files == 1 ? "file" : "files") · \(tally.bytes.formatted(.byteCount(style: .file)))")
                                .monospacedDigit()
                        } label: {
                            Label(category.rawValue, systemImage: category.symbol)
                        }
                    }
                }
            }

            Section {
                HStack {
                    Button("Show in Finder") {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
                    }
                    Spacer()
                    Button("Stop Watching", role: .destructive, action: onRemove)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $draft) { proposed in
            PreviewSheet(model: model, draft: proposed, isNew: false) { folder = $0 }
        }
        // Categories slide into their new order as the tally grows, instead of jumping.
        .animation(reduceMotion ? nil : .snappy, value: categories.map(\.key))
        .navigationTitle(folder.name)
        .task(id: refreshKey) { await scan() }
    }

    private var sortingSection: some View {
        Section {
            Picker("Sort", selection: proposing(\.depth)) {
                Text("Top level only").tag(WatchedFolder.Depth.thisFolderOnly)
                Text("Include subfolders").tag(WatchedFolder.Depth.deep)
            }
            if model.ai.isOn {
                Picker("Folders", selection: proposing(\.aiSort)) {
                    Text("By file type").tag(WatchedFolder.AISort?.none)
                    Text("AI, inside each type").tag(Optional(aiSort(.subfolders)))
                    Text("AI, by topic").tag(Optional(aiSort(.ownFolders)))
                }
                if folder.aiSort != nil {
                    Toggle("Read text inside files", isOn: Binding(
                        get: { folder.aiSort?.readsContents ?? false },
                        set: { on in propose { $0.aiSort?.readsContents = on } }
                    ))
                }
                if let error = model.aiErrors[folder.id] {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            LabeledContent {
                Button("Preview…") { draft = folder }
            } label: {
                Text("What would move now")
            }
        } header: {
            Text("Sorting")
        } footer: {
            Text(sortingFooter).foregroundStyle(.secondary)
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

    private var sortingFooter: String {
        let depth = folder.depth == .deep ? "Files in subfolders are sorted too." : "Subfolders are left as they are."
        guard model.ai.isOn, let sort = folder.aiSort else { return "\(depth) Changes show a preview before they apply." }
        let source = sort.readsContents ? "names and the start of PDFs and text files" : "names"
        let route = switch model.ai.provider {
        case .apple: "Apple Intelligence reads file \(source) on this Mac."
        case .openRouter: "File \(source) are sent to OpenRouter (\(model.ai.model?.name ?? "no model chosen yet"))."
        }
        return "\(depth) \(route) Changes show a preview before they apply."
    }

    /// Biggest first.
    private var categories: [(key: Category, value: FolderStats.Tally)] {
        stats?.categories.sorted { $0.value.bytes > $1.value.bytes } ?? []
    }

    private func scan() async {
        Trace.call()
        let folder = folder
        let (tallies, sink) = AsyncStream.makeStream(of: FolderStats.self, bufferingPolicy: .bufferingNewest(1))
        // Detached so the walk stays off the main thread; cancelled by hand since detached tasks don't inherit it.
        let work = Task.detached(priority: .utility) {
            defer { sink.finish() }
            return FolderScanner.stats(for: folder) { sink.yield($0) }
        }
        isScanning = true
        defer { isScanning = false }
        let result = await withTaskCancellationHandler {
            // Live tallies only on the first count; a recount keeps the last full numbers until it finishes.
            for await tally in tallies where !isComplete { stats = tally }
            return await work.value
        } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        scanFailed = result == nil
        stats = result
        isComplete = true
    }

    private func stat(_ title: String, _ value: String?) -> some View {
        LabeledContent(title) {
            if let value { Text(value).monospacedDigit() } else { ProgressView().controlSize(.small) }
        }
    }
}

private extension Category {
    var symbol: String {
        switch self {
        case .images: "photo"
        case .videos: "film"
        case .audio: "music.note"
        case .documents: "doc.text"
        case .archives: "archivebox"
        case .installers: "shippingbox"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .other: "questionmark.folder"
        }
    }
}
