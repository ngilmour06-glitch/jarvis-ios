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

final class ClientURLTests: XCTestCase {
    func testBuildsRouteAndQuery() throws {
        let base = try XCTUnwrap(URL(string: "https://jarvis.example.com"))
        let url = JarvisClient.url(base: base, path: "conversation", query: [URLQueryItem(name: "id", value: "7")])
        XCTAssertEqual(url?.absoluteString, "https://jarvis.example.com/conversation?id=7")
        XCTAssertEqual(JarvisClient.url(base: base, path: "conversations/rename", query: [])?.path,
                       "/conversations/rename")
    }

    func testDecodesConversationList() throws {
        let json = #"{"conversations":[{"id":1,"title":"Main","updated":1}]}"#
        struct Response: Decodable { let conversations: [JarvisConversation] }
        let list = try JSONDecoder().decode(Response.self, from: Data(json.utf8)).conversations
        XCTAssertEqual(list.first?.title, "Main")
    }
}

final class VoiceTextTests: XCTestCase {
    func testMarkdownIsNotReadAloud() {
        XCTAssertEqual(VoiceOutput.plain("**Done.** Use `git`"), "Done. Use git")
        XCTAssertEqual(VoiceOutput.plain("  "), "")
    }
}

final class StreamAndMarkdownTests: XCTestCase {
    func testParsesStreamLines() {
        XCTAssertEqual(JarvisStreamEvent.parse(#"data: {"delta":"Hi"}"#)?.delta, "Hi")
        XCTAssertEqual(JarvisStreamEvent.parse(#"data: {"done":true,"answer":"Hi"}"#)?.done, true)
        XCTAssertEqual(JarvisStreamEvent.parse(#"data: {"error":"nope"}"#)?.error, "nope")
        XCTAssertNil(JarvisStreamEvent.parse("event: ping"))
        XCTAssertNil(JarvisStreamEvent.parse("data: not json"))
    }

    func testInlineMarkdownRenders() {
        let text = JarvisView.rich("**Bold** and `code`")
        XCTAssertEqual(String(text.characters), "Bold and code")
        XCTAssertEqual(String(JarvisView.rich("plain\nlines").characters), "plain\nlines")
    }
}

final class BrowserTests: XCTestCase {
    func testAddressParsing() {
        XCTAssertEqual(BrowserAgent.webURL("apple.com")?.absoluteString, "https://apple.com")
        XCTAssertEqual(BrowserAgent.webURL("https://example.com/a?b=1")?.host, "example.com")
        XCTAssertNil(BrowserAgent.webURL("best pizza near me"))
        XCTAssertNil(BrowserAgent.webURL("javascript:alert(1)"))
        XCTAssertNil(BrowserAgent.webURL("file:///etc/passwd"))
    }

    func testPlanActionRoundTrip() throws {
        let json = #"{"type":"click","tab":0,"control":3,"url":null,"value":null,"text":null}"#
        let action = try JSONDecoder().decode(PlanAction.self, from: Data(json.utf8))
        XCTAssertEqual(action.control, 3)
        XCTAssertTrue(action.dictionary["url"] is NSNull)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(["action": action.dictionary]))
    }
}

final class ConnectorTests: XCTestCase {
    func testConnectorKeyMatchesBackend() {
        // Value computed by Backend/server/mcp.mjs mcpKey('t' x 40).
        XCTAssertEqual(JarvisClient.connectorKey(token: String(repeating: "t", count: 40)),
                       "663210514af49b115cd09b26b8c67e04725a2d41")
    }
}

final class VoiceChoiceTests: XCTestCase {
    func testPrefersABritishVoice() {
        // Simulators ship at least a compact en-GB voice.
        if let voice = VoiceOutput.preferredVoice() {
            XCTAssertEqual(voice.language, "en-GB")
        }
    }
}

final class PairingTests: XCTestCase {
    func testPairingLinkCarriesSettingsInFragmentOnly() throws {
        let token = String(repeating: "k", count: 40)
        let url = try XCTUnwrap(JarvisView.pairingLink(server: "https://jarvis.example.com", token: token))
        XCTAssertEqual(url.host, "jarvis.example.com")
        XCTAssertNil(url.query)
        let fragment = try XCTUnwrap(url.fragment)
        XCTAssertTrue(fragment.hasPrefix("jarvis-pair="))
        var code = String(fragment.dropFirst("jarvis-pair=".count))
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while code.count % 4 != 0 { code += "=" }
        let json = try XCTUnwrap(Data(base64Encoded: code))
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: String])
        XCTAssertEqual(decoded["token"], token)
        XCTAssertNil(JarvisView.pairingLink(server: "https://jarvis.example.com", token: "short"))
    }
}

final class TranscriptRevealTests: XCTestCase {
    func testRevealsWordsInStep() {
        let line = "Good evening sir how may I help"
        XCTAssertEqual(revealWords(line, fraction: 0), "")
        XCTAssertEqual(revealWords(line, fraction: 0.3), "Good evening sir")
        XCTAssertEqual(revealWords(line, fraction: 1), line)
        XCTAssertEqual(revealWords(line, fraction: 2), line)
    }
}

final class BrowserVoiceTests: XCTestCase {
    func testOpenBrowserCommands() {
        XCTAssertEqual(OrbHomeView.browserCommand("Jarvis, open your browser."), "")
        XCTAssertEqual(OrbHomeView.browserCommand("open the browser and find a table for two tonight"), "find a table for two tonight")
        XCTAssertEqual(OrbHomeView.browserCommand("Hey Jarvis can you pull up your browser"), "")
        XCTAssertNil(OrbHomeView.browserCommand("what's the weather"))
        XCTAssertNil(OrbHomeView.browserCommand("tell me about browser history"))
    }

    func testSpokenCommandsWhileBrowsing() {
        XCTAssertEqual(BrowserCommand.parse("Stop.", awaitingApproval: false), .stop)
        XCTAssertEqual(BrowserCommand.parse("hold on", awaitingApproval: false), .pause)
        XCTAssertEqual(BrowserCommand.parse("Continue", awaitingApproval: false), .resume)
        XCTAssertEqual(BrowserCommand.parse("yes", awaitingApproval: true), .approve)
        XCTAssertEqual(BrowserCommand.parse("no", awaitingApproval: true), .deny)
        XCTAssertEqual(BrowserCommand.parse("pick the second one", awaitingApproval: false), .instruct("pick the second one"))
        XCTAssertEqual(BrowserCommand.parse("yes", awaitingApproval: false), .instruct("yes"))
    }

    func testRiskyClicksNeedConfirmation() {
        XCTAssertTrue(BrowserCommand.isRisky("Place order"))
        XCTAssertTrue(BrowserCommand.isRisky("Book now"))
        XCTAssertTrue(BrowserCommand.isRisky("Delete account"))
        XCTAssertFalse(BrowserCommand.isRisky("Next page"))
        XCTAssertFalse(BrowserCommand.isRisky("Booking.com"))
    }
}

final class LiveTapTests: XCTestCase {
    func testTapDecodesScreenPosition() throws {
        let json = #"{"type":"tap","tab":0,"control":null,"url":null,"value":"hello","text":null,"x":0.25,"y":0.75}"#
        let action = try JSONDecoder().decode(PlanAction.self, from: Data(json.utf8))
        XCTAssertEqual(action.x, 0.25)
        XCTAssertEqual(action.y, 0.75)
        XCTAssertEqual(action.dictionary["x"] as? Double, 0.25)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(action.dictionary))
    }
}
