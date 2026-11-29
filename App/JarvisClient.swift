import Foundation
import Security

struct JarvisMessage: Decodable, Identifiable {
    let id: Int
    let role: String
    let text: String
    let state: String?
    let result: String?
}

struct JarvisClient: Sendable {
    let baseURL: URL
    let token: String

    enum Route: String {
        case conversation, chat, task
    }

    func conversation() async throws -> [JarvisMessage] {
        struct Response: Decodable { let messages: [JarvisMessage] }
        let data = try await request(.conversation)
        return try JSONDecoder().decode(Response.self, from: data).messages
    }

    func submit(_ prompt: String, to route: Route) async throws {
        _ = try await request(route, prompt: prompt)
    }

    private func request(_ route: Route, prompt: String? = nil) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(route.rawValue))
        request.timeoutInterval = 35
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let prompt {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["prompt": prompt])
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw JarvisError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            struct Failure: Decodable { let error: String }
            let message = try? JSONDecoder().decode(Failure.self, from: data).error
            throw JarvisError.server(message ?? "Server returned HTTP \(http.statusCode).")
        }
        return data
    }
}

enum JarvisError: LocalizedError {
    case invalidResponse
    case server(String)
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "JARVIS received an invalid response."
        case .server(let message): return message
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
