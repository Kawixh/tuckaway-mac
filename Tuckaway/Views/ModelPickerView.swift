import SwiftUI

/// Searchable list of OpenRouter's models.
struct ModelPickerView: View {
    let currentID: String?
    let onPick: (OpenRouter.Model) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var models: [OpenRouter.Model]?
    @State private var loadError: String?
    @State private var query = ""
    @State private var selection: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Choose a Model")
                .searchable(text: $query, placement: .toolbar, prompt: "Search models or providers")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Choose") { pick(selection) }
                            .disabled(selection == nil)
                    }
                }
        }
        .frame(width: 560, height: 520)
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if let models {
            let shown = filter(models)
            List(shown, selection: $selection) { model in
                ModelRow(model: model)
            }
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in pick(ids.first) }
            .overlay {
                if shown.isEmpty { ContentUnavailableView.search(text: query) }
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

    /// Matches every word against the name and id, so "anthropic sonnet" finds anthropic/claude-sonnet.
    private func filter(_ models: [OpenRouter.Model]) -> [OpenRouter.Model] {
        let words = query.split(separator: " ")
        guard !words.isEmpty else { return models }
        return models.filter { model in
            words.allSatisfy { model.name.localizedCaseInsensitiveContains($0) || model.id.localizedCaseInsensitiveContains($0) }
        }
    }

    private func load() async {
        loadError = nil
        do {
            models = try await OpenRouter.models()
            selection = currentID
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func pick(_ id: String?) {
        guard let picked = models?.first(where: { $0.id == id }) else { return }
        onPick(picked)
        dismiss()
    }
}

private struct ModelRow: View {
    let model: OpenRouter.Model

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(model.name)
                if model.efforts != nil {
                    Text("Reasoning")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: .capsule)
                }
            }
            Text([model.id, model.price].compactMap(\.self).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
