import CoreServices
import Foundation
import os

/// Watches folders with FSEvents and organizes them off the main thread.
///
/// Every stored property is read and written only on `queue` (FSEvents callbacks are delivered there too),
/// which is what makes the unchecked `Sendable` safe.
final class Engine: @unchecked Sendable {
    struct Report: Sendable {
        let moves: [Move]
        let dryRun: Bool
        let folderID: UUID
        /// Set only for AI runs: nil when the AI answered, otherwise what went wrong.
        let ai: AIOutcome?
    }

    enum AIOutcome: Sendable {
        case ok
        case failed(String)
    }

    /// How long to leave a folder alone after the AI fails, so a broken key or model doesn't burn requests.
    private static let aiCooldown: TimeInterval = 300

    /// Batches of moves, for the UI. Keeps only the newest batches if the UI falls behind.
    let reports: AsyncStream<Report>
    private let continuation: AsyncStream<Report>.Continuation

    // Utility QoS keeps file work off the performance cores and lets the OS throttle its I/O.
    private let queue = DispatchQueue(label: "com.kawish.Tuckaway.engine", qos: .utility)
    private var watches: [UUID: Watch] = [:]
    private var dryRun = false
    private var ai = AIConfig()
    private var apiKey = ""
    /// Files out with the AI right now, so overlapping events don't send them twice.
    private var inFlight = Set<URL>()
    /// Folders not to send to the AI again until the date passes.
    private var cooldown: [URL: Date] = [:]
    /// AI answers from dry runs, so previewing doesn't ask again on every change.
    private var planned: [URL: String] = [:]
    private let log = Logger(subsystem: "com.kawish.Tuckaway", category: "engine")

