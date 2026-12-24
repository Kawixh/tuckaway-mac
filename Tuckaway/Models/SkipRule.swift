import Foundation

/// One shareable rule file: names of things Tuckaway must leave alone. A rule can only skip, never move or run anything.
/// The format is documented in RULES.md.
struct SkipRule: Codable, Hashable, Sendable {
    static let currentVersion = 1
    private static let sizeLimit = 64 * 1024
    /// Every name is compared with every pattern, so a huge shared rule would slow sorting down.
    private static let patternLimit = 200

    var version = currentVersion
    var name = ""
    var description: String?
    /// Skip folders with these names, or at these paths inside the watched folder.
    var foldersNamed: [String] = []
    /// Skip folders that directly contain something with one of these names.
    var foldersContaining: [String] = []
    /// Skip loose files with these names, or at these paths inside the watched folder.
    var filesNamed: [String] = []

    struct Problem: LocalizedError, Hashable {
        let message: String
        var errorDescription: String? { message }
    }

    var patterns: [String] { foldersNamed + foldersContaining + filesNamed }

    /// Reads a rule file strictly: a typo that quietly protected nothing would be worse than an error.
    static func parse(_ data: Data) throws(Problem) -> SkipRule {
        guard data.count <= sizeLimit else { throw Problem(message: "The file is too big to be a skip rule.") }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem(message: "The file isn't valid JSON.")
        }
        guard let version = object["version"] as? Int else { throw Problem(message: "The rule has no version. Add \"version\": 1.") }
        guard version == currentVersion else { throw Problem(message: "This rule needs a newer version of Tuckaway.") }
        let known = Set(CodingKeys.allCases.map(\.stringValue))
        if let unknown = object.keys.filter({ !known.contains($0) }).min() {
            throw Problem(message: "Tuckaway doesn't know the field \"\(unknown)\".")
        }
        guard let rule = try? JSONDecoder().decode(SkipRule.self, from: data) else {
            throw Problem(message: "A field has the wrong type. Names go in lists of text, like [\"node_modules\"].")
        }
        try rule.validate()
        return rule
    }

    func validate() throws(Problem) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem(message: "The rule needs a name.") }
        guard !patterns.isEmpty else { throw Problem(message: "The rule doesn't skip anything yet. Add at least one name.") }
        guard patterns.count <= Self.patternLimit else { throw Problem(message: "The rule has more than \(Self.patternLimit) names.") }
        for pattern in patterns {
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { throw Problem(message: "The rule contains an empty name.") }
            if trimmed != pattern { throw Problem(message: "\"\(pattern)\" starts or ends with a space, so it wouldn't match.") }
        }
        if let path = foldersContaining.first(where: { $0.contains("/") }) {
            throw Problem(message: "\"\(path)\" is a path. Folders containing only takes names.")
        }
        for path in foldersNamed + filesNamed where path.contains("/") {
            // A path that can never match would quietly protect nothing.
            if ["~", "/Users/", "/Volumes/"].contains(where: path.hasPrefix) {
                throw Problem(message: "\"\(path)\" starts outside the watched folder. Start inside it, like Work/Clients.")
            }
            let parts = path.trimmingPrefix("/").split(separator: "/", omittingEmptySubsequences: false)
            let names = parts.last == "" ? parts.dropLast() : parts[...]
            if names.isEmpty || names.contains(where: { ["", ".", ".."].contains($0) }) {
                throw Problem(message: "\"\(path)\" isn't a path Tuckaway can match. Write it like Work/Clients.")
            }
        }
        if let path = filesNamed.first(where: { $0.hasSuffix("/") }) {
            throw Problem(message: "\"\(path)\" ends with a slash, so it's a folder. Use Folders named for it.")
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version, name, description, foldersNamed, foldersContaining, filesNamed
    }
}

extension SkipRule {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        name = try values.decode(String.self, forKey: .name)
        description = try values.decodeIfPresent(String.self, forKey: .description)
        foldersNamed = try values.decodeIfPresent([String].self, forKey: .foldersNamed) ?? []
        foldersContaining = try values.decodeIfPresent([String].self, forKey: .foldersContaining) ?? []
        filesNamed = try values.decodeIfPresent([String].self, forKey: .filesNamed) ?? []
    }
}
