import Foundation

/// Every rule that is on, combined. The one place that decides what must be left alone.
struct SkipRules: Hashable, Sendable {
    /// Sorts nothing at all. Used until rules load and while one can't be read, because ignoring it could unprotect files.
    static let paused = SkipRules([], isPaused: true)

    static let pausedMessage = "Sorting is paused because a skip rule can't be read. Fix it, turn it off or delete it in Settings → Skip Rules."

    let isPaused: Bool
    private let folders: Names
    private let markers: Names
    private let files: Names

    init(_ rules: [SkipRule], isPaused: Bool = false) {
        self.isPaused = isPaused
        folders = Names(rules.flatMap(\.foldersNamed))
        markers = Names(rules.flatMap(\.foldersContaining))
        files = Names(rules.flatMap(\.filesNamed))
    }

    /// True for a loose file, or a folder treated as one, that must stay where it is.
    func skipsFile(_ url: URL) -> Bool { isPaused || files.match(url.lastPathComponent) }

    /// True when the folder's own name matches. Enough for links, which are never followed.
    func skipsName(ofFolder url: URL) -> Bool { isPaused || folders.match(url.lastPathComponent) }

    /// True when the folder's name matches or it contains a marker such as `.git`.
    func skipsFolder(_ url: URL) -> Bool { skipsName(ofFolder: url) || hasMarker(url, hiddenOnly: Organizer.isSorted(url)) }

    /// True when the watched folder itself holds a hidden marker. The user chose this folder, so its name and
    /// visible markers don't count: one stray package.json shouldn't stop all of Downloads.
    func skipsRoot(_ root: URL) -> Bool { isPaused || hasMarker(root, hiddenOnly: true) }

    /// True when `folder`, or any folder between it and the watched `root`, must be left alone.
    /// Also covers hidden folders and packages, which are never sorted inside whatever the rules say.
    /// Both URLs need real paths (`URL.realFolder`); a folder outside the root counts as protected.
    func protects(_ folder: URL, under root: URL) -> Bool {
        if skipsRoot(root) { return true }
        let rootPath = root.path, path = folder.path
        if path == rootPath { return false }
        guard path.hasPrefix(rootPath + "/") else { return true }
        var current = root
        for part in path.dropFirst(rootPath.count).split(separator: "/") {
            current.append(path: String(part), directoryHint: .isDirectory)
            // A link could lead into a protected folder, so nothing goes through one.
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: current.path)) != nil { return true }
            current = current.realFolder // the name as it is on disk: "Code" may really be a project called "code"
            if part.hasPrefix(".") || skipsFolder(current) { return true }
            if (try? current.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
        }
        return false
    }

    /// `hiddenOnly` is for folders Tuckaway files things into: a loose package.json it moved there
    /// doesn't make them a project, but a .git does, since Tuckaway never moves hidden files.
    private func hasMarker(_ folder: URL, hiddenOnly: Bool) -> Bool {
        guard !markers.isEmpty, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        return names.contains { (!hiddenOnly || $0.hasPrefix(".")) && markers.match($0) }
    }

    /// Name patterns. `*` is any text and `?` any one character; upper and lower case are the same.
    private struct Names: Hashable, Sendable {
        private let exact: Set<String>
        private let wildcards: Set<[Character]>

        init(_ patterns: [String]) {
            let all = Set(patterns.map(Self.fold))
            exact = all.filter { !$0.contains("*") && !$0.contains("?") }
            wildcards = Set(all.subtracting(exact).map(Array.init))
        }

        var isEmpty: Bool { exact.isEmpty && wildcards.isEmpty }

        func match(_ name: String) -> Bool {
            if isEmpty { return false }
            let name = Self.fold(name)
            return exact.contains(name) || wildcards.contains { Self.matches(Array(name), $0) }
        }

        /// Not NSPredicate's LIKE, which crashes on a stray backslash, or fnmatch, which fails on accents.
        /// On a mismatch it only retries from the last `*`, so no pattern can make it slow.
        private static func matches(_ name: [Character], _ pattern: [Character]) -> Bool {
            var n = 0, p = 0
            var retry: (n: Int, p: Int)?
            while n < name.count {
                if p < pattern.count, pattern[p] == "*" {
                    p += 1
                    retry = (n, p)
                } else if p < pattern.count, pattern[p] == "?" || pattern[p] == name[n] {
                    n += 1
                    p += 1
                } else if let last = retry {
                    n = last.n + 1
                    p = last.p
                    retry = (n, p)
                } else {
                    return false
                }
            }
            return pattern[p...].allSatisfy { $0 == "*" }
        }

        private static func fold(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }
    }
}

extension URL {
    /// The folder with links resolved, so paths from FSEvents, Finder and bookmarks compare equal (e.g. /private/var).
    /// `resolvingSymlinksInPath()` would strip /private.
    var realFolder: URL {
        let real = realpath(path, nil)
        defer { free(real) }
        return URL(filePath: real.map { String(cString: $0) } ?? path, directoryHint: .isDirectory)
    }
}

/// Finds and saves rule files: the ones shipped with the app, and the user's own in Application Support/Rules.
enum RuleStore {
    struct Entry: Identifiable, Hashable, Sendable {
        let id: String
        let file: URL
        let isBuiltIn: Bool
        let result: Result<SkipRule, SkipRule.Problem>

        var rule: SkipRule? { try? result.get() }
        var name: String { rule?.name ?? file.deletingPathExtension().lastPathComponent }
    }

    private static let folder = URL.applicationSupportDirectory.appending(path: "Rules", directoryHint: .isDirectory)

    static func load() -> [Entry] {
        let builtIn = Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
        return builtIn.map { entry($0, isBuiltIn: true) }.sorted { $0.name < $1.name }
            + files(in: folder).map { entry($0, isBuiltIn: false) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func entry(_ file: URL, isBuiltIn: Bool) -> Entry {
        let result: Result<SkipRule, SkipRule.Problem>
        do {
            result = .success(try SkipRule.parse(Data(contentsOf: file)))
        } catch {
            result = .failure(error as? SkipRule.Problem ?? .init(message: "The file can't be opened."))
        }
        return Entry(id: (isBuiltIn ? "builtin/" : "user/") + file.lastPathComponent, file: file, isBuiltIn: isBuiltIn, result: result)
    }

    /// Saves over `file`, or as a new file named after the rule. Returns the saved entry.
    static func save(_ rule: SkipRule, to file: URL?) throws -> Entry {
        try rule.validate()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = file ?? newFile(for: rule.name)
        let data = try rule.encoded()
        _ = try SkipRule.parse(data) // never save a file that can't be read back, since that pauses sorting
        try data.write(to: file, options: .atomic)
        return entry(file, isBuiltIn: false)
    }

    private static func files(in folder: URL) -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
            return [folder] // shows up as a rule that can't be read, which pauses sorting
        }
        return all.filter { $0.pathExtension.lowercased() == "json" }
    }

    private static func newFile(for name: String) -> URL {
        let safe = String(name.map { "/:.".contains($0) || $0.isNewline ? "-" : $0 }.prefix(60))
        var file = folder.appending(path: "\(safe).json")
        var n = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appending(path: "\(safe) \(n).json")
            n += 1
        }
        return file
    }
}
