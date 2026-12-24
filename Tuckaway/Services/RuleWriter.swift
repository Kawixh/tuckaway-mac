import Foundation

/// Asks the OpenRouter model to turn a description into a skip rule. Only the description is sent, no file or folder names.
enum RuleWriter {
    static func write(_ request: String, config: AIConfig, apiKey: String) async throws -> SkipRule {
        let done = Trace.begin()
        defer { done("") }
        return try parse(await OpenRouter.complete(system: instructions, user: request, schema: schema, config: config, apiKey: apiKey))
    }

    private static let instructions = """
    You write skip rules for a Mac app that sorts loose files into folders. A rule lists what the app must leave alone. \
    It can't move, rename or delete anything.
    Turn the user's description into one rule. Reply with only a JSON object with these fields:
    - name: 1 to 4 plain words.
    - foldersNamed: folders to skip with everything inside, by name.
    - foldersContaining: skip any folder that has a file or folder with this name directly inside. Names only, never paths. \
    Best for projects, which can have any name but always hold the same file, like .git or *.xcodeproj.
    - filesNamed: loose files to skip, by name.
    Names match whole and ignore case. * is any text and ? is any one character, so a file type is *.psd.
    foldersNamed and filesNamed also take paths that start at the watched folder, such as Work/Clients or Work/**/*.pdf, \
    where ** is any number of folders. Use a path only when the user says where something is. Never start one with ~ or /Users.
    Use the real file and folder names that the apps the user mentions create. List only what the user asked for, and leave the other lists empty.
    If the description isn't about leaving files or folders alone, leave all three lists empty.
    """

    private static var schema: [String: Any] {
        let names: [String: Any] = ["type": "array", "items": ["type": "string"]]
        return [
            "type": "object",
            "properties": ["name": ["type": "string"], "foldersNamed": names, "foldersContaining": names, "filesNamed": names],
            "required": ["name", "foldersNamed", "foldersContaining", "filesNamed"],
            "additionalProperties": false,
        ]
    }

    /// Reads the rule, tolerating text around the JSON, and refuses one that couldn't be saved.
    static func parse(_ reply: String) throws -> SkipRule {
        struct Answer: Decodable {
            var name: String?
            var foldersNamed, foldersContaining, filesNamed: [String]?
        }
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let answer = try? JSONDecoder().decode(Answer.self, from: Data(reply[start...end].utf8))
        else { throw OpenRouter.Failure(message: "The model's reply couldn't be read. Try again.") }

        func clean(_ names: [String]?) -> [String] {
            (names ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        let name = answer.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rule = SkipRule(
            name: name.isEmpty ? "New rule" : name, foldersNamed: clean(answer.foldersNamed),
            foldersContaining: clean(answer.foldersContaining), filesNamed: clean(answer.filesNamed)
        )
        guard !rule.patterns.isEmpty else {
            throw OpenRouter.Failure(message: "The model found nothing to skip in that. Say which files, folders or apps to leave alone.")
        }
        try rule.validate()
        return rule
    }
}
