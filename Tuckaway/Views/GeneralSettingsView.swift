import Sparkle
import SwiftUI

struct GeneralSettingsView: View {
    let updater: Updater

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            Section { LoginToggle() }
            UpdatesSection(updater: updater, sparkle: updater.sparkle)
            LogsSection()
        }
        .formStyle(.grouped)
        .navigationTitle("General")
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
                Text("Automatic Updates")
                Text("Tuckaway checks once a day and restarts when Settings is closed.")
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
                    Text("Last Checked")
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
