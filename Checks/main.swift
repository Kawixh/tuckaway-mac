// Self-check for the organizer, scanner and AI sorting helpers. Run: Checks/run.sh
import Foundation

let fm = FileManager.default
let temporary = fm.temporaryDirectory.appending(path: "tuckaway-check-\(UUID().uuidString)")
try! fm.createDirectory(at: temporary, withIntermediateDirectories: true)
let root = temporary.realFolder
let none = SkipRules([])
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
let dry = Organizer.organize(root, root: root, deep: false, dryRun: true, rules: none, now: later)
assert(dry.moves.count == 8 && exists("a.png"), "dry run must not move")
assert(dry.moves.first { $0.source.lastPathComponent == "a.png" }?.destination.lastPathComponent == "a 2.png", "collision gets a new name")

// Fresh files wait.
assert(Organizer.organize(root, root: root, deep: false, dryRun: true, rules: none).deferred, "recent files are deferred")

// This folder only.
_ = Organizer.organize(root, root: root, deep: false, dryRun: false, rules: none, now: later)
for p in ["Images/a 2.png", "Images/a.png", "Documents/b.pdf", "Archives/c.zip", "Code/d.swift", "Videos/e.mov", "Audio/f.mp3", "Installers/g.dmg", "Other/noext", "h.crdownload", "sub/i.jpg"] {
    assert(exists(p), "missing \(p)")
}
assert(Organizer.organize(root, root: root, deep: false, dryRun: false, rules: none, now: later).moves.isEmpty, "second pass is a no-op")

// Deep reaches subfolders but never re-sorts category folders.
let deep = Organizer.organize(root, root: root, deep: true, dryRun: false, rules: none, now: later)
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
let aiMoves = Organizer.move([(file, ai.appending(path: "Taxes 2025"))], root: root, dryRun: false, markFolders: true, rules: none)
assert(aiMoves.count == 1 && exists("ai/Taxes 2025/scan_001.pdf"), "AI folder gets the file")
assert(Organizer.isSorted(ai.appending(path: "Taxes 2025")), "AI folder is marked")
assert(Organizer.candidates(in: ai, root: ai, deep: true, rules: none, now: later).files.isEmpty, "deep mode skips marked folders")
assert(Organizer.existingFolders(in: ai, root: ai, style: .ownFolders, rules: none) == ["Taxes 2025"], "existing folders are offered to the AI")

// AI can re-sort files already in a type folder; files placed where they already are don't move.
touch("typed/Documents/w2.pdf")
let typed = root.appending(path: "typed")
let inType = Organizer.candidates(in: typed, root: typed, deep: false, includeTypeFolders: true, rules: none, now: later).files
assert(inType.count == 1 && inType[0].base.lastPathComponent == "typed", "files in type folders are offered with the folder above as base")
assert(Organizer.candidates(in: typed, root: typed, deep: false, rules: none, now: later).files.isEmpty, "sorting by type leaves type folders alone")
let w2 = typed.appending(path: "Documents/w2.pdf")
assert(Organizer.move([(w2, typed.appending(path: "Documents"))], root: root, dryRun: true, markFolders: false, rules: none).isEmpty, "a file already in place isn't renamed")
assert(Organizer.move([(w2, typed.appending(path: "Documents/Taxes"))], root: root, dryRun: true, markFolders: false, rules: none).count == 1, "re-sorting into a subfolder moves it")
print("AI sorting checks passed")

// Loop detector: warns once at the limit, stays quiet, then reports what it skipped.
var repeats = RepeatCounter()
let t0 = Date.now
let verdicts = (1...60).map { _ in repeats.hit("a", at: t0) }
assert(verdicts[48] == .log(skipped: 0) && verdicts[49] == .loop && verdicts[50...].allSatisfy { $0 == .skip }, "warns once at the limit")
assert(repeats.hit("b", at: t0) == .log(skipped: 0), "other keys are unaffected")
assert(repeats.hit("a", at: t0 + 6) == .log(skipped: 10), "reports skipped repeats in the next window")
assert(repeats.hit("a", at: t0 + 12) == .log(skipped: 0), "slow repeats aren't a loop")
// Registered defaults are never saved to disk.
UserDefaults.standard.register(defaults: [Trace.Keys.level: Trace.Level.warnings.rawValue])
assert(Trace.logs(.errors) && Trace.logs(.warnings) && !Trace.logs(.info) && !Trace.logs(.debug), "a level includes only the more serious ones")
UserDefaults.standard.register(defaults: [Trace.Keys.isOn: false])
assert(!Trace.logs(.errors), "nothing is logged when logs are off")
print("Trace checks passed")

