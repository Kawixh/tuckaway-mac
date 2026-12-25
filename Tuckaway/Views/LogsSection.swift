import SwiftUI

/// What goes into the diagnostic log, and where the log is.
struct LogsSection: View {
    @AppStorage(Trace.Keys.isOn) private var isOn = true
    @AppStorage(Trace.Keys.level) private var level = Trace.Level.debug

    var body: some View {
        let _ = Trace.render(Self.self)
        Section("Logs") {
            Toggle(isOn: $isOn) {
                Text("Save Logs")
                Text("Logs stay on this Mac and never include file names or contents.")
            }
            if isOn {
                Picker("Log Level", selection: $level) {
                    ForEach(Trace.Level.allCases, id: \.self) { Text($0.title) }
                }
                .help(level.explanation)
            }
            LabeledContent("Log File") {
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Trace.file.path, forType: .string)
                }
            }
            .help(Trace.file.path)
        }
    }
}

private extension Trace.Level {
    var title: String {
        switch self {
        case .errors: "Errors"
        case .warnings: "Warnings"
        case .info: "Info"
        case .debug: "Debug"
        }
    }

    var explanation: String {
        switch self {
        case .errors: "Only failures."
        case .warnings: "Failures and runaway loops."
        case .info: "Also app launches, timed work and summaries."
        case .debug: "Everything, including function calls and view updates."
        }
    }
}
