import AppKit
import Observation

/// App-wide state. Cheap UI bookkeeping only; all file work happens in `Engine`.
@MainActor @Observable
final class AppModel {
    struct Activity: Identifiable {
        let id = UUID()
        let fileName: String
        let category: String
        /// Where to reveal the file: its new spot, or its current spot after a dry run.
        let revealPath: String
        let dryRun: Bool
    }

    var folders: [WatchedFolder] {
        didSet { save(); sync() }
    }

    var dryRun: Bool {
        didSet { UserDefaults.standard.set(dryRun, forKey: Keys.dryRun); sync() }
    }

    var ai: AIConfig {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(ai), forKey: Keys.ai); sync() }
    }

    var openRouterKey: String {
        didSet { Keychain.write(openRouterKey, for: Keys.openRouterKey); sync() }
    }

    /// The last AI failure per folder, cleared when the AI next answers.
    private(set) var aiErrors: [UUID: String] = [:]

    /// Newest first, capped so memory stays flat no matter how long the app runs.
    private(set) var activity: [Activity] = []
    private static let activityLimit = 50

    @ObservationIgnored private let engine = Engine()

    private enum Keys {
        static let folders = "folders"
        static let dryRun = "dryRun"
        static let ai = "ai"
        static let openRouterKey = "openrouter-api-key"
    }

    init() {
        let defaults = UserDefaults.standard
        folders = defaults.data(forKey: Keys.folders)
            .flatMap { try? JSONDecoder().decode([WatchedFolder].self, from: $0) } ?? []
        dryRun = defaults.bool(forKey: Keys.dryRun)
        ai = defaults.data(forKey: Keys.ai).flatMap { try? JSONDecoder().decode(AIConfig.self, from: $0) } ?? AIConfig()
        openRouterKey = Keychain.read(Keys.openRouterKey)
        sync()

        Task { [weak self, reports = engine.reports] in
            for await report in reports { self?.record(report) }
        }
    }

    var statusText: String {
        switch folders.count {
        case 0: "No folders yet"
        case 1: "Watching 1 folder"
        case let n: "Watching \(n) folders"
        }
    }

    func organizeNow() {
        engine.organizeAll()
    }

    func add(_ urls: [URL]) {
        for url in urls where !folders.contains(where: { $0.path == url.path }) {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            guard let bookmark = try? url.bookmarkData(options: .withSecurityScope) else { continue }
            folders.append(WatchedFolder(id: UUID(), path: url.path, bookmark: bookmark, depth: .thisFolderOnly))
        }
    }

    func remove(_ folder: WatchedFolder) {
        folders.removeAll { $0.id == folder.id }
    }

    func reveal(_ item: Activity) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: item.revealPath)])
    }

    private func record(_ report: Engine.Report) {
        switch report.ai {
        case .ok: aiErrors[report.folderID] = nil
        case .failed(let message): aiErrors[report.folderID] = message
        case nil: break
        }
        let latest = report.moves.suffix(Self.activityLimit).reversed().map { move in
            Activity(
                fileName: move.source.lastPathComponent,
                category: move.destination.deletingLastPathComponent().lastPathComponent,
                revealPath: (report.dryRun ? move.source : move.destination).path,
                dryRun: report.dryRun
            )
        }
        activity = Array((latest + activity).prefix(Self.activityLimit))
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: Keys.folders)
    }

    private func sync() {
        engine.update(folders: folders, dryRun: dryRun, ai: ai, apiKey: openRouterKey)
    }
}
