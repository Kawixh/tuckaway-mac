import SwiftUI

/// Which AI sorts files for folders that have AI sorting on.
struct AISettingsSection: View {
    @Bindable var model: AppModel
    @State private var isPickingModel = false
    @State private var endpoints: [OpenRouter.Endpoint]?

    var body: some View {
        Section {
            Picker("Sort with", selection: $model.ai.provider) {
                Text("Apple Intelligence").tag(AIConfig.Provider.apple)
                Text("OpenRouter").tag(AIConfig.Provider.openRouter)
            }

            switch model.ai.provider {
            case .apple:
                LabeledContent("Status", value: AISorter.appleStatus ?? "Ready")
            case .openRouter:
                SecureField("API key", text: $model.openRouterKey, prompt: Text("sk-or-…"))
                LabeledContent("Model") {
                    HStack {
                        Text(model.ai.model?.name ?? "None").foregroundStyle(.secondary)
                        Button("Choose…") { isPickingModel = true }
                    }
                }
                if let chosen = model.ai.model {
                    providerPicker
                        .task(id: chosen.id) {
                            endpoints = nil
                            endpoints = (try? await OpenRouter.endpoints(for: chosen.id)) ?? []
                        }
                    if let efforts = chosen.efforts {
                        Picker("Reasoning", selection: $model.ai.effort) {
                            Text("Model default").tag(String?.none)
                            ForEach(efforts, id: \.self) { Text(effortName($0)).tag(Optional($0)) }
                        }
                    }
                }
            }
        } header: {
            Text("AI Sorting")
        } footer: {
            Text(footer).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $isPickingModel) {
            ModelPickerView(currentID: model.ai.model?.id) { picked in
                model.ai.model = picked
                model.ai.endpoint = nil
                if let effort = model.ai.effort, picked.efforts?.contains(effort) != true { model.ai.effort = nil }
            }
        }
    }

    private var providerPicker: some View {
        Picker(selection: $model.ai.endpoint) {
            Text("Automatic").tag(String?.none)
            // Keep the saved choice selectable while the list loads or if it went away.
            if let saved = model.ai.endpoint, endpoints?.contains(where: { $0.tag == saved }) != true {
                Text(saved).tag(Optional(saved))
            }
            ForEach(endpoints ?? []) { endpoint in
                Text(endpointLabel(endpoint)).tag(Optional(endpoint.tag))
            }
        } label: {
            HStack {
                Text("Provider")
                if endpoints == nil { ProgressView().controlSize(.mini) }
            }
        }
    }

    private var footer: String {
        switch model.ai.provider {
        case .apple: "Runs on this Mac. File names and text never leave it."
        case .openRouter: "File names, and text from files when a folder allows it, are sent to OpenRouter and the model's provider."
        }
    }

    private func endpointLabel(_ endpoint: OpenRouter.Endpoint) -> String {
        endpoint.pricing?.label.map { "\(endpoint.providerName) · \($0)" } ?? endpoint.providerName
    }

    private func effortName(_ effort: String) -> String {
        switch effort {
        case "none": "Off"
        case "xhigh": "Extra high"
        default: effort.capitalized
        }
    }
}
