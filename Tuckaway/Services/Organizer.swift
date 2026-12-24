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

    /// A loose file waiting to be sorted.
    struct Candidate: Sendable {
        let url: URL
        let category: Category
        /// The folder sort folders are made in: the file's own folder, or for a file already
        /// in a type folder (Documents/x.pdf), the folder above it, so AI can re-sort it from there.
        let base: URL

        init(url: URL, category: Category, base: URL? = nil) {
            self.url = url
            self.category = category
            self.base = base ?? url.deletingLastPathComponent()
        }
    }

    /// Files touched more recently than this are skipped, so half-copied files stay put.
    static let settleTime: TimeInterval = 2

    /// Extended attribute on folders Tuckaway files things into, so they are never sorted again.
    private static let sortedMark = "com.kawish.Tuckaway.sorted"
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .attributeModificationDateKey]
    private static let log = Logger(subsystem: "com.kawish.Tuckaway", category: "organizer")

    /// Moves each loose file in `dir` into its category folder. A dry run only reports the moves.
    static func organize(
        _ dir: URL, root: URL, deep: Bool, waitsForFolder: Bool = true, dryRun: Bool, rules: SkipRules, now: Date = .now
    ) -> Result {
        guard !rules.protects(dir, under: root) else { return Result() }
        let found = candidates(in: dir, root: root, deep: deep, waitsForFolder: waitsForFolder, rules: rules, now: now)
        let placements = found.files.map { ($0.url, $0.base.appending(path: $0.category.rawValue, directoryHint: .isDirectory)) }
        let moves = move(placements, root: root, dryRun: dryRun, markFolders: false, rules: rules)
        return Result(moves: moves, deferred: found.deferred)
    }

    /// Loose files in `dir` (and its unsorted subfolders when `deep`) that are ready to move.
    /// `includeTypeFolders` also takes loose files straight inside type folders (Documents, Images…),
    /// which AI sorting files further but sorting by type leaves alone.
    /// `waitsForFolder` returns nothing from a folder below `root` while anything in it is still settling, because
    /// a project being copied may not have its .git or package.json yet.
    /// Doesn't check `dir` itself against the rules; callers do that with `rules.protects`.
    static func candidates(
        in dir: URL, root: URL, deep: Bool, includeTypeFolders: Bool = false, waitsForFolder: Bool = true, rules: SkipRules, now: Date = .now
    ) -> (files: [Candidate], deferred: Bool) {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        ) else { return ([], false) }
        var files: [Candidate] = []
        var deferred = false

        for item in items {
            let values = try? item.resourceValues(forKeys: keys)
            let isPackage = values?.isPackage == true
            if values?.isSymbolicLink == true, rules.skipsName(ofFolder: item, under: root) { continue }
            if values?.isDirectory == true, rules.skipsFolder(item, under: root) { continue }
            if values?.isDirectory == true, !isPackage {
                if includeTypeFolders, Category.folderNames.contains(item.lastPathComponent) {
                    let inside = candidates(in: item, root: root, deep: false, waitsForFolder: false, rules: rules, now: now)
                    files += inside.files.map { Candidate(url: $0.url, category: $0.category, base: dir) }
                    deferred = deferred || inside.deferred
                } else if deep, !isSorted(item) {
                    let sub = candidates(
                        in: item, root: root, deep: true, includeTypeFolders: includeTypeFolders, waitsForFolder: waitsForFolder, rules: rules, now: now
                    )
                    files += sub.files
                    deferred = deferred || sub.deferred
                }
                continue
            }
            if rules.skipsFile(item, under: root) { continue }
            if let changed = values?.attributeModificationDate, now.timeIntervalSince(changed) < settleTime {
                deferred = true
                continue
            }
            if let category = Category(fileURL: item) { files.append(Candidate(url: item, category: category)) }
        }
        if deferred, waitsForFolder, dir.path != root.path { return ([], true) }
        return (files, deferred)
    }

    /// Moves each file into its folder. Files already in that folder are skipped, not renamed.
    /// `markFolders` marks each destination so later passes leave it alone.
    /// Checks the rules again first, since a folder can become a project while the AI is thinking.
    static func move(
        _ placements: [(file: URL, folder: URL)], root: URL, dryRun: Bool, markFolders: Bool, rules: SkipRules
    ) -> [Move] {
        let fm = FileManager.default
        var moves: [Move] = []
        var claimed = Set<String>() // destinations picked this pass, so dry runs report unique names too

        var checked: [URL: Bool] = [:] // many files share a folder
        func isBlocked(_ folder: URL) -> Bool {
            if let known = checked[folder] { return known }
            let blocked = rules.protects(folder, under: root)
            checked[folder] = blocked
            return blocked
        }

        for (file, folder) in placements {
            if folder.standardizedFileURL.path == file.deletingLastPathComponent().standardizedFileURL.path { continue }
            if isBlocked(file.deletingLastPathComponent()) || isBlocked(folder) || rules.skipsFile(file, under: root) { continue }
            guard fm.fileExists(atPath: file.path) else { continue } // gone already; don't leave an empty folder behind
            let target = freeName(for: file.lastPathComponent, in: folder, claimed: &claimed)
            if !dryRun {
                do {
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    if markFolders { mark(folder) }
                    try fm.moveItem(at: file, to: target)
                } catch {
                    log.error("Move failed for \(file.path, privacy: .private): \(error.localizedDescription)")
                    Trace.error("Move failed", error)
                    continue
                }
            }
            moves.append(Move(source: file, destination: target))
        }
        return moves
    }

    /// Folder names worth showing the AI so it reuses them: top-level folders, or folders inside each category.
    static func existingFolders(in dir: URL, root: URL, style: WatchedFolder.AISort.Style, rules: SkipRules) -> [String] {
        func subfolders(_ url: URL) -> [String] {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsHiddenFiles
            )) ?? []
            return items.filter {
                let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                return values?.isDirectory == true && values?.isPackage != true && !rules.skipsFolder($0, under: root)
            }.map(\.lastPathComponent)
        }
        switch style {
        case .ownFolders:
            return subfolders(dir).filter { !Category.folderNames.contains($0) }
        case .subfolders:
            return Category.allCases.flatMap { category in
                subfolders(dir.appending(path: category.rawValue)).map { "\(category.rawValue)/\($0)" }
            }
        }
    }

    /// True for category folders and folders Tuckaway has filed things into.
    static func isSorted(_ dir: URL) -> Bool {
        Category.folderNames.contains(dir.lastPathComponent) || getxattr(dir.path, sortedMark, nil, 0, 0, 0) >= 0
    }

    private static func mark(_ dir: URL) {
        setxattr(dir.path, sortedMark, "1", 1, 0, 0)
    }

    /// `name`, or `name 2`, `name 3`… so nothing is ever overwritten.
    private static func freeName(for name: String, in folder: URL, claimed: inout Set<String>) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var target = folder.appending(path: name)
        var n = 2
        while claimed.contains(target.path) || FileManager.default.fileExists(atPath: target.path) {
            target = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        claimed.insert(target.path)
        return target
    }
}
