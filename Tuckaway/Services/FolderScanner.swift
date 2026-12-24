import Foundation

/// What a folder holds, counted all the way down.
struct FolderStats: Sendable {
    struct Tally: Sendable {
        var files = 0
        var bytes: Int64 = 0
    }

    var bytes: Int64 = 0
    var files = 0
    var folders = 0
    var categories: [Category: Tally] = [:]
}

/// Synchronous disk walk. Call it off the main thread.
enum FolderScanner {
    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .totalFileAllocatedSizeKey]

    /// Resolves the folder's bookmark so the sandbox allows the walk.
    static func stats(for folder: WatchedFolder, progress: (FolderStats) -> Void = { _ in }) -> FolderStats? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: folder.bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource()
        else {
            Trace.error("No access to a watched folder")
            return nil
        }
        defer { url.stopAccessingSecurityScopedResource() }
        return scan(url, progress: progress)
    }

    /// `progress` gets the running tally a few times a second. Nil when the folder can't be read.
    static func scan(_ root: URL, progress: (FolderStats) -> Void = { _ in }) -> FolderStats? {
        // The enumerator treats a blocked folder as empty; listing it fails, e.g. when macOS privacy settings deny access.
        do { _ = try FileManager.default.contentsOfDirectory(atPath: root.path) } catch {
            Trace.error("Folder can't be read", error)
            return nil
        }
        var stats = FolderStats()
        let done = Trace.begin()
        defer { done("\(stats.files) files, \(stats.folders) folders\(Task.isCancelled ? ", cancelled" : "")") }
        let clock = ContinuousClock()
        var lastReport = clock.now
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else {
            return nil
        }
        for case let item as URL in walk {
            if Task.isCancelled { return stats } // the page was closed or another folder picked
            if clock.now - lastReport > .milliseconds(250) {
                progress(stats)
                lastReport = clock.now
            }
            let values = try? item.resourceValues(forKeys: Set(keys))
            let isPackage = values?.isPackage == true
            if values?.isDirectory == true, !isPackage {
                stats.folders += 1
                continue
            }
            // An app or other package counts as one file of its full size.
            let bytes = Int64(isPackage ? packageSize(item) : values?.totalFileAllocatedSize ?? 0)
            if isPackage { walk.skipDescendants() }
            stats.files += 1
            stats.bytes += bytes
            let category = Category(fileURL: item) ?? .other
            stats.categories[category, default: .init()].files += 1
            stats.categories[category, default: .init()].bytes += bytes
        }
        return stats
    }

    private static func packageSize(_ url: URL) -> Int {
        let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        var total = 0
        while !Task.isCancelled, let item = walk?.nextObject() as? URL {
            total += (try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
        }
        return total
    }
}
