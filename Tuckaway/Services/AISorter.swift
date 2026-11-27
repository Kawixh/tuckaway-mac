import Foundation
import FoundationModels
import PDFKit
import UniformTypeIdentifiers

/// Asks a language model which folder each file belongs in.
enum AISorter {
    /// Files per request. Apple's on-device model has a small context, so batches stay small for both.
    private static let batchSize = 20
    private static let batchSizeWithText = 6
    private static let snippetLength = 300

    /// Returns each file with the folder to move it into, relative to the file's own folder.
    static func place(
        _ files: [Organizer.Candidate], existing: [String], sort: WatchedFolder.AISort, config: AIConfig, apiKey: String
    ) async throws -> [(file: URL, folder: String)] {
        var placements: [(file: URL, folder: String)] = []
        let size = sort.readsContents ? batchSizeWithText : batchSize
        for start in stride(from: 0, to: files.count, by: size) {
            try Task.checkCancellation()
            let batch = Array(files[start..<min(start + size, files.count)])
            let prompt = prompt(for: batch, existing: existing, readsContents: sort.readsContents)
            let picks = try await ask(prompt, style: sort.style, config: config, apiKey: apiKey)
            for (index, file) in batch.enumerated() {
                placements.append((file.url, folder(for: file.category, pick: picks[index], style: sort.style)))
            }
        }
        return placements
    }

    /// Nil when Apple's model is ready, otherwise why it isn't.
    static var appleStatus: String? {
        guard #available(macOS 26, *) else { return "Needs macOS 26 or later." }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings."
        case .unavailable(.deviceNotEligible): return "This Mac can't run Apple Intelligence."
        case .unavailable(.modelNotReady): return "Apple Intelligence is still downloading."
        case .unavailable: return "Apple Intelligence isn't available."
        }
    }

    // MARK: - Prompt and reply

    private static let typeNames = Category.allCases.map(\.rawValue).formatted(.list(type: .or))

    static func instructions(for style: WatchedFolder.AISort.Style) -> String {
        let task = switch style {
        case .subfolders:
            "Each file is already in a type folder such as Images or Documents. Pick a more specific folder inside it, based on what the file is about."
        case .ownFolders:
            "Pick a folder based on what the file is about or what it is for, not its file type."
        }
        return """
        You sort files into folders. \(task)
        Name each folder after the file's own subject. For example, a W-2 goes in Taxes, a boarding pass in Travel, a vet bill in Pets.
        Never use a file type as the folder name: not \(typeNames).
        Folder names are 1 to 3 plain words in Title Case, plural where it reads naturally (Invoices, Recipes), with no slashes. \
        Reuse an existing folder when one fits, and give similar files the same folder.
        Reply with one entry for every file, using the file's number as its index.
        """
    }

    static func prompt(for files: [Organizer.Candidate], existing: [String], readsContents: Bool) -> String {
        var lines = ["Existing folders:"]
        lines += existing.isEmpty ? ["(none)"] : existing.prefix(80).map { "- \($0)" }
        lines += ["", "Files:"]
        for (index, file) in files.enumerated() {
            lines.append("\(index). \(file.url.lastPathComponent) [\(file.category.rawValue)]")
            if readsContents, let text = snippet(of: file.url) { lines.append("   Text: \(text)") }
        }
        return lines.joined(separator: "\n")
    }

    /// Reads `{"files": [{"index": 0, "folder": "Invoices"}]}`, tolerating text around the JSON.
    static func parse(_ reply: String) -> [Int: String] {
        struct Plan: Decodable {
            struct Entry: Decodable { let index: Int; let folder: String }
            let files: [Entry]
        }
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let plan = try? JSONDecoder().decode(Plan.self, from: Data(reply[start...end].utf8))
        else { return [:] }
        return Dictionary(plan.files.map { ($0.index, $0.folder) }, uniquingKeysWith: { first, _ in first })
    }

    /// The model's folder name made safe for disk, under the category when the style asks for it.
    /// Falls back to the plain category when the name is unusable.
    static func folder(for category: Category, pick: String?, style: WatchedFolder.AISort.Style) -> String {
        // A type name as the answer ("Documents/Documents") means the model had no better idea.
        guard let name = pick.flatMap(clean), !isTypeName(name) else { return category.rawValue }
        return style == .subfolders ? "\(category.rawValue)/\(name)" : name
    }

    /// "Documents", "document" and "Installer" all just name a file type.
    private static func isTypeName(_ name: String) -> Bool {
        let word = name.lowercased()
        return Category.allCases.contains { word == $0.rawValue.lowercased() || word + "s" == $0.rawValue.lowercased() }
    }

    /// One path component: no slashes or colons, no leading dots or dashes, nothing empty or absurdly long.
    static func clean(_ name: String) -> String? {
        let flat = name.replacing("/", with: "-").replacing(":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
        return flat.isEmpty || flat.count > 60 ? nil : flat
    }

    private static var schema: [String: Any] { [
        "type": "object",
        "properties": ["files": [
            "type": "array",
            "items": [
                "type": "object",
                "properties": ["index": ["type": "integer"], "folder": ["type": "string"]],
                "required": ["index", "folder"],
                "additionalProperties": false,
            ],
        ]],
        "required": ["files"],
        "additionalProperties": false,
    ] }

    private static func ask(_ prompt: String, style: WatchedFolder.AISort.Style, config: AIConfig, apiKey: String) async throws -> [Int: String] {
        let picks: [Int: String]
        switch config.provider {
        case .apple:
            guard #available(macOS 26, *) else { throw OpenRouter.Failure(message: "Apple Intelligence needs macOS 26 or later.") }
            if let status = appleStatus { throw OpenRouter.Failure(message: status) }
            let session = LanguageModelSession(instructions: instructions(for: style))
            let plan = try await session.respond(to: prompt, generating: ApplePlan.self).content
            picks = Dictionary(plan.files.map { ($0.index, $0.folder) }, uniquingKeysWith: { first, _ in first })
        case .openRouter:
            guard !apiKey.isEmpty else { throw OpenRouter.Failure(message: "Add your OpenRouter API key in Settings → General.") }
            let reply = try await OpenRouter.complete(system: instructions(for: style), user: prompt, schema: schema, config: config, apiKey: apiKey)
            picks = parse(reply)
        }
        // An empty plan means the reply was unusable; failing lets the engine retry instead of filing everything by type.
        guard !picks.isEmpty else { throw OpenRouter.Failure(message: "The model's reply couldn't be read.") }
        return picks
    }

    /// The first few hundred characters of a PDF's first page or a text file.
    private static func snippet(of url: URL) -> String? {
        let text: String?
        if url.pathExtension.lowercased() == "pdf" {
            text = PDFDocument(url: url)?.page(at: 0)?.string
        } else if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .text) {
            let handle = try? FileHandle(forReadingFrom: url)
            defer { try? handle?.close() }
            text = (try? handle?.read(upToCount: 2048)).map { String(decoding: $0, as: UTF8.self) }
        } else {
            text = nil
        }
        let flat = text?.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(snippetLength)
        return flat.flatMap { $0.isEmpty ? nil : String($0) }
    }
}

@available(macOS 26, *)
@Generable
private struct ApplePlan {
    @Guide(description: "One entry for every file")
    var files: [ApplePlacement]
}

@available(macOS 26, *)
@Generable
private struct ApplePlacement {
    @Guide(description: "The file's number from the list")
    var index: Int
    @Guide(description: "Folder name, 1 to 3 words")
    var folder: String
}