    init() {
        (reports, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    /// Starts watching new folders, stops removed ones and restarts any whose settings changed.
    func update(folders: [WatchedFolder], dryRun: Bool, ai: AIConfig, apiKey: String) {
        queue.async {
            if ai != self.ai || apiKey != self.apiKey {
                self.ai = ai
                self.apiKey = apiKey
                self.cooldown = [:]
                self.planned = [:]
            }
            self.apply(folders, dryRun: dryRun)
        }
    }

    func organizeAll() {
        queue.async {
            for watch in self.watches.values { self.run(watch.root, deep: watch.deep, watch: watch) }
        }
    }

    // MARK: - Queue-confined

    private func apply(_ folders: [WatchedFolder], dryRun: Bool) {
        let leftDryRun = self.dryRun && !dryRun
        self.dryRun = dryRun
        if leftDryRun { planned = [:] }

        let wanted = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        for (id, watch) in watches where wanted[id] != watch.folder {
            watch.stop()
            watches[id] = nil
        }
        for folder in folders where watches[folder.id] == nil {
            guard let watch = start(folder) else { continue }
            watches[folder.id] = watch
            run(watch.root, deep: watch.deep, watch: watch) // catch up on files that arrived while not watching
        }
        if leftDryRun {
            for watch in watches.values { run(watch.root, deep: watch.deep, watch: watch) }
        }
    }

    private func start(_ folder: WatchedFolder) -> Watch? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: folder.bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource()
        else {
            log.error("No access to \(folder.path, privacy: .private)")
            return nil
        }
        // shortcut: a stale bookmark still resolves this launch but is not re-saved; re-save it if users report lost folders.
        // FSEvents reports real paths (e.g. /private/var); resolvingSymlinksInPath() would strip /private.
        let real = realpath(url.path, nil)
        defer { free(real) }
        let rootPath = real.map { String(cString: $0) } ?? url.path
        let watch = Watch(root: URL(filePath: rootPath, directoryHint: .isDirectory), folder: folder, engine: self)

        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(watch).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watch = Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            watch.engine?.handle(paths: paths, flags: Array(UnsafeBufferPointer(start: flags, count: count)), in: watch)
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [watch.root.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            2.0, // seconds of coalescing: fewer wake-ups, less battery
            FSEventStreamCreateFlags(flags)
        ) else {
            url.stopAccessingSecurityScopedResource()
            return nil
        }
        watch.stream = stream
        watch.scopedURL = url
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        return watch
    }

    private func handle(paths: [String], flags: [FSEventStreamEventFlags], in watch: Watch) {
        let rootPath = watch.root.path
        var shallow = Set<String>()
        var deep = Set<String>()

        for (path, flag) in zip(paths, flags) {
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 {
                run(watch.root, deep: watch.deep, watch: watch)
                return
            }
            let isDir = flag & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0
            let parent = (path as NSString).deletingLastPathComponent

            if !watch.deep {
                // Only loose files at the top level matter; subfolders are left as they are.
                if !isDir, parent == rootPath { shallow.insert(rootPath) }
                continue
            }
            guard parent == rootPath || parent.hasPrefix(rootPath + "/") else { continue }
            if isInsideSorted(parent, root: rootPath) { continue }
            if isDir {
                // A folder that appeared (or was renamed in) needs its whole tree organized.
                if !Organizer.isSorted(URL(filePath: path)) { deep.insert(path) }
            } else {
                shallow.insert(parent)
            }
        }
        for path in deep { run(URL(filePath: path, directoryHint: .isDirectory), deep: true, watch: watch) }
        for path in shallow.subtracting(deep) { run(URL(filePath: path, directoryHint: .isDirectory), deep: false, watch: watch) }
    }

    /// True when `path` or a folder between it and the root is a category or AI folder.
    private func isInsideSorted(_ path: String, root: String) -> Bool {
        var current = root
        for part in path.dropFirst(root.count).split(separator: "/") {
            current += "/" + part
            if Organizer.isSorted(URL(filePath: current)) { return true }
        }
        return false
    }

    private func run(_ dir: URL, deep: Bool, watch: Watch) {
        if let sort = watch.folder.aiSort { return runAI(dir, deep: deep, watch: watch, sort: sort) }
        let result = Organizer.organize(dir, deep: deep, dryRun: dryRun)
        if !result.moves.isEmpty { yield(result.moves, watch: watch, ai: nil) }
        if result.deferred { retry(dir, deep: deep, watch: watch, after: Organizer.settleTime + 1) }
    }

    /// Finds loose files, asks the AI where they go (one request per folder they sit in), then moves them.
    private func runAI(_ dir: URL, deep: Bool, watch: Watch, sort: WatchedFolder.AISort) {
        let found = Organizer.candidates(in: dir, deep: deep)
        if found.deferred { retry(dir, deep: deep, watch: watch, after: Organizer.settleTime + 1) }

        let now = Date.now
        var remembered: [(file: URL, folder: String)] = []
        var groups: [URL: [Organizer.Candidate]] = [:]
        for file in found.files where !inFlight.contains(file.url) {
            if dryRun, let folder = planned[file.url] {
                remembered.append((file.url, folder))
                continue
            }
            let parent = file.url.deletingLastPathComponent()
            if let until = cooldown[parent], until > now { continue }
            groups[parent, default: []].append(file)
        }
        if !remembered.isEmpty { yield(Organizer.move(remembered, dryRun: true, markFolders: false), watch: watch, ai: .ok) }

        for (parent, files) in groups {
            let existing = Organizer.existingFolders(in: parent, style: sort.style)
            let urls = Set(files.map(\.url))
            inFlight.formUnion(urls)
            let (config, key) = (ai, apiKey)
            Task {
                let result: Result<[(file: URL, folder: String)], any Error>
                do {
                    result = .success(try await AISorter.place(files, existing: existing, sort: sort, config: config, apiKey: key))
                } catch {
                    result = .failure(error)
                }
                self.queue.async { self.finishAI(result, urls: urls, parent: parent, watch: watch, sort: sort) }
            }
        }
    }

    private func finishAI(
        _ result: Result<[(file: URL, folder: String)], any Error>, urls: Set<URL>, parent: URL, watch: Watch, sort: WatchedFolder.AISort
    ) {
        inFlight.subtract(urls)
        guard watch.stream != nil, watch.folder.aiSort == sort else { return } // stopped or settings changed while waiting
        switch result {
        case .success(let placements):
            if dryRun { for placement in placements { planned[placement.file] = placement.folder } }
            yield(Organizer.move(placements, dryRun: dryRun, markFolders: sort.style == .ownFolders), watch: watch, ai: .ok)
        case .failure(let error):
            log.error("AI sort failed: \(error.localizedDescription, privacy: .public)")
            cooldown[parent] = .now + Self.aiCooldown
            yield([], watch: watch, ai: .failed(error.localizedDescription))
            retry(parent, deep: false, watch: watch, after: Self.aiCooldown + 1)
        }
    }

    private func yield(_ moves: [Move], watch: Watch, ai: AIOutcome?) {
        continuation.yield(Report(moves: moves, dryRun: dryRun, folderID: watch.folder.id, ai: ai))
    }

    /// Runs again later, but only if this folder is still being watched.
    private func retry(_ dir: URL, deep: Bool, watch: Watch, after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak watch] in
            guard let watch, watch.stream != nil else { return }
            self.run(dir, deep: deep, watch: watch)
        }
    }
}

/// One watched root. Touched only on the engine's queue, like `Engine` itself.
private final class Watch: @unchecked Sendable {
    let root: URL
    let folder: WatchedFolder
    weak var engine: Engine?
    var stream: FSEventStreamRef?
    var scopedURL: URL?

    var deep: Bool { folder.depth == .deep }

    init(root: URL, folder: WatchedFolder, engine: Engine) {
        self.root = root
        self.folder = folder
        self.engine = engine
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }
}
