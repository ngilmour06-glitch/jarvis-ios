import Foundation
import Security

struct JarvisMessage: Decodable, Identifiable {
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

    func submit(_ prompt: String, to route: Route, conversation: Int = 1) async throws {
        _ = try await request(route.rawValue, body: ["prompt": prompt, "conversation": conversation])
    }

    static func url(base: URL, path: String, query: [URLQueryItem]) -> URL? {
        guard var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        else { return nil }
        if !query.isEmpty { parts.queryItems = query }
        return parts.url
    }

    private func request(_ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> Data {
        guard let url = Self.url(base: baseURL, path: path, query: query) else { throw JarvisError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 35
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