// Skip rules: every file in Tuckaway/Rules must be valid.
let ruleFiles = try! fm.contentsOfDirectory(at: URL(filePath: "Tuckaway/Rules"), includingPropertiesForKeys: nil)
let builtIn = SkipRules(ruleFiles.map { try! SkipRule.parse(Data(contentsOf: $0)) })
func problem(_ json: String) -> String? {
    do { _ = try SkipRule.parse(Data(json.utf8)); return nil } catch { return error.message }
}
assert(problem(#"{"version":1,"name":"x","foldersNamed":["a"]}"#) == nil, "a minimal rule is valid")
for bad in [#"{"version":1,"name":"x","folderNamed":["a"]}"#, #"{"version":2,"name":"x","foldersNamed":["a"]}"#, #"{"version":1,"name":"x"}"#,
            #"{"version":1,"name":"x","foldersContaining":["a/b"]}"#, #"{"version":1,"name":"x","foldersNamed":[""]}"#, #"{"version":1,"name":"x","foldersNamed":"a"}"#,
            #"{"name":"x","foldersNamed":["a"]}"#, #"{"version":1,"name":"x","foldersNamed":["a "]}"#, "nope"] {
    assert(problem(bad) != nil, "refused: \(bad)")
}
let custom = SkipRule(name: "Mine", foldersNamed: ["Übung*"], filesNamed: ["*.PSD", "odd[1]?.txt", "back\\"])
assert(try! SkipRule.parse(custom.encoded()) == custom, "a saved rule reads back the same")
let mine = SkipRules([custom]), a = URL(filePath: "/a", directoryHint: .isDirectory)
assert(mine.skipsFile(URL(filePath: "/a/Poster.psd"), under: a) && mine.skipsFile(URL(filePath: "/a/odd[1]x.txt"), under: a) && mine.skipsFile(URL(filePath: "/a/back\\"), under: a), "file names match without case, brackets are plain text")
assert(!mine.skipsFile(URL(filePath: "/a/Poster.psd.zip"), under: a) && mine.skipsName(ofFolder: URL(filePath: "/a/U\u{308}bung 1"), under: a), "whole names match, however accents are stored")
for odd in ["*\\", "\\*", "?\\", "*[", "*(", "*'\"%@"] { _ = SkipRules([SkipRule(name: "x", filesNamed: [odd])]).skipsFile(URL(filePath: "/a/b"), under: a) } // must not crash

func matches(_ pattern: String, _ name: String) -> Bool { SkipRules([SkipRule(filesNamed: [pattern])]).skipsFile(URL(filePath: "/a/\(name)"), under: a) }
assert(matches("*", "a") && matches("a*", "a") && matches("*ab", "aab") && matches("a*b*c", "aXbYbZc") && matches("?.txt", "é.txt"), "wildcards match")
assert(!matches("a?", "a") && !matches("*.xcodeproj", "xcodeproj") && !matches("a*b", "abc"), "wildcards don't overmatch")
assert(!matches(String(repeating: "*a", count: 60) + "b", String(repeating: "a", count: 250)), "many wildcards stay fast")

// Paths, as in a .gitignore, start at the watched folder.
func skips(_ pattern: String, _ path: String) -> Bool { SkipRules([SkipRule(foldersNamed: [pattern])]).skipsFolder(a.appending(path: path), under: a) }
for (pattern, path) in [("Work/Clients", "Work/Clients"), ("work/clients/", "Work/Clients"), ("/Work", "Work"), ("node_modules/", "x/y/node_modules"), ("Work/*/drafts", "Work/a/drafts"),
                        ("Work/**/drafts", "Work/drafts"), ("Work/**/drafts", "Work/a/b/drafts"), ("**/b/c*", "a/b/c1"), ("a/**/b/**/c", "a/b/x/b/y/c")] {
    assert(skips(pattern, path), "\(pattern) matches \(path)")
}
for (pattern, path) in [("Work/Clients", "Old/Work/Clients"), ("Work/Clients", "Clients"), ("/Work", "Old/Work"), ("Work/*", "Work"), ("Work/*/drafts", "Work/a/b/drafts"), ("Work/*/drafts", "Work/drafts")] {
    assert(!skips(pattern, path), "\(pattern) doesn't match \(path)")
}
assert(SkipRules([SkipRule(foldersNamed: ["Work/Clients"])]).skipsFolder(URL(filePath: "/b/x"), under: a), "a folder that can't be placed is left alone")
for bad in ["/", "a//b", "../a", "a/./b", "~/Work", "/Users/me/Work"] {
    assert((try? SkipRule(name: "x", foldersNamed: [bad]).validate()) == nil, "refused path: \(bad)")
}
assert((try? SkipRule(name: "x", filesNamed: ["a/"]).validate()) == nil && (try? SkipRule(name: "x", foldersNamed: ["/a/", "**/b", "c/d/"], filesNamed: ["In/**/*.pdf"]).validate()) != nil, "good paths are accepted")
for f in ["p/Work/Clients/deep/a.png", "p/Work/b.png", "p/Old/Work/Clients/c.png", "p/In/x/y/d.pdf", "p/In/x/e.png", "p/f.pdf"] { touch(f) }
let p = root.appending(path: "p", directoryHint: .isDirectory)
let pathRule = SkipRules([SkipRule(name: "x", foldersNamed: ["Work/Clients"], filesNamed: ["In/**/*.pdf"])])
let outside = Organizer.organize(p, root: p, deep: true, dryRun: true, rules: pathRule, now: later).moves.map(\.source.lastPathComponent)
assert(Set(outside) == ["b.png", "c.png", "e.png", "f.pdf"], "paths protect one place only, got \(outside)")
// Events start below the root, and the AI can answer with a protected place.
assert(Organizer.organize(p.appending(path: "Work/Clients/deep"), root: p, deep: true, dryRun: true, rules: pathRule, now: later).moves.isEmpty, "nothing under a protected path is sorted")
assert(Organizer.move([(p.appending(path: "f.pdf"), p.appending(path: "Work/Clients/New"))], root: p, dryRun: true, markFolders: false, rules: pathRule).isEmpty, "nothing moves into a protected path")

// A rule limited to some folders. An unreadable one pauses only the folders it's used in.
func saved(_ name: String, _ text: String) -> RuleStore.Entry {
    let file = root.appending(path: name)
    try! Data(text.utf8).write(to: file)
    return RuleStore.entry(file, isBuiltIn: false)
}
let entries = [saved("psd.json", #"{"version":1,"name":"x","filesNamed":["*.psd"]}"#), saved("bad.json", "nope")]
func limited(_ path: String, _ limits: [String: Set<String>], off: Set<String> = []) -> SkipRules { RuleStore.rules(for: path, from: entries, off: off, limits: limits) }
let psd = URL(filePath: "/a/x.psd"), toA: [String: Set<String>] = ["user/psd.json": ["/a"], "user/bad.json": ["/c"]]
assert(limited("/a", toA).skipsFile(psd, under: a) && !limited("/b", toA).skipsFile(psd, under: a), "a limited rule covers only its folders")
assert(limited("/c", toA).isPaused && !limited("/a", toA).isPaused && limited("/a", [:]).isPaused && !limited("/a", [:], off: ["user/bad.json"]).isPaused, "only folders using an unreadable rule pause")

// What the AI writes is checked like any other rule.
let written = try! RuleWriter.parse("Sure!\n```json\n{\"name\":\" Video \",\"foldersNamed\":[\"*.fcpbundle \",\"\"],\"foldersContaining\":[],\"filesNamed\":[\"Raw/**/*.mov\"]}\n```")
assert(written == SkipRule(name: "Video", foldersNamed: ["*.fcpbundle"], filesNamed: ["Raw/**/*.mov"]), "the AI's rule is read and tidied")
for bad in ["no", #"{"name":"x","foldersNamed":[],"foldersContaining":[],"filesNamed":[]}"#, #"{"name":"x","foldersNamed":["~/Work"]}"#] {
    assert((try? RuleWriter.parse(bad)) == nil, "refused reply: \(bad)")
}

// The incident: projects and bundles stay whole, everything else is still sorted.
for f in ["w/repo/.git/HEAD", "w/repo/src/a.swift", "w/web/package.json", "w/web/src/deep/b.png", "w/X.playgroundbook/Contents/m.plist", "w/node_modules/c.js",
          "w/B.app/Contents/Info.plist", "w/plain/d.png", "w/.hidden/e.png", "w/Documents/package.json", "w/Documents/notes.pdf"] { touch(f) }
let w = root.appending(path: "w", directoryHint: .isDirectory)
try! fm.createSymbolicLink(at: w.appending(path: "plain/DerivedData"), withDestinationURL: w.appending(path: "node_modules"))
let sorted = Organizer.candidates(in: w, root: w, deep: true, includeTypeFolders: true, rules: builtIn, now: later).files.map(\.url.lastPathComponent)
assert(Set(sorted) == ["d.png", "package.json", "notes.pdf", "B.app"], "only loose files outside projects are found, got \(sorted)")
// Events start in the middle of a tree, so every folder above is checked too.
for inside in ["repo/.git", "repo/src", "web/src/deep", "X.playgroundbook/Contents", "node_modules", ".hidden", "B.app/Contents"] {
    assert(builtIn.protects(w.appending(path: inside), under: w), "\(inside) is protected")
    assert(Organizer.organize(w.appending(path: inside), root: w, deep: true, dryRun: true, rules: builtIn, now: later).moves.isEmpty, "\(inside) is not sorted")
}
assert(none.protects(w.appending(path: "repo/.git"), under: w) && none.protects(w.appending(path: "B.app/Contents"), under: w), "hidden folders and packages are safe without rules")
assert(!builtIn.protects(w.appending(path: "plain"), under: w) && !builtIn.protects(w.appending(path: "Documents"), under: w), "a package.json Tuckaway filed doesn't make a project")
// The AI's answer can't move files out of or into a project.
let d = w.appending(path: "plain/d.png")
assert(Organizer.move([(d, w.appending(path: "repo"))], root: w, dryRun: false, markFolders: true, rules: builtIn).isEmpty && !Organizer.isSorted(w.appending(path: "repo")), "nothing moves into a project")
assert(Organizer.move([(w.appending(path: "repo/src/a.swift"), w.appending(path: "Code"))], root: w, dryRun: true, markFolders: false, rules: builtIn).isEmpty, "nothing moves out of a project")
assert(Organizer.existingFolders(in: w, root: w, style: .ownFolders, rules: builtIn) == ["plain"], "projects aren't offered to the AI")
assert(!Organizer.move([(d, w.appending(path: "Images"))], root: w, dryRun: true, markFolders: false, rules: builtIn).isEmpty, "other moves still work")
assert(Organizer.move([(d, w.appending(path: "Images"))], root: w, dryRun: true, markFolders: false, rules: .paused).isEmpty, "paused moves nothing")
// The watched folder: a stray package.json is fine, a .git isn't.
touch("dl/package.json"); touch("dl/a.png")
let dl = root.appending(path: "dl", directoryHint: .isDirectory)
assert(!builtIn.skipsRoot(dl), "a stray package.json doesn't stop a watched folder")
try! fm.createDirectory(at: dl.appending(path: ".git"), withIntermediateDirectories: true)
assert(builtIn.skipsRoot(dl) && Organizer.organize(dl, root: dl, deep: false, dryRun: true, rules: builtIn, now: later).moves.isEmpty, "a watched repository is left alone")
// A folder still being copied waits as a whole.
touch("copying/sub/old.png"); touch("copying/sub/more/new.png")
assert(Organizer.candidates(in: root.appending(path: "copying"), root: root, deep: true, rules: builtIn).files.isEmpty, "unsettled folders wait")
assert(!Organizer.candidates(in: root.appending(path: "copying"), root: root, deep: true, waitsForFolder: false, rules: builtIn, now: later).files.isEmpty, "settled folders are sorted")
// "Code" and "code" are the same folder on most Macs, and links can lead into projects.
touch("c/code/package.json"); touch("c/x.swift"); touch("c/repo/.git/HEAD"); touch("c/repo/docs/a.md"); touch("c/y.pdf")
let c = root.appending(path: "c", directoryHint: .isDirectory)
try! fm.createSymbolicLink(at: c.appending(path: "Documents"), withDestinationURL: c.appending(path: "repo/docs"))
let through = Organizer.organize(c, root: c, deep: true, dryRun: true, rules: builtIn, now: later).moves.map(\.source.lastPathComponent).filter { $0 != "Documents" } // the link itself is a loose file
assert(through.isEmpty, "\(through) nothing goes into a project through its case or a link")
// A folder the AI made stays usable after a package.json is filed in it.
touch("s/requirements.txt"); touch("s/b.txt")
let s = root.appending(path: "s", directoryHint: .isDirectory), setup = s.appending(path: "Documents/Setup")
for name in ["requirements.txt", "b.txt"] {
    assert(Organizer.move([(s.appending(path: name), setup)], root: s, dryRun: false, markFolders: true, rules: builtIn).count == 1, "\(name) goes into the AI folder")
}
print("Skip rule checks passed")
