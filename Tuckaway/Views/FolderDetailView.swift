import SwiftUI

struct FolderDetailView: View {
    @Binding var folder: WatchedFolder
    /// Changes whenever files move, so the numbers stay current.
    let refreshKey: UUID?
    let ai: AIConfig
    let aiError: String?
    let onRemove: () -> Void

    @State private var stats: FolderStats?
    /// False while `stats` holds a running tally from the first count.
    @State private var isComplete = false
    @State private var isScanning = false
    @State private var scanFailed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            Section {
                LabeledContent("Location") {
                    Text(folder.path)
                        .truncationMode(.middle)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
                Picker("Depth", selection: $folder.depth) {
                    Text("This folder only").tag(WatchedFolder.Depth.thisFolderOnly)
                    Text("Deep").tag(WatchedFolder.Depth.deep)
                }
            } footer: {
                Text(folder.depth == .deep
                     ? "Sorts files in every subfolder too."
                     : "Sorts files at the top level and leaves subfolders as they are.")
                    .foregroundStyle(.secondary)
            }

            aiSection

            Section {
                if scanFailed {
                    Text("Tuckaway can't read this folder. Remove it and add it again.")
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
        // Categories slide into their new order as the tally grows, instead of jumping.
        .animation(reduceMotion ? nil : .snappy, value: categories.map(\.key))
        .navigationTitle(folder.name)
        .task(id: refreshKey) { await scan() }
    }

    private var aiSection: some View {
        Section {
            Toggle("Sort with AI", isOn: Binding(
                get: { folder.aiSort != nil },
                set: { folder.aiSort = $0 ? WatchedFolder.AISort() : nil }
            ))
            if let sort = folder.aiSort {
                Picker("AI creates", selection: Binding(
                    get: { sort.style },
                    set: { folder.aiSort?.style = $0 }
                )) {
                    Text("Subfolders inside categories").tag(WatchedFolder.AISort.Style.subfolders)
                    Text("Its own folders").tag(WatchedFolder.AISort.Style.ownFolders)
                }
                Toggle("Read text inside files", isOn: Binding(
                    get: { sort.readsContents },
                    set: { folder.aiSort?.readsContents = $0 }
                ))
                if let aiError {
                    Label(aiError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text("AI Sorting")
        } footer: {
            Text(aiFooter).foregroundStyle(.secondary)
        }
    }

    private var aiFooter: String {
        guard let sort = folder.aiSort else {
            return "AI names folders by what files are about, like Documents/Invoices or Taxes 2025."
        }
        let example = sort.style == .subfolders
            ? "Files go into folders like Documents/Invoices and Images/Screenshots."
            : "AI picks folders like Taxes 2025 and Travel instead of Images and Documents."
        let source = sort.readsContents ? "names and the start of PDFs and text files" : "names"
        let route = switch ai.provider {
        case .apple: "Apple Intelligence reads file \(source) on this Mac."
        case .openRouter: "File \(source) are sent to OpenRouter (\(ai.model?.name ?? "no model chosen yet"))."
        }
        return "\(example) \(route) Pick the AI in General."
    }

    /// Biggest first.
    private var categories: [(key: Category, value: FolderStats.Tally)] {
        stats?.categories.sorted { $0.value.bytes > $1.value.bytes } ?? []
    }

    private func scan() async {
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
