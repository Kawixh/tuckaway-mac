// Self-check for the organizer, scanner and AI sorting helpers. Run: Checks/run.sh
import Foundation

let fm = FileManager.default
let root = fm.temporaryDirectory.appending(path: "tuckaway-check-\(UUID().uuidString)")
defer { try? fm.removeItem(at: root) }
func touch(_ path: String) {
    let url = root.appending(path: path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data().write(to: url)
}
func exists(_ path: String) -> Bool { fm.fileExists(atPath: root.appending(path: path).path) }

for f in ["a.png", "b.pdf", "c.zip", "d.swift", "e.mov", "f.mp3", "g.dmg", "noext", "h.crdownload", "sub/i.jpg", "Images/a.png"] { touch(f) }
let later = Date.now.addingTimeInterval(60) // pretend files have settled

// Dry run moves nothing.
let dry = Organizer.organize(root, deep: false, dryRun: true, now: later)
assert(dry.moves.count == 8 && exists("a.png"), "dry run must not move")
assert(dry.moves.first { $0.source.lastPathComponent == "a.png" }?.destination.lastPathComponent == "a 2.png", "collision gets a new name")

// Fresh files wait.
assert(Organizer.organize(root, deep: false, dryRun: true).deferred, "recent files are deferred")

// This folder only.
_ = Organizer.organize(root, deep: false, dryRun: false, now: later)
for p in ["Images/a 2.png", "Images/a.png", "Documents/b.pdf", "Archives/c.zip", "Code/d.swift", "Videos/e.mov", "Audio/f.mp3", "Installers/g.dmg", "Other/noext", "h.crdownload", "sub/i.jpg"] {
    assert(exists(p), "missing \(p)")
}
assert(Organizer.organize(root, deep: false, dryRun: false, now: later).moves.isEmpty, "second pass is a no-op")

// Deep reaches subfolders but never re-sorts category folders.
let deep = Organizer.organize(root, deep: true, dryRun: false, now: later)
assert(deep.moves.count == 1 && exists("sub/Images/i.jpg"), "deep organizes subfolders")
print("Organizer checks passed")

// Scanner counts every file and folder below the root.
try! Data(count: 5000).write(to: root.appending(path: "Images/big.png"))
let stats = FolderScanner.scan(root)!
assert(stats.files == 12 && stats.folders == 10, "scanner counts files and folders, got \(stats.files) files, \(stats.folders) folders")
assert(stats.categories[.images]?.files == 4 && stats.categories[.images]!.bytes >= 5000, "scanner tallies categories")
assert(stats.categories[.other]?.files == 2, "partial downloads count as other")
let locked = root.appending(path: "locked")
try! fm.createDirectory(at: locked, withIntermediateDirectories: false, attributes: [.posixPermissions: 0])
assert(FolderScanner.scan(locked) == nil, "an unreadable folder is an error, not an empty one")
try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
print("Scanner checks passed")


// AI placements: folder names are made safe, and bad ones fall back to the category.
assert(AISorter.clean(" Taxes/2025: ") == "Taxes-2025", "slashes and colons become dashes")
assert(AISorter.clean("..") == nil && AISorter.clean("") == nil, "empty and dot names are refused")
assert(AISorter.clean("Taxes}, {") == "Taxes", "JSON debris is stripped")
assert(AISorter.folder(for: .documents, pick: "Invoices", style: .subfolders) == "Documents/Invoices", "subfolders sit inside the category")
assert(AISorter.folder(for: .documents, pick: "Taxes", style: .ownFolders) == "Taxes", "own folders are top level")
assert(AISorter.folder(for: .images, pick: "../..", style: .ownFolders) == "Images", "unusable names fall back to the category")
assert(AISorter.folder(for: .installers, pick: "Installer", style: .subfolders) == "Installers", "type names are not subfolders")
assert(AISorter.parse("Sure! {\"files\":[{\"index\":0,\"folder\":\"Receipts\"}]} done") == [0: "Receipts"], "JSON is found inside chatter")
assert(AISorter.parse("no json").isEmpty, "unreadable replies give nothing")
let matched = AISorter.match([("W2_2025", "Taxes"), ("zoom.PKG", "Apps")], to: ["Zoom.pkg", "notes.txt", "W2_2025.pdf"])
assert(matched == [0: "Apps", 2: "Taxes"], "answers match by name, with or without extension, and missing ones stay empty")

// AI moves: a marked folder is never sorted again, even in deep mode.
touch("ai/scan_001.pdf")
let ai = root.appending(path: "ai")
let file = ai.appending(path: "scan_001.pdf")
let aiMoves = Organizer.move([(file, ai.appending(path: "Taxes 2025"))], dryRun: false, markFolders: true)
assert(aiMoves.count == 1 && exists("ai/Taxes 2025/scan_001.pdf"), "AI folder gets the file")
assert(Organizer.isSorted(ai.appending(path: "Taxes 2025")), "AI folder is marked")
assert(Organizer.candidates(in: ai, deep: true, now: later).files.isEmpty, "deep mode skips marked folders")
assert(Organizer.existingFolders(in: ai, style: .ownFolders) == ["Taxes 2025"], "existing folders are offered to the AI")

// AI can re-sort files already in a type folder; files placed where they already are don't move.
touch("typed/Documents/w2.pdf")
let typed = root.appending(path: "typed")
let inType = Organizer.candidates(in: typed, deep: false, includeTypeFolders: true, now: later).files
assert(inType.count == 1 && inType[0].base.lastPathComponent == "typed", "files in type folders are offered with the folder above as base")
assert(Organizer.candidates(in: typed, deep: false, now: later).files.isEmpty, "sorting by type leaves type folders alone")
let w2 = typed.appending(path: "Documents/w2.pdf")
assert(Organizer.move([(w2, typed.appending(path: "Documents"))], dryRun: true, markFolders: false).isEmpty, "a file already in place isn't renamed")
assert(Organizer.move([(w2, typed.appending(path: "Documents/Taxes"))], dryRun: true, markFolders: false).count == 1, "re-sorting into a subfolder moves it")
print("AI sorting checks passed")

// Loop detector: warns once at the limit, stays quiet, then reports what it skipped.
var repeats = RepeatCounter()
let t0 = Date.now
let verdicts = (1...60).map { _ in repeats.hit("a", at: t0) }
assert(verdicts[48] == .log(skipped: 0) && verdicts[49] == .loop && verdicts[50...].allSatisfy { $0 == .skip }, "warns once at the limit")
assert(repeats.hit("b", at: t0) == .log(skipped: 0), "other keys are unaffected")
assert(repeats.hit("a", at: t0 + 6) == .log(skipped: 10), "reports skipped repeats in the next window")
assert(repeats.hit("a", at: t0 + 12) == .log(skipped: 0), "slow repeats aren't a loop")
print("Trace checks passed")
