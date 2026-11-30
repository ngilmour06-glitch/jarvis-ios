import CryptoKit
import Foundation
import Security

struct JarvisMessage: Decodable, Identifiable, Equatable {
    let id: Int
    let role: String
    let text: String
    let state: String?
    let result: String?
}

struct JarvisConversation: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let updated: Int?
}

struct JarvisMemory: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let text: String
}

/// One line of the /chat/stream event stream.
struct JarvisStreamEvent: Decodable, Equatable {
    let delta: String?
    let done: Bool?
    let answer: String?
    let error: String?

    static func parse(_ line: String) -> JarvisStreamEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return try? JSONDecoder().decode(JarvisStreamEvent.self, from: Data(json.utf8))
    }
}

struct JarvisTaskItem: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let prompt: String
    let state: String?
    let conversation: Int?
}

struct JarvisClaim: Decodable, Sendable {
    let id: Int
    let prompt: String
    let lease: String
}

/// One step from the browser planner (/plan).
struct PlanAction: Codable, Equatable, Sendable {
    let type: String
    let tab: Int?
    let control: Int?
    let url: String?
    let value: String?
    let text: String?
    var x: Double? = nil
    var y: Double? = nil

    var dictionary: [String: Any] {
        var d: [String: Any] = ["type": type]
        d["tab"] = tab ?? NSNull(); d["control"] = control ?? NSNull()
        d["url"] = url ?? NSNull(); d["value"] = value ?? NSNull(); d["text"] = text ?? NSNull()
        d["x"] = x ?? NSNull(); d["y"] = y ?? NSNull()
        return d
    }
}

struct JarvisClient: Sendable {
    let baseURL: URL
    let token: String

    enum Route: String {
        case chat, task
    }

    func conversation(_ id: Int = 1) async throws -> [JarvisMessage] {
        struct Response: Decodable { let messages: [JarvisMessage] }
        let data = try await request("conversation", query: [URLQueryItem(name: "id", value: String(id))])
        return try JSONDecoder().decode(Response.self, from: data).messages
    }

    func conversations() async throws -> [JarvisConversation] {
        struct Response: Decodable { let conversations: [JarvisConversation] }
        let data = try await request("conversations")
        return try JSONDecoder().decode(Response.self, from: data).conversations
    }

    func createConversation() async throws -> JarvisConversation {
        let data = try await request("conversations", body: [:])
        return try JSONDecoder().decode(JarvisConversation.self, from: data)
    }

    func rename(_ id: Int, to title: String) async throws {
        _ = try await request("conversations/rename", body: ["id": id, "title": title])
    }

    func archive(_ id: Int) async throws {
        _ = try await request("conversations/archive", body: ["id": id])
    }

    /// Sends a chat message and returns JARVIS's answer.
    func ask(_ prompt: String, conversation: Int = 1) async throws -> String {
        struct Answer: Decodable { let answer: String }
        let data = try await request(Route.chat.rawValue, body: ["prompt": prompt, "conversation": conversation])
        return try JSONDecoder().decode(Answer.self, from: data).answer
    }

