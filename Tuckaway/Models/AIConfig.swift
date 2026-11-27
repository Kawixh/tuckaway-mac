import Foundation

/// App-wide choice of which AI sorts files. The OpenRouter API key lives in the Keychain, not here.
struct AIConfig: Codable, Hashable, Sendable {
    enum Provider: String, Codable, Sendable {
        case apple
        case openRouter
    }

    /// Off by default: folders sort by file type until AI is turned on here and on the folder.
    var isOn = false
    var provider = Provider.apple
    /// Snapshot of the model picked from OpenRouter's catalog.
    var model: OpenRouter.Model?
    /// OpenRouter provider tag, e.g. "azure". Nil lets OpenRouter route.
    var endpoint: String?
    /// Reasoning effort, e.g. "low". Nil uses the model's default.
    var effort: String?
}

extension AIConfig {
    /// Settings saved before a field existed get its default instead of being thrown away.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try values.decodeIfPresent(Bool.self, forKey: .isOn) ?? false
        provider = try values.decodeIfPresent(Provider.self, forKey: .provider) ?? .apple
        model = try values.decodeIfPresent(OpenRouter.Model.self, forKey: .model)
        endpoint = try values.decodeIfPresent(String.self, forKey: .endpoint)
        effort = try values.decodeIfPresent(String.self, forKey: .effort)
    }
}
