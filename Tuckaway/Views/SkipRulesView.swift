import SwiftUI
import UniformTypeIdentifiers

/// Lists the rules for what Tuckaway leaves alone, and adds, imports, edits and turns them off.
struct SkipRulesView: View {
    let model: AppModel

    /// Something that would let Tuckaway into folders a rule protects, waiting for the user to confirm.
    private struct Loosening {
        enum Change {
            case turnOff, delete
            case limit(Set<String>)
        }

        let entry: RuleStore.Entry
        let change: Change

        var title: String {
            switch change {
            case .turnOff: "Turn off “\(entry.name)”?"
            case .delete: "Delete “\(entry.name)”?"
            case .limit(let paths): "Use “\(entry.name)” only in \(RuleFolderItems.summary(paths))?"
            }
        }

        var button: String {
            switch change {
            case .turnOff: "Turn Off"
            case .delete: "Delete Rule"
            case .limit: "Use Only There"
            }
        }
    }

    @State private var draft: RuleDraft?
    @State private var isImporting = false
    @State private var loosening: Loosening?
    @State private var error: String?

    var body: some View {
        let _ = Trace.render(Self.self)
        Form {
            Section {
                ForEach(model.rules.filter(\.isBuiltIn)) { row($0) }
            } header: {
                Text("Built In")
            } footer: {
                Text("Folders these rules match are left exactly as they are, including everything inside. Hidden folders and apps are always left alone.")
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(model.rules.filter { !$0.isBuiltIn }) { row($0) }
                HStack {
                    Button("New Rule…") { draft = RuleDraft(entry: nil, rule: SkipRule()) }
                    Button("Import…") { isImporting = true }
                }
            } header: {
                Text("Yours")
            } footer: {
                Text("A rule is a small file you can share. Rules can only make Tuckaway skip things, never move them.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Skip Rules")
        // Both pick up rule files edited outside the app.
        .onAppear { model.reloadRules() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.reloadRules() }
        .sheet(item: $draft) { draft in
            RuleEditor(model: model, draft: draft)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            attempt { try model.importRule(from: result.get()) }
        }
        .confirmationDialog(
            loosening?.title ?? "",
            isPresented: Binding(get: { loosening != nil }, set: { if !$0 { loosening = nil } }),
            presenting: loosening
        ) { loosening in
            Button(loosening.button, role: .destructive) {
                switch loosening.change {
                case .turnOff: model.setRule(loosening.entry, isOn: false)
                case .delete: attempt { try model.deleteRule(loosening.entry) }
                case .limit(let paths): model.setFolders(paths, for: loosening.entry)
                }
            }
        } message: { _ in
            Text("Tuckaway may start moving files this rule protects now.")
        }
        .alert("Couldn’t Change the Rule", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
        } message: {
            Text(error ?? "")
        }
    }

    private func row(_ entry: RuleStore.Entry) -> some View {
        LabeledContent {
            // The switch comes last so it lines up with the rows that have no menu.
            HStack(spacing: 10) {
                if !entry.isBuiltIn || !model.folders.isEmpty { actions(entry) }
                Toggle(entry.name, isOn: Binding(
                    get: { !model.disabledRules.contains(entry.id) },
                    set: { if $0 { model.setRule(entry, isOn: true) } else { loosening = .init(entry: entry, change: .turnOff) } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini) // the size forms give their own switches
            }
        } label: {
            Text(entry.name)
            switch entry.result {
            case .success(let rule):
                if let description = rule.description, !description.isEmpty { Text(description) }
                Text(rule.patterns.formatted(.list(type: .and, width: .narrow))).lineLimit(2).help(rule.patterns.joined(separator: "\n"))
            case .failure(let problem):
                Text("\(problem.message) Sorting is paused until you fix this, turn it off or delete it.").foregroundStyle(.orange)
            }
            if let paths = model.ruleFolders[entry.id] { Text("Only in \(RuleFolderItems.summary(paths))") }
        }
    }

    private func actions(_ entry: RuleStore.Entry) -> some View {
        Menu("Actions for \(entry.name)", systemImage: "ellipsis.circle") {
            if !entry.isBuiltIn {
                if let rule = entry.rule { Button("Edit…") { draft = RuleDraft(entry: entry, rule: rule) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.file]) }
            }
            if !model.folders.isEmpty {
                Menu("Use In") { RuleFolderItems(folders: model.folders, paths: folders(of: entry)) }
            }
            if !entry.isBuiltIn {
                Divider()
                Button("Delete…", role: .destructive) { loosening = .init(entry: entry, change: .delete) }
            }
        }
        .labelStyle(.iconOnly)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    /// Asks first when a folder that has the rule now would lose it.
    private func folders(of entry: RuleStore.Entry) -> Binding<Set<String>?> {
        Binding(get: { model.ruleFolders[entry.id] }, set: { new in
            let old = model.ruleFolders[entry.id] ?? Set(model.folders.map(\.path))
            if let new, !old.isSubset(of: new), !model.disabledRules.contains(entry.id) {
                loosening = .init(entry: entry, change: .limit(new))
            } else {
                model.setFolders(new, for: entry)
            }
        })
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { self.error = error.localizedDescription }
    }
}
