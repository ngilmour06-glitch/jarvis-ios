import XCTest
@testable import Jarvis

final class ServerURLTests: XCTestCase {
    func testAcceptsPlainHTTPSOrigins() {
        XCTAssertEqual(JarvisView.serverURL("https://jarvis.example.com")?.host, "jarvis.example.com")
        XCTAssertNotNil(JarvisView.serverURL("  https://jarvis.example.com/  "))
        XCTAssertNotNil(JarvisView.serverURL("https://jarvis.example.com:8787"))
    }

    func testRejectsUnsafeOrAmbiguousAddresses() {
        for value in ["", "http://jarvis.example.com", "jarvis.example.com",
                      "https://user:pass@jarvis.example.com", "https://jarvis.example.com/api",
                      "https://jarvis.example.com?x=1", "https://jarvis.example.com#top", "https://"] {
            XCTAssertNil(JarvisView.serverURL(value), value)
        }
    }
}

final class MessageDecodingTests: XCTestCase {
    func testDecodesChatAndSafariMessages() throws {
        let json = """
        {"messages":[
          {"id":1,"role":"user","text":"Hi","state":null,"result":null},
          {"id":2,"role":"user","text":"Find it","state":"done","result":"Found"}
        ]}
        """
        struct Response: Decodable { let messages: [JarvisMessage] }
        let messages = try JSONDecoder().decode(Response.self, from: Data(json.utf8)).messages
        XCTAssertEqual(messages.map(\.id), [1, 2])
        XCTAssertNil(messages[0].state)
        XCTAssertEqual(messages[1].result, "Found")
    }
}

final class ErrorTextTests: XCTestCase {
    func testServerMessagesReachTheUser() {
        XCTAssertEqual(JarvisError.server("Invalid access token").errorDescription, "Invalid access token")
        XCTAssertNotNil(JarvisError.invalidResponse.errorDescription)
        XCTAssertTrue(JarvisError.keychain(-25300).errorDescription?.contains("-25300") == true)
    }
}
