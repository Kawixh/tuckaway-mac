import Foundation
import os

struct Move: Sendable {
    let source: URL
    let destination: URL
}

/// Synchronous file work. Call it only from the engine's background queue.
enum Organizer {
    struct Result {
        var moves: [Move] = []
        /// Some files changed too recently and may still be copying in; run again later.
        var deferred = false
    }

    /// Files touched more recently than this are skipped, so half-copied files stay put.
    static let settleTime: TimeInterval = 2

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .attributeModificationDateKey]
    private static let log = Logger(subsystem: "com.kawish.Tuckaway", category: "organizer")

    /// Moves each loose file in `dir` into its category folder. A dry run only reports the moves.
    static func organize(_ dir: URL, deep: Bool, dryRun: Bool, now: Date = .now) -> Result {
        let fm = FileManager.default
        var result = Result()
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else {
            return result
        }
        var claimed = Set<String>() // destinations picked this pass, so dry runs report unique names too

        for item in items {
            let values = try? item.resourceValues(forKeys: keys)
            if values?.isDirectory == true, values?.isPackage != true {
                if deep, !Category.folderNames.contains(item.lastPathComponent) {
                    let sub = organize(item, deep: true, dryRun: dryRun, now: now)
                    result.moves += sub.moves
                    result.deferred = result.deferred || sub.deferred
                }
                continue
            }
            if let changed = values?.attributeModificationDate, now.timeIntervalSince(changed) < settleTime {
                result.deferred = true
                continue
            }
            guard let category = Category(fileURL: item) else { continue }

            let folder = dir.appending(path: category.rawValue, directoryHint: .isDirectory)
            let target = freeName(for: item.lastPathComponent, in: folder, claimed: &claimed)
            if !dryRun {
                do {
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    try fm.moveItem(at: item, to: target)
                } catch {
                    log.error("Move failed for \(item.path, privacy: .private): \(error.localizedDescription)")
                    continue
                }
            }
            result.moves.append(Move(source: item, destination: target))
        }
        return result
    }

    /// `name`, or `name 2`, `name 3`… so nothing is ever overwritten.
    private static func freeName(for name: String, in folder: URL, claimed: inout Set<String>) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var n = 2
        while claimed.contains(candidate) || FileManager.default.fileExists(atPath: folder.appending(path: candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            n += 1
        }
        claimed.insert(candidate)
        return folder.appending(path: candidate)
    }
}
