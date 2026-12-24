import Foundation

/// Works out what Tuckaway would do to a folder with given settings, without moving anything.
enum Preview {
    struct Plan: Sendable {
        let root: URL
        let moves: [Move]
        /// Loose files found; more than `moves` when AI only looked at the first few.
        let fileCount: Int
        let usedAI: Bool
    }

    enum Stage: Sendable {
        case reading
        case asking(String)
    }

    /// AI previews stop here so a big folder doesn't turn into hundreds of requests.
    static let aiLimit = 60

    static func plan(
        for folder: WatchedFolder, ai: AIConfig, apiKey: String, stage: @Sendable (Stage) async -> Void
    ) async throws -> Plan {
        let done = Trace.begin()
        defer { done("") }
        var stale = false
        let url = try URL(resolvingBookmarkData: folder.bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale)
        guard url.startAccessingSecurityScopedResource() else {
            throw OpenRouter.Failure(message: WatchedFolder.unreadableMessage)
        }
        defer { url.stopAccessingSecurityScopedResource() }

        await stage(.reading)
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else {
            throw OpenRouter.Failure(message: WatchedFolder.unreadableMessage)
        }
        // Every file counts as settled here: a preview should show files that are still arriving too.
        let usedAI = ai.isOn && folder.aiSort != nil
        let files = await Task.detached(priority: .userInitiated) {
            Organizer.candidates(in: url, deep: folder.depth == .deep, includeTypeFolders: usedAI, now: .distantFuture).files
        }.value

        var placements = files.map { (file: $0.url, folder: $0.base.appending(path: $0.category.rawValue, directoryHint: .isDirectory)) }
        if usedAI, let sort = folder.aiSort {
            await stage(.asking(ai.provider == .apple ? "Apple Intelligence" : ai.model?.shortName ?? "the model"))
            placements = []
            let sample = files.prefix(aiLimit)
            for (base, group) in Dictionary(grouping: sample, by: \.base) {
                try Task.checkCancellation()
                let existing = Organizer.existingFolders(in: base, style: sort.style)
                placements += try await AISorter.place(Array(group), existing: existing, sort: sort, config: ai, apiKey: apiKey)
            }
        }
        try Task.checkCancellation()
        let moves = Organizer.move(placements, dryRun: true, markFolders: false)
        return Plan(root: url, moves: moves, fileCount: files.count, usedAI: usedAI)
    }
}
