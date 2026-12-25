import SwiftUI

struct AboutView: View {
    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            Section {
                VStack(spacing: 2) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    Text("Tuckaway").font(.title2.bold())
                    Text("Keeps your folders sorted.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section {
                LabeledContent("Version") {
                    Text("\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))").textSelection(.enabled)
                }
                LabeledContent("Source Code") {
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
