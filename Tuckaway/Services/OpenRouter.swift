import Foundation

/// The parts of OpenRouter's API Tuckaway uses. Listing models and providers needs no key.
enum OpenRouter {
    struct Model: Codable, Hashable, Sendable, Identifiable {
        struct Pricing: Codable, Hashable, Sendable {
            /// Dollars per token, as a decimal string.
            var prompt: String

            /// Dollars per million input tokens, or nil for routers with no fixed price.
            var dollarsPerMillion: Double? {
                Double(prompt).flatMap { $0 >= 0 ? $0 * 1_000_000 : nil }
            }

            /// "$0.15" or "Free".
            var perMillion: String? {
                dollarsPerMillion.map { $0 == 0 ? "Free" : $0.formatted(.currency(code: "USD").precision(.fractionLength(0...2))) }
            }

            /// "$0.15 / 1M input" style, for a provider menu.
            var label: String? { perMillion.map { $0 == "Free" ? $0 : "\($0) / 1M input" } }
        }

        struct Reasoning: Codable, Hashable, Sendable {
            /// Nil means every effort is accepted.
            var supportedEfforts: [String]?
            var mandatory: Bool?
        }

        var id: String
        var name: String
        var pricing: Pricing?
        var supportedParameters: [String]?
        var reasoning: Reasoning?

        /// Effort levels to offer, or nil when the model doesn't reason.
        var efforts: [String]? {
            guard reasoning != nil || supportedParameters?.contains("reasoning") == true else { return nil }
            let all = reasoning?.supportedEfforts ?? ["minimal", "low", "medium", "high", "xhigh"]
            let canTurnOff = reasoning?.mandatory != true && !all.contains("none")
            return (canTurnOff ? ["none"] : []) + all
        }

        var supportsStructuredOutput: Bool { supportedParameters?.contains("structured_outputs") == true }

        /// The lab's name: "Google" from "Google: Gemini 4", else the id's author.
        var lab: String {
            if let colon = name.firstIndex(of: ":") { return String(name[..<colon]) }
            return String(id.split(separator: "/").first ?? Substring(id))
        }

        /// The name without the lab in front: "Gemini 4" from "Google: Gemini 4".
        var shortName: String {
            guard let colon = name.firstIndex(of: ":") else { return name }
            return name[name.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        var price: String? { pricing?.perMillion }

        /// Unknown prices sort last.
        var sortPrice: Double { pricing?.dollarsPerMillion ?? .infinity }
    }

    struct Endpoint: Decodable, Hashable, Sendable, Identifiable {
        var providerName: String
        /// The slug provider routing takes, e.g. "deepinfra/fp8".
        var tag: String
        var pricing: Model.Pricing?

        var id: String { tag }
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let base = URL(string: "https://openrouter.ai/api/v1")!

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    static func models() async throws -> [Model] {
        struct Page: Decodable { let data: [Model] }
        return try await get(base.appending(path: "models"), as: Page.self).data
    }

    struct Provider: Decodable, Hashable, Sendable {
        var name: String
        var slug: String
    }

    static func providers() async throws -> [Provider] {
        struct Page: Decodable { let data: [Provider] }
        return try await get(base.appending(path: "providers"), as: Page.self).data
    }

    /// Ids of the models one provider serves.
    static func modelIDs(servedBy slug: String) async throws -> Set<String> {
        struct Page: Decodable {
            struct Entry: Decodable { let id: String }
            let data: [Entry]
        }
        var url = base.appending(path: "models")
        url.append(queryItems: [URLQueryItem(name: "providers", value: slug)])
        return Set(try await get(url, as: Page.self).data.map(\.id))
    }

    static func endpoints(for modelID: String) async throws -> [Endpoint] {
        struct Page: Decodable {
            struct Body: Decodable { let endpoints: [Endpoint] }
            let data: Body
        }
        // Model ids are "author/slug", which is exactly the path OpenRouter wants.
        return try await get(base.appending(path: "models/\(modelID)/endpoints"), as: Page.self).data.endpoints
    }

    /// Sends one chat request and returns the reply text.
    static func complete(system: String, user: String, schema: [String: Any]?, config: AIConfig, apiKey: String) async throws -> String {
        guard let model = config.model else { throw Failure(message: "Choose an OpenRouter model in Settings → AI Sorting.") }
        var body: [String: Any] = [
            "model": model.id,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        if let schema, model.supportsStructuredOutput {
            body["response_format"] = ["type": "json_schema", "json_schema": ["name": "reply", "strict": true, "schema": schema]]
        }
        if let effort = config.effort { body["reasoning"] = ["effort": effort] }
        if let tag = config.endpoint { body["provider"] = ["order": [tag], "allow_fallbacks": false] }

        var request = URLRequest(url: base.appending(path: "chat/completions"), timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Tuckaway", forHTTPHeaderField: "X-OpenRouter-Title")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }
        let reply = try await send(request, as: Reply.self)
        guard let content = reply.choices.first?.message.content, !content.isEmpty else {
            throw Failure(message: "The model sent an empty reply. Try a lower reasoning effort.")
        }
        return content
    }

    private static func get<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        try await send(URLRequest(url: url, timeoutInterval: 30), as: type)
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }

    static func send<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let done = Trace.begin(request.url?.path ?? "")
        var status = 0
        defer { done("HTTP \(status)") }
        let (data, response) = try await URLSession.shared.data(for: request)
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            switch status {
            case 401: throw Failure(message: "OpenRouter didn't accept the API key. Remove it in Settings → AI Sorting and sign in again.")
            case 402: throw Failure(message: "Your OpenRouter account is out of credits.")
            default:
                let detail = (try? decoder.decode(ErrorBody.self, from: data))?.error.message ?? "HTTP \(status)"
                throw Failure(message: "OpenRouter: \(detail)")
            }
        }
        return try decoder.decode(type, from: data)
    }
}
