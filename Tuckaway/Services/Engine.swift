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
    }

    /// Batches of moves, for the UI. Keeps only the newest batches if the UI falls behind.
    let reports: AsyncStream<Report>
    private let continuation: AsyncStream<Report>.Continuation

    // Utility QoS keeps file work off the performance cores and lets the OS throttle its I/O.
    private let queue = DispatchQueue(label: "com.kawish.Tuckaway.engine", qos: .utility)
    private var watches: [UUID: Watch] = [:]
    private var dryRun = false
    private let log = Logger(subsystem: "com.kawish.Tuckaway", category: "engine")

    init() {
        (reports, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    /// Starts watching new folders, stops removed ones and restarts any whose depth changed.
    func update(folders: [WatchedFolder], dryRun: Bool) {
        queue.async { self.apply(folders, dryRun: dryRun) }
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

        let wanted = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        for (id, watch) in watches where wanted[id]?.depth != (watch.deep ? .deep : .thisFolderOnly) {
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
        let watch = Watch(root: URL(filePath: rootPath, directoryHint: .isDirectory), deep: folder.depth == .deep, engine: self)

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
            let relative = parent.dropFirst(rootPath.count).split(separator: "/")
            if relative.contains(where: { Category.folderNames.contains(String($0)) }) { continue } // already sorted
            if isDir {
                // A folder that appeared (or was renamed in) needs its whole tree organized.
                if !Category.folderNames.contains((path as NSString).lastPathComponent) { deep.insert(path) }
            } else {
                shallow.insert(parent)
            }
        }
        for path in deep { run(URL(filePath: path, directoryHint: .isDirectory), deep: true, watch: watch) }
        for path in shallow.subtracting(deep) { run(URL(filePath: path, directoryHint: .isDirectory), deep: false, watch: watch) }
    }

    private func run(_ dir: URL, deep: Bool, watch: Watch) {
        let result = Organizer.organize(dir, deep: deep, dryRun: dryRun)
        if !result.moves.isEmpty { continuation.yield(Report(moves: result.moves, dryRun: dryRun)) }
        if result.deferred {
            // Retry once things settle, but only if this folder is still being watched.
            queue.asyncAfter(deadline: .now() + Organizer.settleTime + 1) { [weak watch] in
                guard let watch, watch.stream != nil else { return }
                self.run(dir, deep: deep, watch: watch)
            }
        }
    }
}

/// One watched root. Touched only on the engine's queue, like `Engine` itself.
private final class Watch: @unchecked Sendable {
    let root: URL
    let deep: Bool
    weak var engine: Engine?
    var stream: FSEventStreamRef?
    var scopedURL: URL?

    init(root: URL, deep: Bool, engine: Engine) {
        self.root = root
        self.deep = deep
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
