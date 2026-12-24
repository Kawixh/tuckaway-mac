import Sparkle
import SwiftUI

/// The app's version, its updates and where to find its source.
struct AboutView: View {
    let updater: Updater

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text("Tuckaway").font(.title2.bold())
                        Text("Version \(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            UpdatesSection(updater: updater, sparkle: updater.sparkle)
            Section {
                LabeledContent("Source code") {
                    Link("Tuckaway on GitHub", destination: URL(string: "https://github.com/Kawixh/tuckaway-mac")!)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("About")
    }

    private func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?"
    }
}

private struct UpdatesSection: View {
    let updater: Updater
    let sparkle: SPUUpdater
    // Sparkle owns both of these and reports changes through KVO, which SwiftUI can't observe by itself.
    @State private var canCheck = false
    @State private var isAutomatic = false

    var body: some View {
        let _ = Trace.render(Self.self)
        Section("Updates") {
            Toggle(isOn: Binding(get: { isAutomatic }, set: setAutomatic)) {
                Text("Update automatically")
                Text("Checks once a day, then restarts Tuckaway when Settings is closed.")
            }
            if let version = updater.readyVersion {
                LabeledContent("Tuckaway \(version) is ready") {
                    Button("Restart to Update") { updater.restartNow() }
                }
            } else {
                LabeledContent {
                    Button("Check for Updates…") { sparkle.checkForUpdates() }
                        .disabled(!canCheck)
                } label: {
                    Text("Last checked")
                    if let date = sparkle.lastUpdateCheckDate {
                        Text(date, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
            }
        }
        .onReceive(sparkle.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
        .onReceive(sparkle.publisher(for: \.automaticallyDownloadsUpdates)) { isAutomatic = $0 }
    }

    private func setAutomatic(_ isOn: Bool) {
        sparkle.automaticallyChecksForUpdates = isOn
        sparkle.automaticallyDownloadsUpdates = isOn
        isAutomatic = isOn
    }
}
