import SwiftUI

struct RuleDraft: Identifiable {
    let id = UUID()
    /// Nil for a new rule.
    let entry: RuleStore.Entry?
    let rule: SkipRule
}

/// A name and one row per thing to skip, so nobody has to write JSON.
struct RuleEditor: View {
    private enum Kind: CaseIterable {
        case foldersNamed, foldersContaining, filesNamed

        var title: String {
            switch self {
            case .foldersNamed: "Folders named"
            case .foldersContaining: "Folders containing"
            case .filesNamed: "Files named"
            }
        }

        var example: String {
            switch self {
            case .foldersNamed: "node_modules"
            case .foldersContaining: ".git"
            case .filesNamed: "*.psd"
            }
        }

        var list: WritableKeyPath<SkipRule, [String]> {
            switch self {
            case .foldersNamed: \.foldersNamed
            case .foldersContaining: \.foldersContaining
            case .filesNamed: \.filesNamed
            }
        }
    }

    private struct Row: Identifiable {
        let id = UUID()
        var kind = Kind.foldersNamed
        var text = ""
    }

    /// One column for labels, so every field starts at the same place.
    private static let labelWidth: CGFloat = 150

    let model: AppModel
    let draft: RuleDraft

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var rows: [Row]
    /// Watched folder paths, or nil for every folder.
    @State private var folders: Set<String>?
    @State private var request = ""
    @State private var writing: Task<Void, Never>?
    @State private var error: String?
    @FocusState private var focusedRow: UUID?
    @FocusState private var isDescribing: Bool

    init(model: AppModel, draft: RuleDraft) {
        self.model = model
        self.draft = draft
        _folders = State(initialValue: draft.entry.flatMap { model.ruleFolders[$0.id] })
        _name = State(initialValue: draft.rule.name)
        let rows = Kind.allCases.flatMap { kind in draft.rule[keyPath: kind.list].map { Row(kind: kind, text: $0) } }
        _rows = State(initialValue: rows.isEmpty ? [Row()] : rows)
    }

