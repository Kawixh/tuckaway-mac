import AppKit
import Observation

/// App-wide state. Cheap UI bookkeeping only; all file work happens in `Engine`.
@MainActor @Observable
final class AppModel {
    struct Activity: Identifiable {
        let id = UUID()
        let fileName: String
        let category: String
        let revealPath: String
    }

    var folders: [WatchedFolder] {
        didSet { save(); sync() }
    }

    var ai: AIConfig {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(ai), forKey: Keys.ai); sync() }
    }

    var openRouterKey: String {
        didSet { Keychain.write(openRouterKey, for: Keys.openRouterKey); sync() }
    }

    /// Every rule file found, including ones that are off or can't be read.
    private(set) var rules: [RuleStore.Entry] = []

    /// Only what's off is stored, so losing this setting turns protection on, not off.
    private(set) var disabledRules: Set<String> {
        didSet { UserDefaults.standard.set(disabledRules.sorted(), forKey: Keys.disabledRules) }
    }

    /// The last AI failure per folder, cleared when the AI next answers.
    private(set) var aiErrors: [UUID: String] = [:]

    /// Newest first, capped so memory stays flat no matter how long the app runs.
    private(set) var activity: [Activity] = []
    private static let activityLimit = 50

    @ObservationIgnored private let engine = Engine()

    private enum Keys {
        static let folders = "folders"
        /// The old dry run setting, replaced by previews. Removed on launch.
        static let legacyDryRun = "dryRun"
        static let ai = "ai"
        static let disabledRules = "disabledRules"
        static let openRouterKey = "openrouter-api-key"
    }

    init() {
        Trace.start()
        let defaults = UserDefaults.standard
        folders = defaults.data(forKey: Keys.folders)
            .flatMap { try? JSONDecoder().decode([WatchedFolder].self, from: $0) } ?? []
        ai = defaults.data(forKey: Keys.ai).flatMap { try? JSONDecoder().decode(AIConfig.self, from: $0) } ?? AIConfig()
        openRouterKey = Keychain.read(Keys.openRouterKey)
        disabledRules = Set(defaults.stringArray(forKey: Keys.disabledRules) ?? [])
        rules = RuleStore.load()
        defaults.removeObject(forKey: Keys.legacyDryRun)
        sync()

        Task { [weak self, reports = engine.reports] in
            for await report in reports { self?.record(report) }
        }
    }

    var statusText: String {
        if skipRules.isPaused { return "Paused: a skip rule can't be read" }
        return switch folders.count {
        case 0: "No folders yet"
        case 1: "Watching 1 folder"
        case let n: "Watching \(n) folders"
        }
    }

    func organizeNow() {
        Trace.call()
        engine.organizeAll()
    }

    /// A folder ready to preview and add, or nil if it's already watched or can't be bookmarked.
    func newFolder(at url: URL) -> WatchedFolder? {
        Trace.call()
        guard !folders.contains(where: { $0.path == url.path }) else { return nil }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope) else { return nil }
        return WatchedFolder(id: UUID(), path: url.path, bookmark: bookmark, depth: .thisFolderOnly)
    }

    func remove(_ folder: WatchedFolder) {
        Trace.call()
        folders.removeAll { $0.id == folder.id }
    }

    func reveal(_ item: Activity) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: item.revealPath)])
    }

    // MARK: - Skip rules

    /// The rules that are on. One that can't be read pauses sorting, since ignoring it could unprotect files.
    var skipRules: SkipRules {
        let active = rules.filter { !disabledRules.contains($0.id) }
        return SkipRules(active.compactMap(\.rule), isPaused: active.contains { $0.rule == nil })
    }

    func reloadRules() {
        Trace.call()
        rules = RuleStore.load()
        sync()
    }

    func setRule(_ entry: RuleStore.Entry, isOn: Bool) {
        if isOn { disabledRules.remove(entry.id) } else { disabledRules.insert(entry.id) }
        sync()
    }

    /// Saves a new rule, or changes `entry`.
    func saveRule(_ rule: SkipRule, replacing entry: RuleStore.Entry?) throws {
        let saved = try RuleStore.save(rule, to: entry?.file)
        if entry == nil { disabledRules.remove(saved.id) } // a new rule is on, even if an old one with this file name was off
        reloadRules()
    }

    func importRule(from url: URL) throws {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        try saveRule(RuleStore.entry(url, isBuiltIn: false).result.get(), replacing: nil)
    }

    func deleteRule(_ entry: RuleStore.Entry) throws {
        try FileManager.default.trashItem(at: entry.file, resultingItemURL: nil)
        disabledRules.remove(entry.id)
        reloadRules()
    }

    private func record(_ report: Engine.Report) {
        Trace.call("\(report.moves.count) moves")
        switch report.ai {
        case .ok: aiErrors[report.folderID] = nil
        case .failed(let message): aiErrors[report.folderID] = message
        case nil: break
        }
        let latest = report.moves.suffix(Self.activityLimit).reversed().map { move in
            Activity(
                fileName: move.source.lastPathComponent,
                category: move.destination.deletingLastPathComponent().lastPathComponent,
                revealPath: move.destination.path
            )
        }
        activity = Array((latest + activity).prefix(Self.activityLimit))
    }

    private func save() {
        Trace.call()
        UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: Keys.folders)
    }

    private func sync() {
        Trace.call()
        engine.update(folders: folders, ai: ai, apiKey: openRouterKey, rules: skipRules)
    }
}
