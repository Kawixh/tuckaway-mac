import SwiftUI

/// What goes into the diagnostic log, and where the log is.
struct DeveloperView: View {
    @AppStorage(Trace.Keys.isOn) private var isOn = true
    @AppStorage(Trace.Keys.level) private var level = Trace.Level.debug

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            Section("Logs") {
                Toggle(isOn: $isOn) {
                    Text("Save logs")
                    Text("Logs stay on this Mac and never include file names or contents.")
                }
                Picker(selection: $level) {
                    ForEach(Trace.Level.allCases, id: \.self) { Text($0.title) }
                } label: {
                    Text("Log level")
                    Text(level.explanation)
                }
                .disabled(!isOn)
                LabeledContent {
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Trace.file.path, forType: .string)
                    }
                } label: {
                    Text("Log file")
                    Text(Trace.file.path).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Developer")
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
