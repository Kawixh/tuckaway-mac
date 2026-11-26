import Foundation
import UniformTypeIdentifiers

/// The folder a file belongs in. The raw value is the folder name.
enum Category: String, CaseIterable, Sendable {
    case images = "Images"
    case videos = "Videos"
    case audio = "Audio"
    case documents = "Documents"
    case archives = "Archives"
    case installers = "Installers"
    case code = "Code"
    case other = "Other"

    static let folderNames = Set(allCases.map(\.rawValue))

    /// Extensions of files that are still downloading.
    private static let partialExtensions: Set<String> = ["download", "crdownload", "part", "partial", "tmp"]

    /// Returns nil for files that should be left alone.
    init?(fileURL url: URL) {
        let ext = url.pathExtension.lowercased()
        if Self.partialExtensions.contains(ext) { return nil }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else {
            self = .other
            return
        }
        func any(_ types: UTType?...) -> Bool { types.contains { $0.map(type.conforms(to:)) ?? false } }

        // Order matters: code is also text, installers are also archives.
        if any(.diskImage, .applicationBundle, UTType("com.apple.installer-package-archive")) {
            self = .installers
        } else if any(.image) {
            self = .images
        } else if any(.movie) {
            self = .videos
        } else if any(.audio) {
            self = .audio
        } else if any(.archive) {
            self = .archives
        } else if any(.sourceCode, .script) {
            self = .code
        } else if any(.content, .compositeContent) {
            self = .documents
        } else {
            self = .other
        }
    }
}
