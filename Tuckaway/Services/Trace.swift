import Foundation
import SwiftUI
import Synchronization

/// Local diagnostic log: function calls, durations, view re-renders, errors and runaway loops, with stack traces.
///
/// Never pass file names, paths, file contents or keys: people may share this file.
/// Does nothing until `start()`, so the self-checks don't write one.
enum Trace {
    static let file = URL.libraryDirectory.appending(path: "Logs/Tuckaway.log")
    private static let sizeLimit = 5_000_000

    /// How much to log. Each level includes the ones before it.
    enum Level: Int, CaseIterable {
        case errors, warnings, info, debug
    }

    /// Settings → Developer writes these; they are read for every line, so changes apply at once.
    enum Keys {
        static let isOn = "logsEnabled"
        static let level = "logLevel"
    }

    static func logs(_ level: Level) -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: Keys.isOn) as? Bool ?? true else { return false }
        return level.rawValue <= defaults.object(forKey: Keys.level) as? Int ?? Level.debug.rawValue
    }

    private struct State {
        var handle: FileHandle?
        var size = 0
        var repeats = RepeatCounter()
        /// Totals since launch, by function or view.
        var usage: [String: Usage] = [:]
        var usageChanged = false
    }

    private struct Usage {
        var count = 0
        var running = 0
        var timed = 0
        var total = Duration.zero
        var longest = Duration.zero

        mutating func finish(_ took: Duration) {
            running -= 1
            timed += 1
            total += took
            longest = max(longest, took)
        }
    }

    private static let state = Mutex(State())

    static func start() {
        state.withLock { open(&$0) }
        Task.detached(priority: .background) {
            while (try? await Task.sleep(for: .seconds(60), tolerance: .seconds(15))) != nil { writeSummary() }
        }
        // Swift crashes don't come through here; macOS saves those in Console → Crash Reports.
        NSSetUncaughtExceptionHandler { exception in
            Trace.write("CRASH", .errors, exception.name.rawValue, stack: exception.callStackSymbols)
        }
        let info = Bundle.main.infoDictionary
        write("START", .info, "Tuckaway \(info?["CFBundleShortVersionString"] ?? "?"), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    /// Logs that a function ran.
    static func call(_ detail: @autoclosure () -> String = "", function: StaticString = #function, file: StaticString = #fileID) {
        _ = record("CALL", .debug, key: name(function, file), detail: detail())
    }

    /// Logs the start of work and returns a closure that logs its end and duration. A BEGIN with no END is still running or stuck.
    static func begin(
        _ detail: @autoclosure () -> String = "", function: StaticString = #function, file: StaticString = #fileID
    ) -> @Sendable (String) -> Void {
        let key = name(function, file)
        let logged = record("BEGIN", .info, key: key, detail: detail(), running: 1)
        let started = ContinuousClock.now
        return { result in
            let took = ContinuousClock.now - started
            state.withLock {
                $0.usage[key]?.finish(took)
                $0.usageChanged = true
            }
            if logged { write("END", .info, "\(key) \(result) took \(ms(took))") }
        }
    }

    /// Call first in a view's body. What changed goes to the system log (subsystem com.apple.SwiftUI), the only place SwiftUI reports it.
    @MainActor static func render<V: View>(_ view: V.Type) {
        if logs(.debug) { V._logChanges() }
        _ = record("RENDER", .debug, key: "\(view)", detail: "")
    }

    /// Logs a failure with the stack that reported it.
    static func error(_ message: String, _ error: (any Error)? = nil) {
        // System error text often contains file names, so only its domain and code are kept.
        let reason = error.map { ($0 as? OpenRouter.Failure)?.message ?? "\(($0 as NSError).domain) \(($0 as NSError).code)" }
        _ = record("ERROR", .errors, key: message, detail: reason ?? "", stack: Thread.callStackSymbols)
    }

    /// Writes how often everything ran since launch, how long it took and what is still running.
    /// Runs every minute, but writes nothing while the app is idle.
    static func writeSummary() {
        let usage = state.withLock { state in
            defer { state.usageChanged = false }
            return state.usageChanged || state.usage.values.contains { $0.running > 0 } ? state.usage : [:]
        }
        guard !usage.isEmpty else { return }
        let rows = usage.sorted { ($0.value.total, $0.value.count) > ($1.value.total, $1.value.count) }.map { key, use in
            var row = "\(key): \(use.count)×"
            if use.timed > 0 { row += ", total \(ms(use.total)), average \(ms(use.total / use.timed)), longest \(ms(use.longest))" }
            if use.running > 0 { row += ", \(use.running) STILL RUNNING" }
            return row
        }
        write("SUMMARY", .info, "since launch, slowest first", stack: rows)
    }

    // MARK: - Writing

    private static func ms(_ duration: Duration) -> String {
        "\((duration / .milliseconds(1)).formatted(.number.precision(.fractionLength(0...2)).grouping(.never))) ms"
    }

    private static func name(_ function: StaticString, _ file: StaticString) -> String {
        "\(URL(filePath: "\(file)").deletingPathExtension().lastPathComponent).\(function)"
    }

    /// False when the line was dropped because the same thing is repeating too fast.
    private static func record(
        _ kind: String, _ level: Level, key: String, detail: @autoclosure () -> String, running: Int = 0, stack: [String] = []
    ) -> Bool {
        // A loop is worth a warning, and a repeating error must still show when only errors are logged.
        let loopLevel = level == .errors ? level : .warnings
        let verdict = state.withLock { state in
            state.usage[key, default: Usage()].count += 1
            state.usage[key, default: Usage()].running += running
            state.usageChanged = true
            return state.repeats.hit("\(kind) \(key)", at: .now)
        }
        switch verdict {
        case .log(let skipped):
            if skipped > 0 { write("LOOP", loopLevel, "\(key) repeated \(skipped) more times, not logged") }
            write(kind, level, "\(key) \(detail())", stack: stack)
            return true
        case .loop:
            write("LOOP", loopLevel, "\(kind) \(key) ran \(RepeatCounter.limit) times within \(Int(RepeatCounter.window))s", stack: Thread.callStackSymbols)
            return false
        case .skip:
            return false
        }
    }

    private static func write(_ kind: String, _ level: Level, _ text: String, stack: [String] = []) {
        guard logs(level) else { return }
        let time = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current))
        let lines = ["\(time) \(Thread.isMainThread ? "main" : "bg  ") \(kind) \(text)"] + stack.map { "    \($0)" }
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        state.withLock { state in
            guard state.handle != nil else { return }
            if state.size > sizeLimit { open(&state) }
            try? state.handle?.write(contentsOf: data)
            state.size += data.count
        }
    }

    /// Opens the log for appending. A full log becomes Tuckaway.previous.log, so at most two are kept.
    private static func open(_ state: inout State) {
        let fm = FileManager.default
        try? state.handle?.close()
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = try? fm.attributesOfItem(atPath: file.path)[.size] as? Int, size > sizeLimit {
            let previous = file.deletingLastPathComponent().appending(path: "Tuckaway.previous.log")
            try? fm.removeItem(at: previous)
            try? fm.moveItem(at: file, to: previous)
        }
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
        state.handle = try? FileHandle(forWritingTo: file)
        state.size = Int((try? state.handle?.seekToEnd()) ?? 0)
    }
}

/// Spots the same thing happening too often, and keeps a runaway loop from flooding the log.
struct RepeatCounter {
    enum Verdict: Equatable {
        /// Log it. `skipped` is how many were dropped since the last loop warning.
        case log(skipped: Int)
        /// Just reached the limit: warn once.
        case loop
        case skip
    }

    static let limit = 50
    static let window: TimeInterval = 5
    private var seen: [String: (start: Date, count: Int)] = [:]

    mutating func hit(_ key: String, at now: Date) -> Verdict {
        guard let last = seen[key], now.timeIntervalSince(last.start) < Self.window else {
            let skipped = max(0, (seen[key]?.count ?? 0) - Self.limit)
            seen[key] = (now, 1)
            return .log(skipped: skipped)
        }
        seen[key] = (last.start, last.count + 1)
        return last.count + 1 < Self.limit ? .log(skipped: 0) : last.count + 1 == Self.limit ? .loop : .skip
    }
}
