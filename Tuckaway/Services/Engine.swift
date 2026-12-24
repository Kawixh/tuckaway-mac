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
        let folderID: UUID
        /// Set only for AI runs: nil when the AI answered, otherwise what went wrong.
        let ai: AIOutcome?
    }

    enum AIOutcome: Sendable {
        case ok
        case failed(String)
    }

    /// How long to leave a folder alone after the AI fails, so a broken key or model doesn't burn requests.
    /// Doubles with each failure in a row, up to `aiMaxCooldown`, so an idle app stops waking the model every few minutes.
    private static let aiCooldown: TimeInterval = 300
    private static let aiMaxCooldown: TimeInterval = 6 * 3600

    /// How long a folder may keep changing before its settled files are sorted anyway, so one busy log file can't block it forever.
    private static let folderPatience: TimeInterval = 600

    /// Batches of moves, for the UI. Keeps only the newest batches if the UI falls behind.
    let reports: AsyncStream<Report>
    private let continuation: AsyncStream<Report>.Continuation

    // Utility QoS keeps file work off the performance cores and lets the OS throttle its I/O.
    private let queue = DispatchQueue(label: "com.kawish.Tuckaway.engine", qos: .utility)
    private var watches: [UUID: Watch] = [:]
    private var ai = AIConfig()
    private var apiKey = ""
    /// By folder. One without an entry is paused.
    private var rules: [UUID: SkipRules] = [:]
    /// Files out with the AI right now, so overlapping events don't send them twice.
    private var inFlight = Set<URL>()
    /// Files the AI chose to leave where they are, so they aren't asked about again.
    private var settled = Set<URL>()
    /// Folders not to send to the AI again until the date passes.
    private var cooldown: [URL: Date] = [:]
    /// Failures in a row per folder, for the backoff.
    private var failures: [URL: Int] = [:]
    private let log = Logger(subsystem: "com.kawish.Tuckaway", category: "engine")

    init() {
        (reports, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    /// Starts watching new folders, stops removed ones and restarts any whose settings changed.
    func update(folders: [WatchedFolder], ai: AIConfig, apiKey: String, rules: [UUID: SkipRules]) {
        Trace.call()
        queue.async {
            if ai != self.ai || apiKey != self.apiKey {
                self.ai = ai
                self.apiKey = apiKey
                self.cooldown = [:]
                self.failures = [:]
                self.settled = []
            }
            let old = self.rules
            // Applies from the next change or Organize Now, so turning a rule off doesn't set off a big sort by itself.
            self.rules = rules
            let changed = self.watches.values.filter { rules[$0.folder.id] != old[$0.folder.id] }
            for watch in changed { self.forgetSettled(in: watch) }
            let paused = changed.filter { old[$0.folder.id]?.isPaused == true && !self.rules(for: $0).isPaused }
            self.apply(folders)
            // Catch up on files that arrived while an unreadable rule paused sorting.
            for watch in paused where watch.stream != nil { self.run(watch.root, deep: watch.deep, watch: watch) }
        }
    }

    func organizeAll() {
        Trace.call()
        queue.async {
            for watch in self.watches.values { self.run(watch.root, deep: watch.deep, watch: watch) }
        }
    }

    // MARK: - Queue-confined

    private func apply(_ folders: [WatchedFolder]) {
        Trace.call("\(folders.count) folders")
        let wanted = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        for (id, watch) in watches where wanted[id] != watch.folder {
            watch.stop()
            watches[id] = nil
            forgetSettled(in: watch)
        }
        for folder in folders where watches[folder.id] == nil {
            guard let watch = start(folder) else { continue }
            watches[folder.id] = watch
            run(watch.root, deep: watch.deep, watch: watch) // catch up on files that arrived while not watching
        }
    }

    private func rules(for watch: Watch) -> SkipRules { rules[watch.folder.id] ?? .paused }

    /// New settings or rules may place these files differently.
    private func forgetSettled(in watch: Watch) {
        settled = settled.filter { !$0.path.hasPrefix(watch.root.path + "/") }
    }

    private func start(_ folder: WatchedFolder) -> Watch? {
        Trace.call()
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: folder.bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource()
        else {
            log.error("No access to \(folder.path, privacy: .private)")
            Trace.error("No access to a watched folder")
            return nil
        }
        // shortcut: a stale bookmark still resolves this launch but is not re-saved; re-save it if users report lost folders.
        let watch = Watch(root: url.realFolder, folder: folder, engine: self)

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
        Trace.call("\(paths.count) events")
        let rootPath = watch.root.path
        var touchesRoot = false
        var children = Set<String>() // folders directly inside the root with changes anywhere below

        for (path, flag) in zip(paths, flags) {
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 {
                run(watch.root, deep: watch.deep, watch: watch)
                return
            }
            let isDir = flag & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0
            let parent = (path as NSString).deletingLastPathComponent

            if !watch.deep {
                // Only loose files at the top level matter; subfolders are left as they are.
                if !isDir, parent == rootPath { touchesRoot = true }
                continue
            }
            guard parent == rootPath || parent.hasPrefix(rootPath + "/") else { continue }
            if isInsideSorted(parent, root: rootPath) { continue }
            if isDir, Organizer.isSorted(URL(filePath: path)) { continue }
            if !isDir, parent == rootPath {
                touchesRoot = true
            } else if let child = path.dropFirst(rootPath.count).split(separator: "/").first {
                // Walk down from the top, so a project or package on the way is seen before anything inside it.
                children.insert("\(rootPath)/\(child)")
            }
        }
        for path in children { run(URL(filePath: path, directoryHint: .isDirectory), deep: true, watch: watch) }
        if touchesRoot { run(watch.root, deep: false, watch: watch) }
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
        let done = Trace.begin("deep \(deep)")
        var moved = 0
        defer { done("moved \(moved)") }
        let rules = rules(for: watch)
        guard !rules.protects(dir, under: watch.root) else { return }
        if ai.isOn, let sort = watch.folder.aiSort { return runAI(dir, deep: deep, watch: watch, sort: sort) }
        let result = Organizer.organize(dir, root: watch.root, deep: deep, waitsForFolder: isPatient(dir, watch: watch), dryRun: false, rules: rules)
        moved = result.moves.count
        if !result.moves.isEmpty { yield(result.moves, watch: watch, ai: nil) }
        noteSettling(dir, deferred: result.deferred, watch: watch)
        if result.deferred { retryOnceSettled(dir, deep: deep, watch: watch) }
    }

    /// Finds loose files, asks the AI where they go (one request per folder they sit in), then moves them.
    private func runAI(_ dir: URL, deep: Bool, watch: Watch, sort: WatchedFolder.AISort) {
        let rules = rules(for: watch)
        let found = Organizer.candidates(
            in: dir, root: watch.root, deep: deep, includeTypeFolders: true, waitsForFolder: isPatient(dir, watch: watch), rules: rules
        )
        noteSettling(dir, deferred: found.deferred, watch: watch)
        if found.deferred { retryOnceSettled(dir, deep: deep, watch: watch) }

        let now = Date.now
        var groups: [URL: [Organizer.Candidate]] = [:]
        for file in found.files where !inFlight.contains(file.url) && !settled.contains(file.url) {
            if let until = cooldown[file.base], until > now { continue }
            groups[file.base, default: []].append(file)
        }

        Trace.call("\(found.files.count) found, \(groups.count) groups to ask about")
        for (base, files) in groups {
            let existing = Organizer.existingFolders(in: base, root: watch.root, style: sort.style, rules: rules)
            let urls = Set(files.map(\.url))
            inFlight.formUnion(urls)
            let (config, key) = (ai, apiKey)
            Task {
                let result: Result<[(file: URL, folder: URL)], any Error>
                do {
                    result = .success(try await AISorter.place(files, existing: existing, sort: sort, config: config, apiKey: key))
                } catch {
                    result = .failure(error)
                }
                self.queue.async { self.finishAI(result, urls: urls, base: base, watch: watch, sort: sort) }
            }
        }
    }

    private func finishAI(
        _ result: Result<[(file: URL, folder: URL)], any Error>, urls: Set<URL>, base: URL, watch: Watch, sort: WatchedFolder.AISort
    ) {
        inFlight.subtract(urls)
        Trace.call("\(urls.count) files")
        guard watch.stream != nil, ai.isOn, watch.folder.aiSort == sort else { return } // stopped or settings changed while waiting
        let rules = rules(for: watch)
        switch result {
        case .success(let placements):
            failures[base] = nil
            for (file, folder) in placements where folder.standardizedFileURL.path == file.deletingLastPathComponent().standardizedFileURL.path {
                settled.insert(file)
            }
            // The AI picked a folder the rules protect; don't ask about these again.
            for (file, folder) in placements where rules.protects(folder, under: watch.root) { settled.insert(file) }
            yield(Organizer.move(placements, root: watch.root, dryRun: false, markFolders: true, rules: rules), watch: watch, ai: .ok)
        case .failure(let error):
            log.error("AI sort failed: \(error.localizedDescription, privacy: .public)")
            Trace.error("AI sort failed", error)
            let count = failures[base, default: 0]
            failures[base] = count + 1
            let wait = min(Self.aiCooldown * pow(2, Double(min(count, 10))), Self.aiMaxCooldown)
            cooldown[base] = .now + wait
            yield([], watch: watch, ai: .failed(error.localizedDescription))
            retry(base, deep: false, watch: watch, after: wait + 1)
        }
    }

    private func yield(_ moves: [Move], watch: Watch, ai: AIOutcome?) {
        continuation.yield(Report(moves: moves, folderID: watch.folder.id, ai: ai))
    }

    private func isPatient(_ dir: URL, watch: Watch) -> Bool {
        watch.unsettledSince[dir.path].map { Date.now.timeIntervalSince($0) < Self.folderPatience } ?? true
    }

    private func noteSettling(_ dir: URL, deferred: Bool, watch: Watch) {
        watch.unsettledSince[dir.path] = deferred ? watch.unsettledSince[dir.path] ?? .now : nil
    }

    /// Runs again when new files have settled. One retry per folder, however many events arrive meanwhile.
    private func retryOnceSettled(_ dir: URL, deep: Bool, watch: Watch) {
        let key = "\(deep) \(dir.path)"
        guard watch.settling.insert(key).inserted else { return }
        let delay = Organizer.settleTime + 1
        queue.asyncAfter(deadline: .now() + delay) { [weak watch] in watch?.settling.remove(key) }
        retry(dir, deep: deep, watch: watch, after: delay)
    }

    /// Runs again later, but only if this folder is still being watched.
    private func retry(_ dir: URL, deep: Bool, watch: Watch, after delay: TimeInterval) {
        Trace.call("in \(Int(delay))s")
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
    /// Retries already waiting for new files to settle.
    var settling = Set<String>()
    /// When each folder that is still changing was first found changing.
    var unsettledSince: [String: Date] = [:]

    var deep: Bool { folder.depth == .deep }

    init(root: URL, folder: WatchedFolder, engine: Engine) {
        self.root = root
        self.folder = folder
        self.engine = engine
    }

    func stop() {
        Trace.call()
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