    /// Secret address of the Claude connector (matches Backend/server/mcp.mjs).
    static func connectorKey(token: String) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data("jarvis-mcp-v1".utf8),
                                                   using: SymmetricKey(data: Data(token.utf8)))
        return String(code.map { String(format: "%02x", $0) }.joined().prefix(40))
    }

    var connectorURL: URL { baseURL.appendingPathComponent("mcp/" + Self.connectorKey(token: token)) }

    /// The client for the saved connection, if JARVIS has been connected.
    static func saved() -> JarvisClient? {
        guard let server = UserDefaults.standard.string(forKey: "jarvis.server"),
              let url = JarvisView.serverURL(server),
              let token = JarvisCredentials.read(), !token.isEmpty else { return nil }
        return JarvisClient(baseURL: url, token: token)
    }

    func submit(_ prompt: String, to route: Route, conversation: Int = 1) async throws {
        _ = try await request(route.rawValue, body: ["prompt": prompt, "conversation": conversation])
    }

    func tasks() async throws -> [JarvisTaskItem] {
        struct Response: Decodable { let tasks: [JarvisTaskItem] }
        return try JSONDecoder().decode(Response.self, from: try await request("tasks")).tasks
    }

    /// Queues a browser task in a conversation and returns its ID.
    func queue(_ prompt: String, conversation: Int) async throws -> Int {
        struct Created: Decodable { let id: Int }
        let data = try await request(Route.task.rawValue, body: ["prompt": prompt, "conversation": conversation])
        return try JSONDecoder().decode(Created.self, from: data).id
    }

    func claim(_ id: Int) async throws -> JarvisClaim {
        try JSONDecoder().decode(JarvisClaim.self, from: try await request("claim", body: ["id": id]))
    }

    func finish(_ id: Int, lease: String, result: String) async throws {
        _ = try await request("finish", body: ["id": id, "lease": lease, "result": String(result.prefix(12000))])
    }

    /// Asks the planner for the next browser step.
    func plan(_ body: [String: Any]) async throws -> PlanAction {
        try JSONDecoder().decode(PlanAction.self, from: try await request("plan", body: body, timeout: 40))
    }

    /// Natural-sounding speech (MP3) for a reply.
    func speech(_ text: String) async throws -> Data {
        try await request("speak", body: ["text": String(text.prefix(2000))], timeout: 40)
    }

    func memories() async throws -> [JarvisMemory] {
        struct Response: Decodable { let memories: [JarvisMemory] }
        return try JSONDecoder().decode(Response.self, from: try await request("memories")).memories
    }

    func addMemory(_ text: String) async throws {
        _ = try await request("memories", body: ["text": text])
    }

    func deleteMemory(_ id: Int) async throws {
        _ = try await request("memories/delete", body: ["id": id])
    }

    /// Streams a chat reply piece by piece. Throws `notFound` on backends without streaming.
    func stream(_ prompt: String, conversation: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = Self.url(base: baseURL, path: "chat/stream", query: []) else {
                        throw JarvisError.invalidResponse
                    }
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 95
                    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONSerialization.data(withJSONObject: ["prompt": prompt, "conversation": conversation])
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw JarvisError.invalidResponse }
                    if http.statusCode == 404 { throw JarvisError.notFound("Streaming unavailable.") }
                    guard (200..<300).contains(http.statusCode) else {
                        var body = Data()
                        for try await byte in bytes { body.append(byte); if body.count > 4096 { break } }
                        struct Failure: Decodable { let error: String }
                        let message = try? JSONDecoder().decode(Failure.self, from: body).error
                        throw JarvisError.server(message ?? "Server returned HTTP \(http.statusCode).")
                    }
                    for try await line in bytes.lines {
                        guard let event = JarvisStreamEvent.parse(line) else { continue }
                        if let error = event.error { throw JarvisError.server(error) }
                        if let delta = event.delta { continuation.yield(delta) }
                        if event.done == true { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func url(base: URL, path: String, query: [URLQueryItem]) -> URL? {
        guard var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        else { return nil }
        if !query.isEmpty { parts.queryItems = query }
        return parts.url
    }

    private func request(_ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil,
                         timeout: TimeInterval = 35) async throws -> Data {
        guard let url = Self.url(base: baseURL, path: path, query: query) else { throw JarvisError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw JarvisError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            struct Failure: Decodable { let error: String }
            let message = try? JSONDecoder().decode(Failure.self, from: data).error
            if http.statusCode == 404 { throw JarvisError.notFound(message ?? "Not found.") }
            throw JarvisError.server(message ?? "Server returned HTTP \(http.statusCode).")
        }
        return data
    }
}

enum JarvisError: LocalizedError {
    case invalidResponse
    case server(String)
    case notFound(String)
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "JARVIS received an invalid response."
        case .server(let message), .notFound(let message): return message
        case .keychain(let status): return "Could not update the saved token (\(status))."
        }
    }
}

enum JarvisCredentials {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "com.noahgilmour.jarvis",
         kSecAttrAccount as String: "server-token"]
    }

    static func read() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(query as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var request = query
            request[kSecValueData as String] = data
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw JarvisError.keychain(status) }
    }
}
