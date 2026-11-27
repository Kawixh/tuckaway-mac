// Self-check for the organizer and scanner. Run: Checks/run.sh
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
let stats = FolderScanner.scan(root)
assert(stats.files == 12 && stats.folders == 10, "scanner counts files and folders, got \(stats.files) files, \(stats.folders) folders")
assert(stats.categories[.images]?.files == 4 && stats.categories[.images]!.bytes >= 5000, "scanner tallies categories")
assert(stats.categories[.other]?.files == 2, "partial downloads count as other")
print("Scanner checks passed")
