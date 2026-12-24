import AppKit
import CryptoKit
import Network

extension OpenRouter {
    /// Signs in through the browser with OpenRouter's PKCE flow and returns a new API key.
    /// OpenRouter makes a new key on every sign-in, so the app only offers this while it has no key.
    static func signIn() async throws -> String {
        let done = Trace.begin()
        defer { done("") }
        let verifier = base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = UUID().uuidString

        let server = try CallbackServer(state: state)
        let code = try await server.waitForCode { port in
            var url = URL(string: "https://openrouter.ai/auth")!
            url.append(queryItems: [
                URLQueryItem(name: "callback_url", value: "http://localhost:\(port)/callback"),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "key_label", value: "Tuckaway"),
            ])
            Task { @MainActor in NSWorkspace.shared.open(url) }
        }

        var request = URLRequest(url: base.appending(path: "auth/keys"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "code": code, "code_verifier": verifier, "code_challenge_method": "S256",
        ])
        struct Reply: Decodable { let key: String }
        return try await send(request, as: Reply.self).key
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}

/// A one-shot web server on the loopback interface that catches OpenRouter's redirect back to the app.
///
/// Every stored var is touched only on `queue`, which makes the unchecked `Sendable` safe.
private final class CallbackServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.kawish.Tuckaway.signin")
    private let listener: NWListener
    private let state: String
    private var continuation: CheckedContinuation<String, any Error>?
    private var isDone = false

    init(state: String) throws {
        let parameters = NWParameters.tcp
        // Loopback only, so nothing else on the network can reach the port.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        self.state = state
    }

    /// Starts listening, calls `ready` with the port, and returns the code the browser brings back.
    func waitForCode(ready: @escaping @Sendable (UInt16) -> Void) async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    guard !isDone else { return continuation.resume(throwing: CancellationError()) }
                    self.continuation = continuation
                    listener.stateUpdateHandler = { [self] state in
                        switch state {
                        case .ready: if let port = listener.port?.rawValue { ready(port) }
                        case .failed(let error): finish(.failure(error))
                        default: break
                        }
                    }
                    listener.newConnectionHandler = { [self] in handle($0) }
                    listener.start(queue: queue)
                }
            }
        } onCancel: {
            queue.async { self.finish(.failure(CancellationError())) }
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] data, _, _, _ in
            // The first line is "GET /callback?code=…&state=… HTTP/1.1".
            let line = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\r\n").first ?? ""
            let parts = line.split(separator: " ")
            guard parts.count > 1, parts[1].hasPrefix("/callback"), !isDone else {
                connection.cancel() // the browser asking for a favicon, or a late duplicate
                return
            }
            let items = URLComponents(string: String(parts[1]))?.queryItems ?? []
            let code = items.first { $0.name == "code" }?.value
            let matches = items.first { $0.name == "state" }?.value == state
            let result: Result<String, any Error> = if let code, matches {
                .success(code)
            } else {
                .failure(OpenRouter.Failure(message: "OpenRouter sign-in didn't finish."))
            }

            let message = if case .success = result {
                "Signed in. You can close this tab and go back to Tuckaway."
            } else {
                "Sign-in didn't finish. You can close this tab and try again from Tuckaway."
            }
            let body = "<!doctype html><meta charset=utf-8><title>Tuckaway</title><p style=\"font: 15px -apple-system; margin: 40px\">\(message)</p>"
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            finish(result)
        }
    }

    private func finish(_ result: Result<String, any Error>) {
        guard !isDone else { return }
        isDone = true
        listener.cancel()
        continuation?.resume(with: result)
        continuation = nil
    }
}
