import Foundation

struct WatchedFolder: Codable, Hashable, Identifiable, Sendable {
    enum Depth: String, Codable, Sendable {
        case thisFolderOnly
        case deep
    }

    let id: UUID
    let path: String
    /// Security-scoped bookmark, so the sandboxed app keeps access across launches.
    let bookmark: Data
    var depth: Depth

    var name: String { URL(filePath: path).lastPathComponent }
}
