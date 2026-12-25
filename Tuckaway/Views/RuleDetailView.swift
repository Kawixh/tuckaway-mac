import SwiftUI

/// Everything one skip rule covers, and what can be done with it.
struct RuleDetailView: View {
    let entry: RuleStore.Entry
    let model: AppModel

    @State private var draft: RuleDraft?
    @State private var loosening: Loosening?
    @State private var error: String?

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            Section {
                if let problem = entry.problem {
                    Text(problem).foregroundStyle(.orange)
                } else if let description = entry.rule?.description, !description.isEmpty {
                    Text(description)
                }
                if !model.folders.isEmpty || folders.wrappedValue != nil {
                    LabeledContent("Use In") {
                        Menu(RuleFolderItems.summary(folders.wrappedValue)) { RuleFolderItems(folders: model.folders, paths: folders) }
                            .fixedSize()
                            .accessibilityLabel("Use In")
                            .accessibilityValue(RuleFolderItems.summary(folders.wrappedValue))
                    }
                }
            } footer: {
                if !entry.isBuiltIn {
                    SectionButtons {
                        Button("Delete…") { loosening = .init(entry: entry, change: .delete) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.file]) }
                        if let rule = entry.rule { Button("Edit…") { draft = RuleDraft(entry: entry, rule: rule) } }
                    }
                }
            }
            if let rule = entry.rule {
                ForEach(RuleEditor.Kind.allCases, id: \.self) { kind in
                    let names = rule[keyPath: kind.list]
                    if !names.isEmpty {
                        Section(kind.title) {
                            Text(names.formatted(.list(type: .and, width: .narrow))).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(entry.name)
        .ruleDialogs(model: model, draft: $draft, loosening: $loosening, error: $error)
    }

    /// Asks first when a folder that has the rule now would lose it.
    private var folders: Binding<Set<String>?> {
        Binding(get: { model.ruleFolders[entry.id] }, set: { new in
            let old = model.ruleFolders[entry.id] ?? Set(model.folders.map(\.path))
            if let new, !old.isSubset(of: new), !model.disabledRules.contains(entry.id) {
                loosening = .init(entry: entry, change: .limit(new))
            } else {
                model.setFolders(new, for: entry)
            }
        })
    }
}

extension RuleStore.Entry {
    /// Why the rule can't be used, or nil when it's fine.
    var problem: String? {
        guard case .failure(let problem) = result else { return nil }
        return "\(problem.message) Sorting is paused until you fix this, turn it off or delete it."
    }
}
