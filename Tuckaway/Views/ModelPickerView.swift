import AppKit
import SwiftUI

/// OpenRouter's catalog as a sortable table. Search and the Lab and Provider menus narrow it down.
struct ModelPickerView: View {
    let currentID: String?
    /// The picked model, and the provider slug when the search or Provider menu named exactly one provider that serves it.
    let onPick: (OpenRouter.Model, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var models: [OpenRouter.Model]?
    @State private var loadError: String?
    @State private var providers: [OpenRouter.Provider] = []
    /// Model ids per provider slug, fetched when a search or the Provider menu names a provider.
    @State private var served: [String: Set<String>] = [:]
    @State private var loadingProviders = Set<String>()

    @State private var query = ""
    /// `query` once typing pauses; filtering and lookups follow this, not every keystroke.
    @State private var settledQuery = ""
    @State private var lab: String?
    @State private var provider: String?
    @State private var selection: String?
    @State private var sortOrder = [KeyPathComparator(\OpenRouter.Model.shortName)]

    var body: some View {
        let _ = Trace.render(Self.self)
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 680, idealWidth: 720, minHeight: 520, idealHeight: 580)
        .task { await load() }
        .task(id: query) {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            settledQuery = query
        }
        .task(id: [settledQuery, provider ?? ""]) { await fetchProviderModels() }
    }

    // MARK: - Layout

    private var header: some View {
        HStack(spacing: 12) {
            SearchField(text: $query, prompt: "Search models, labs or providers")
                .frame(maxWidth: .infinity)
            Picker("Lab", selection: $lab) {
                Text("All Labs").tag(String?.none)
                Divider()
                ForEach(labs, id: \.self) { Text($0).tag(Optional($0)) }
            }
            .fixedSize()
            Picker("Provider", selection: $provider) {
                Text("Any Provider").tag(String?.none)
                Divider()
                ForEach(providers, id: \.slug) { Text($0.name).tag(Optional($0.slug)) }
            }
            .fixedSize()
        }
        .labelsHidden()
        .padding(12)
    }

    @ViewBuilder private var content: some View {
        if let models {
            let rows = filter(models).sorted(using: sortOrder)
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Model", value: \.shortName) { model in
                    Text(model.shortName).help(model.id)
                }
                TableColumn("Lab", value: \.lab)
                    .width(min: 80, ideal: 110)
                TableColumn("Input / 1M", value: \.sortPrice) { model in
                    Text(model.pricing?.perMillion ?? "—")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 90)
                TableColumn("Reasoning") { model in
                    if model.efforts != nil {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Supports reasoning")
                    }
                }
                .width(70)
            }
            .tableStyle(.inset)
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in pick(ids.first) }
            .overlay {
                if rows.isEmpty {
                    if isLookingUpProviders {
                        ProgressView("Finding models…")
                    } else {
                        ContentUnavailableView.search(text: settledQuery)
                    }
                }
            }
        } else if let loadError {
            ContentUnavailableView {
                Label("Couldn't Load Models", systemImage: "wifi.exclamationmark")
            } description: {
                Text(loadError)
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        } else {
            ProgressView("Loading models…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack {
            if isLookingUpProviders {
                ProgressView().controlSize(.small)
                Text("Checking which models \(loadingNames) serves…")
            } else if let models {
                Text("\(filter(models).count.formatted()) of \(models.count.formatted()) models")
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Choose") { pick(selection) }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(12)
    }

    // MARK: - Filtering

    private var labs: [String] {
        Array(Set(models?.map(\.lab) ?? [])).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var isLookingUpProviders: Bool { !loadingProviders.isEmpty }

    private var loadingNames: String {
        providers.filter { loadingProviders.contains($0.slug) }.map(\.name).formatted(.list(type: .and))
    }

    /// Every search word must match the model's name or id (which covers labs, e.g. "anthropic/…"),
    /// or name a provider that serves it. So "groq llama" finds Llama models on Groq.
    private func filter(_ models: [OpenRouter.Model]) -> [OpenRouter.Model] {
        let words = settledQuery.split(separator: " ").map(String.init)
        return models.filter { model in
            (lab == nil || model.lab == lab)
                && (provider.map { served[$0]?.contains(model.id) == true } ?? true)
                && words.allSatisfy { word in
                    model.name.localizedCaseInsensitiveContains(word) || model.id.localizedCaseInsensitiveContains(word)
                        || providers(matching: word).contains { served[$0.slug]?.contains(model.id) == true }
                }
        }
    }

    /// Providers whose name or slug starts with `word`, e.g. "groq" → Groq, "deep" → DeepInfra and DeepSeek.
    private func providers(matching word: String) -> [OpenRouter.Provider] {
        guard word.count >= 2 else { return [] }
        let word = word.lowercased()
        return providers.filter { $0.name.lowercased().hasPrefix(word) || $0.slug.hasPrefix(word) }
    }

    /// Providers the search or the Provider menu names, at most five so a short word can't fan out.
    private var namedProviders: [String] {
        let fromSearch = settledQuery.split(separator: " ").flatMap { providers(matching: String($0)) }.map(\.slug)
        return Array(((provider.map { [$0] } ?? []) + fromSearch).prefix(5))
    }

    private func fetchProviderModels() async {
        Trace.call()
        let missing = namedProviders.filter { served[$0] == nil }
        loadingProviders = Set(missing)
        defer { loadingProviders = [] }
        await withTaskGroup(of: (String, Set<String>?).self) { group in
            for slug in missing {
                group.addTask { (slug, try? await OpenRouter.modelIDs(servedBy: slug)) }
            }
            for await (slug, ids) in group {
                guard !Task.isCancelled else { return }
                served[slug] = ids ?? []
                loadingProviders.remove(slug)
            }
        }
    }

    private func load() async {
        Trace.call()
        loadError = nil
        do {
            async let list = OpenRouter.models()
            async let known = OpenRouter.providers()
            models = try await list
            // Search still works on names and labs without the provider list.
            providers = ((try? await known) ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            selection = currentID
        } catch {
            Trace.error("Model list failed", error)
            loadError = error.localizedDescription
        }
    }

    private func pick(_ id: String?) {
        guard let picked = models?.first(where: { $0.id == id }) else { return }
        let serving = namedProviders.filter { served[$0]?.contains(picked.id) == true }
        onPick(picked, serving.count == 1 ? serving[0] : nil)
        dismiss()
    }
}

/// AppKit's search field: the native look, clear button and Escape-to-clear that a styled TextField lacks.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.delegate = context.coordinator
        field.controlSize = .large
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}
