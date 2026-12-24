import SwiftUI
import UniformTypeIdentifiers

/// Lists the rules for what Tuckaway leaves alone, and adds, imports, edits and turns them off.
struct SkipRulesView: View {
    let model: AppModel

    /// Something that would let Tuckaway into folders a rule protects, waiting for the user to confirm.
    private struct Loosening {
        let entry: RuleStore.Entry
        let isDeletion: Bool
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
            RuleEditor(draft: draft) { try model.saveRule($0, replacing: draft.entry) }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            attempt { try model.importRule(from: result.get()) }
        }
        .confirmationDialog(
            loosening.map { "\($0.isDeletion ? "Delete" : "Turn off") “\($0.entry.name)”?" } ?? "",
            isPresented: Binding(get: { loosening != nil }, set: { if !$0 { loosening = nil } }),
            presenting: loosening
        ) { change in
            Button(change.isDeletion ? "Delete Rule" : "Turn Off", role: .destructive) {
                if change.isDeletion {
                    attempt { try model.deleteRule(change.entry) }
                } else {
                    model.setRule(change.entry, isOn: false)
                }
            }
        } message: { _ in
            Text("Tuckaway may start moving files inside folders this rule protects.")
        }
        .alert("Couldn’t Change the Rule", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
        } message: {
            Text(error ?? "")
        }
    }

    private func row(_ entry: RuleStore.Entry) -> some View {
        HStack {
            Toggle(isOn: Binding(
                get: { !model.disabledRules.contains(entry.id) },
                set: { if $0 { model.setRule(entry, isOn: true) } else { loosening = .init(entry: entry, isDeletion: false) } }
            )) {
                Text(entry.name)
                switch entry.result {
                case .success(let rule):
                    if let description = rule.description, !description.isEmpty { Text(description) }
                    Text(rule.patterns.formatted(.list(type: .and, width: .narrow))).lineLimit(2).help(rule.patterns.joined(separator: "\n"))
                case .failure(let problem):
                    Text("\(problem.message) Sorting is paused until you fix this, turn it off or delete it.").foregroundStyle(.orange)
                }
            }
            if !entry.isBuiltIn {
                Menu("Actions for \(entry.name)", systemImage: "ellipsis.circle") {
                    if let rule = entry.rule { Button("Edit…") { draft = RuleDraft(entry: entry, rule: rule) } }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.file]) }
                    Divider()
                    Button("Delete…", role: .destructive) { loosening = .init(entry: entry, isDeletion: true) }
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { self.error = error.localizedDescription }
    }
}

struct RuleDraft: Identifiable {
    let id = UUID()
    /// Nil for a new rule.
    let entry: RuleStore.Entry?
    let rule: SkipRule
}

/// Name and three lists of names, one per line, so nobody has to write JSON.
private struct RuleEditor: View {
    let draft: RuleDraft
    let onSave: (SkipRule) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var foldersNamed: String
    @State private var foldersContaining: String
    @State private var filesNamed: String
    @State private var error: String?

    init(draft: RuleDraft, onSave: @escaping (SkipRule) throws -> Void) {
        self.draft = draft
        self.onSave = onSave
        _name = State(initialValue: draft.rule.name)
        _foldersNamed = State(initialValue: draft.rule.foldersNamed.joined(separator: "\n"))
        _foldersContaining = State(initialValue: draft.rule.foldersContaining.joined(separator: "\n"))
        _filesNamed = State(initialValue: draft.rule.filesNamed.joined(separator: "\n"))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $name, prompt: Text("My projects"))
                names("Skip folders named", $foldersNamed, example: "node_modules or *.bundle")
                names("Skip folders that contain", $foldersContaining, example: ".git or *.xcodeproj")
                names("Skip files named", $filesNamed, example: "*.psd")
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text(error ?? "One name per line. * stands for any text.")
                    .font(.callout)
                    .foregroundStyle(error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 480, height: 520)
    }

    private func names(_ title: String, _ text: Binding<String>, example: String) -> some View {
        Section {
            TextEditor(text: text)
                .font(.body.monospaced())
                .frame(height: 64)
                .accessibilityLabel(title)
        } header: {
            Text(title)
        } footer: {
            Text("For example \(example)").foregroundStyle(.secondary)
        }
    }

    private func save() {
        var rule = draft.rule // keeps the description of an imported rule
        rule.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        rule.foldersNamed = lines(foldersNamed)
        rule.foldersContaining = lines(foldersContaining)
        rule.filesNamed = lines(filesNamed)
        do {
            try onSave(rule)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