    var body: some View {
        let _ = Trace.render(Self.self)
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 8) {
                        Text("Name")
                            .frame(width: Self.labelWidth, alignment: .leading)
                            .accessibilityHidden(true) // the field says it
                        TextField("Name", text: $name, prompt: Text("My projects"))
                            .ruleField()
                    }
                    if !model.folders.isEmpty || folders != nil {
                        HStack(spacing: 8) {
                            Text("Use in")
                                .frame(width: Self.labelWidth, alignment: .leading)
                                .accessibilityHidden(true)
                            Menu(RuleFolderItems.summary(folders)) {
                                RuleFolderItems(folders: model.folders, paths: $folders)
                            }
                            .fixedSize()
                            .padding(.leading, -6) // lines its title up with the text in the fields
                            .accessibilityLabel("Use in")
                            .accessibilityValue(RuleFolderItems.summary(folders))
                        }
                    }
                } header: {
                    Text(draft.entry == nil ? "New Skip Rule" : "Edit Skip Rule")
                        .font(.title3.weight(.semibold))
                        .padding(.bottom, 8)
                }

                if model.canWriteRules { aiSection }

                Section {
                    ForEach($rows) { $row in
                        HStack(spacing: 8) {
                            Picker("What to skip", selection: $row.kind) {
                                ForEach(Kind.allCases, id: \.self) { Text($0.title) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            .padding(.leading, -12) // the menu insets its title, which would sit right of "Name"
                            .frame(width: Self.labelWidth, alignment: .leading)
                            TextField(row.kind.title, text: $row.text, prompt: Text(row.kind.example))
                                .ruleField()
                                .focused($focusedRow, equals: row.id)
                            Button("Remove", systemImage: "minus.circle") { rows.removeAll { $0.id == row.id } }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .help("Remove")
                                .disabled(rows.count == 1)
                        }
                    }
                    Button("Add Another", systemImage: "plus", action: add)
                        .buttonStyle(.borderless)
                } header: {
                    Text("Leave alone")
                } footer: {
                    Text("Use * for any text, like *.psd. To pick one place, write its path inside the watched folder, like Work/Clients.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if let error { Text(error).font(.callout).foregroundStyle(.orange) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(isDescribing ? nil : .defaultAction)
                    .disabled(writing != nil)
            }
            .padding(12)
        }
        .frame(width: 500, height: model.canWriteRules ? 540 : 440)
        .onDisappear { writing?.cancel() }
    }

    private var aiSection: some View {
        Section {
            HStack(spacing: 8) {
                TextField("What to leave alone", text: $request, prompt: Text("My Final Cut and Logic projects"))
                    .ruleField()
                    .focused($isDescribing)
                    .onSubmit(write) // a default button that appears while typing turns blue but misses Return
                if writing == nil {
                    // Return writes the rule while the description is being typed, and saves otherwise.
                    Button("Write Rule", action: write)
                        .keyboardShortcut(isDescribing ? .defaultAction : nil)
                        .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Writing the rule")
                    Button("Stop") { writing?.cancel() }
                }
            }
        } header: {
            Text("Describe it to AI")
        } footer: {
            Text("Only this text is sent to OpenRouter (\(model.ai.model?.shortName ?? "")). Check the names it adds before you save.")
                .foregroundStyle(.secondary)
        }
    }

    /// Adds what the AI suggests to the rows. It never removes any, so asking again can't drop protection.
    private func write() {
        guard writing == nil, !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        error = nil
        writing = Task {
            defer { writing = nil }
            do {
                let rule = try await RuleWriter.write(request, config: model.ai, apiKey: model.openRouterKey)
                try Task.checkCancellation()
                rows.removeAll { lines($0.text).isEmpty }
                for kind in Kind.allCases {
                    for text in rule[keyPath: kind.list] where !rows.contains(where: { $0.kind == kind && $0.text == text }) {
                        rows.append(Row(kind: kind, text: text))
                    }
                }
                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = rule.name }
                isDescribing = false // so Return saves next
            } catch {
                if Task.isCancelled { return } // stopped, or the sheet closed
                Trace.error("Writing a rule failed", error)
                self.error = error.localizedDescription
            }
        }
    }

    private func add() {
        let row = Row(kind: rows.last?.kind ?? .foldersNamed)
        rows.append(row)
        // The field doesn't exist until the next update, so it can't take focus yet.
        DispatchQueue.main.async { focusedRow = row.id }
    }

    private func save() {
        var rule = draft.rule // keeps the description of an imported rule
        rule.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for kind in Kind.allCases {
            rule[keyPath: kind.list] = rows.filter { $0.kind == kind }.flatMap { lines($0.text) }
        }
        do {
            try model.saveRule(rule, replacing: draft.entry, folders: folders)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A pasted list can put several names in one field.
    private func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Menu items that choose which watched folders use a rule.
struct RuleFolderItems: View {
    let folders: [WatchedFolder]
    /// Nil means every folder, including ones added later.
    @Binding var paths: Set<String>?

    var body: some View {
        Toggle("All Folders", isOn: Binding(get: { paths == nil }, set: { _ in paths = nil }))
        Divider()
        // Also lists chosen folders that aren't watched any more, so they can be turned off.
        ForEach(Set(folders.map(\.path)).union(paths ?? []).sorted(), id: \.self) { path in
            Toggle(Self.name(path), isOn: Binding(get: { paths?.contains(path) == true }, set: { isOn in
                var chosen = paths ?? []
                if isOn { chosen.insert(path) } else { chosen.remove(path) }
                paths = chosen.isEmpty ? nil : chosen
            }))
        }
    }

    nonisolated static func summary(_ paths: Set<String>?) -> String {
        paths.map { $0.map(name).sorted().formatted(.list(type: .and)) } ?? "All Folders"
    }

    private nonisolated static func name(_ path: String) -> String { URL(filePath: path).lastPathComponent }
}

private extension View {
    /// Grouped forms hide the field's edge and push its text to the right, which looks like a label.
    func ruleField() -> some View {
        labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
    }
}
