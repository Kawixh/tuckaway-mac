import SwiftUI
import UniformTypeIdentifiers

/// Lists the rules for what Tuckaway leaves alone, and adds, imports, edits and turns them off.
struct SkipRulesView: View {
    let model: AppModel
    @Binding var path: [SettingsView.Page]

    @State private var draft: RuleDraft?
    @State private var isImporting = false
    @State private var loosening: Loosening?
    @State private var error: String?

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            SettingsHeader(pane: .skipRules, text: "Files and folders that match a rule stay where they are, with everything inside. Hidden folders and apps are always left alone.")
            Section {
                ForEach(model.rules.filter(\.isBuiltIn)) { row($0) }
            } header: {
                Text("Built In")
            }

            let own = model.rules.filter { !$0.isBuiltIn }
            Section {
                if own.isEmpty { Text("No Rules").foregroundStyle(.secondary) }
                ForEach(own) { row($0) }
            } header: {
                Text("Yours")
            } footer: {
                SectionButtons {
                    Button("Import…") { isImporting = true }
                    Button("New Rule…") { draft = RuleDraft(entry: nil, rule: SkipRule()) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Skip Rules")
        // Both pick up rule files edited outside the app.
        .onAppear { model.reloadRules() }
        .onChange(of: model.rules.map(\.id)) { _, ids in
            // The open rule was deleted, here or in Finder.
            if case .rule(let id) = path.last, !ids.contains(id) { path = [] }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.reloadRules() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            do { try model.importRule(from: result.get()) } catch { self.error = error.localizedDescription }
        }
        .ruleDialogs(model: model, draft: $draft, loosening: $loosening, error: $error)
    }

    private func row(_ entry: RuleStore.Entry) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                Toggle(entry.name, isOn: Binding(
                    get: { !model.disabledRules.contains(entry.id) },
                    set: { if $0 { model.setRule(entry, isOn: true) } else { loosening = .init(entry: entry, change: .turnOff) } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini) // the size forms give their own switches
                Button("Details for \(entry.name)", systemImage: "info.circle") { path = [.rule(entry.id)] }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Details")
            }
        } label: {
            Text(entry.name)
            if let problem = entry.problem {
                Text(problem).foregroundStyle(.orange)
            } else if let rule = entry.rule {
                Text(rule.description.flatMap { $0.isEmpty ? nil : $0 } ?? rule.patterns.formatted(.list(type: .and, width: .narrow)))
                    .lineLimit(2)
            }
        }
    }
}
