import AppIntents

/// "Ask JARVIS" for Siri, Shortcuts, Spotlight and the Action button.
struct AskJarvisIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask JARVIS"
    static let description = IntentDescription("Ask JARVIS a question and hear the answer.")
    static let openAppWhenRun = false

    @Parameter(title: "Question", requestValueDialog: "What would you like to ask, sir?")
    var question: String

    static var parameterSummary: some ParameterSummary { Summary("Ask JARVIS \(\.$question)") }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let client = JarvisClient.saved() else {
            throw JarvisIntentError.notConnected
        }
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 4000 else { throw JarvisIntentError.badQuestion }
        let answer = try await client.ask(text)
        return .result(value: answer, dialog: IntentDialog(stringLiteral: VoiceOutput.plain(answer)))
    }
}

/// Queue a browser task for the JARVIS Safari extension.
struct SendToSafariIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Task to JARVIS in Safari"
    static let description = IntentDescription("Queue a task. Run it from the JARVIS panel in Safari.")
    static let openAppWhenRun = false

    @Parameter(title: "Task")
    var task: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = JarvisClient.saved() else { throw JarvisIntentError.notConnected }
        let text = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 4000 else { throw JarvisIntentError.badQuestion }
        try await client.submit(text, to: .task)
        return .result(dialog: "Queued. Open JARVIS in Safari and tap Run from JARVIS.")
    }
}

enum JarvisIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notConnected, badQuestion

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notConnected: return "Open JARVIS and connect it to your server first."
        case .badQuestion: return "Ask something up to 4,000 characters long."
        }
    }
}

struct JarvisShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskJarvisIntent(),
                    phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question", "Hey \(.applicationName)"],
                    shortTitle: "Ask JARVIS",
                    systemImageName: "waveform")
        AppShortcut(intent: SendToSafariIntent(),
                    phrases: ["Send a task to \(.applicationName) in Safari"],
                    shortTitle: "Safari Task",
                    systemImageName: "safari")
    }
}
