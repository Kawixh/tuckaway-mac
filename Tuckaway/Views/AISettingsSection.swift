import SwiftUI

/// Which AI sorts files for folders that have AI sorting on.
struct AISettingsSection: View {
    @Bindable var model: AppModel
    @State private var isPickingModel = false
    @State private var signIn: Task<Void, Never>?
    @State private var signInError: String?

    var body: some View {
        let _ = Trace.render(Self.self)
        Section {
            Toggle("Sort with AI", isOn: $model.ai.isOn)
            if model.ai.isOn { providerRows }
        } header: {
            Text("AI Sorting")
        } footer: {
            Text(footer).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $isPickingModel) {
            ModelPickerView(currentID: model.ai.model?.id) { picked, provider in
                model.ai.model = picked
                model.ai.endpoint = provider
                if let effort = model.ai.effort, picked.efforts?.contains(effort) != true { model.ai.effort = nil }
            }
        }
    }

    @ViewBuilder private var providerRows: some View {
        Picker("Runs on", selection: $model.ai.provider) {
            Text("This Mac (Apple Intelligence)").tag(AIConfig.Provider.apple)
            Text("OpenRouter (cloud)").tag(AIConfig.Provider.openRouter)
        }

        switch model.ai.provider {
        case .apple:
            LabeledContent("Status", value: AISorter.appleStatus ?? "Ready")
        case .openRouter:
            keyRows
            LabeledContent {
                Button(model.ai.model == nil ? "Choose…" : "Change…") { isPickingModel = true }
            } label: {
                Text("Model")
                if let chosen = model.ai.model {
                    Text([chosen.name, chosen.price.map { "\($0) per 1M input tokens" }].compactMap(\.self).joined(separator: " · "))
                } else {
                    Text("None chosen yet")
                }
            }
            if let chosen = model.ai.model {
                providerPicker
                    .task(id: chosen.id) {
                        let fetched = try? await OpenRouter.endpoints(for: chosen.id)
                        guard !Task.isCancelled else { return }
                        let loaded = fetched ?? model.endpoints[chosen.id] ?? []
                        model.endpoints[chosen.id] = loaded
                        // A provider picked through search is a bare slug ("deepinfra"); use its listed tag ("deepinfra/turbo").
                        if let saved = model.ai.endpoint, !loaded.contains(where: { $0.tag == saved }),
                           let match = loaded.first(where: { $0.tag.hasPrefix(saved + "/") }) {
                            model.ai.endpoint = match.tag
                        }
                    }
                if let efforts = chosen.efforts {
                    Picker("Reasoning", selection: $model.ai.effort) {
                        Text("Model default").tag(String?.none)
                        ForEach(efforts, id: \.self) { Text(effortName($0)).tag(Optional($0)) }
                    }
                }
            }
        }
    }

    /// Sign in only while there's no key: OpenRouter makes a new key on every sign-in.
    @ViewBuilder private var keyRows: some View {
        if model.openRouterKey.isEmpty {
            LabeledContent("Account") {
                if let signIn {
                    HStack {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { signIn.cancel() }
                    }
                } else {
                    Button("Sign In with OpenRouter…") { startSignIn() }
                }
            }
            SecureField("Or paste a key", text: $model.openRouterKey, prompt: Text("sk-or-…"))
            if let signInError {
                Text(signInError).foregroundStyle(.red)
            }
        } else {
            LabeledContent {
                Button("Remove Key") { model.openRouterKey = "" }
            } label: {
                Text("API key")
                Text("Saved in your keychain. Removing it here doesn't delete it on OpenRouter.")
            }
        }
    }

    private func startSignIn() {
        signInError = nil
        signIn = Task {
            defer { signIn = nil }
            do {
                model.openRouterKey = try await OpenRouter.signIn()
            } catch is CancellationError {
            } catch {
                Trace.error("Sign-in failed", error)
                signInError = error.localizedDescription
            }
        }
    }

    /// Nil until the chosen model's list first loads.
    private var endpoints: [OpenRouter.Endpoint]? { model.ai.model.flatMap { model.endpoints[$0.id] } }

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
        guard model.ai.isOn else {
            return "Folders sort by file type. Turn this on to let AI name folders by what files are about, then choose which folders use it."
        }
        return switch model.ai.provider {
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
