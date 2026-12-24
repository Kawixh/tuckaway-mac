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
    /// Set when AI sorting is on for this folder.
    var aiSort: AISort?

    struct AISort: Codable, Hashable, Sendable {
        enum Style: String, Codable, Sendable {
            /// Keep the fixed categories and add AI-named folders inside them, e.g. Documents/Invoices.
            case subfolders
            /// AI names the top-level folders itself, e.g. Taxes 2025.
            case ownFolders
        }

        var style = Style.subfolders
        /// Also send the start of each file's text, not just its name.
        var readsContents = false
    }

    static let unreadableMessage = "Tuckaway can't read this folder. Allow it in System Settings → Privacy & Security → Files & Folders, then reopen Tuckaway. If that doesn't help, remove the folder and add it again."

    var name: String { URL(filePath: path).lastPathComponent }
}

extension WatchedFolder {
    /// Folders saved before a setting existed get its default instead of failing to load.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        path = try values.decode(String.self, forKey: .path)
        bookmark = try values.decode(Data.self, forKey: .bookmark)
        depth = try values.decode(Depth.self, forKey: .depth)
        aiSort = try values.decodeIfPresent(AISort.self, forKey: .aiSort)
    }
}
