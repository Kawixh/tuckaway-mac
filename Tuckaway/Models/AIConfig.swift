import Foundation

/// App-wide choice of which AI sorts files. The OpenRouter API key lives in the Keychain, not here.
struct AIConfig: Codable, Hashable, Sendable {
    enum Provider: String, Codable, Sendable {
        case apple
        case openRouter
    }

    var provider = Provider.apple
    /// Snapshot of the model picked from OpenRouter's catalog.
    var model: OpenRouter.Model?
    /// OpenRouter provider tag, e.g. "azure". Nil lets OpenRouter route.
    var endpoint: String?
    /// Reasoning effort, e.g. "low". Nil uses the model's default.
    var effort: String?
}
