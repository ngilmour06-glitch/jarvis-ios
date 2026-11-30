import SwiftUI

enum OrbMood: Equatable {
    case idle, listening, thinking, speaking
}

/// A floating, glowing blue orb that breathes, listens, thinks and speaks.
struct OrbView: View {
    var mood: OrbMood
    /// Microphone loudness 0...1 while listening.
    var level: CGFloat = 0
    /// Increments on every spoken word.
    var beat: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastBeat = Date.distantPast

    private let core = Color(red: 0.55, green: 0.86, blue: 1.0)
    private let deep = Color(red: 0.05, green: 0.38, blue: 0.95)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let since = context.date.timeIntervalSince(lastBeat)
            let pulse = since < 0.35 ? (0.35 - since) / 0.35 : 0
            let scale = scale(t: t, pulse: pulse)
            let glow = glowStrength(t: t, pulse: pulse)
            ZStack {
                // Outer halo
                Circle()
                    .fill(RadialGradient(colors: [deep.opacity(0.55 * glow), .clear], center: .center,
                                         startRadius: 40, endRadius: 210))
                    .frame(width: 420, height: 420)
                    .blur(radius: 30)
                // Soft corona
                Circle()
                    .fill(core.opacity(0.18 + 0.2 * glow))
                    .frame(width: 210, height: 210)
                    .blur(radius: 38)
                // Thinking ring
                if mood == .thinking {
                    Circle()
                        .trim(from: 0, to: 0.72)
                        .stroke(AngularGradient(colors: [.clear, core, .white, core.opacity(0)], center: .center),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 196, height: 196)
                        .rotationEffect(.radians(t * 2.6))
                        .blur(radius: 1.2)
                }
                // Core sphere
                Circle()
                    .fill(RadialGradient(colors: [.white, core, deep, deep.opacity(0.15)],
                                         center: UnitPoint(x: 0.42 + 0.04 * sin(t * 0.7), y: 0.38 + 0.04 * cos(t * 0.6)),
                                         startRadius: 2, endRadius: 92))
                    .frame(width: 168, height: 168)
                    .overlay(
                        Circle().stroke(Color.white.opacity(0.35), lineWidth: 1).blur(radius: 1.5)
                    )
                    .shadow(color: core.opacity(0.9 * glow), radius: 34)
                    .shadow(color: deep.opacity(0.8 * glow), radius: 70)
                    // Shimmer band
                    .overlay(
                        Circle()
                            .fill(AngularGradient(colors: [.clear, .white.opacity(0.22), .clear, core.opacity(0.18), .clear],
                                                  center: .center))
                            .rotationEffect(.radians(t * 0.5))
                            .blendMode(.screen)
                    )
            }
            .scaleEffect(scale)
            .offset(y: reduceMotion ? 0 : CGFloat(sin(t * 0.8) * 6))
        }
        .frame(width: 320, height: 320)
        .onChange(of: beat) { _, _ in lastBeat = Date() }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
    }

    private func scale(t: Double, pulse: Double) -> CGFloat {
        switch mood {
        case .idle: return 1 + 0.035 * CGFloat(sin(t * 1.3))
        case .listening: return 1 + 0.06 * CGFloat(sin(t * 3)) * 0.3 + 0.32 * level
        case .thinking: return 0.94 + 0.03 * CGFloat(sin(t * 5))
        case .speaking: return 1.02 + 0.09 * CGFloat(pulse) + 0.22 * level + 0.015 * CGFloat(sin(t * 9))
        }
    }

    private func glowStrength(t: Double, pulse: Double) -> Double {
        switch mood {
        case .idle: return 0.65 + 0.15 * sin(t * 1.3)
        case .listening: return 0.8 + 0.6 * Double(level)
        case .thinking: return 0.75 + 0.2 * sin(t * 4)
        case .speaking: return 0.9 + 0.5 * pulse + 0.5 * Double(level)
        }
    }

    private var label: String {
        switch mood {
        case .idle: return "JARVIS. Tap to talk."
        case .listening: return "JARVIS is listening. Tap to send."
        case .thinking: return "JARVIS is thinking."
        case .speaking: return "JARVIS is speaking. Tap to interrupt."
        }
    }
}

/// One spoken sentence on the orb screen.
struct OrbLine: Identifiable, Equatable {
    let id = UUID()
    let fromJarvis: Bool
    var text: String
}

/// Shows the first part of `text` in proportion to how much has been spoken, word by word.
func revealWords(_ text: String, fraction: Double) -> String {
    let words = text.split(separator: " ", omittingEmptySubsequences: false)
    let count = min(words.count, Int((Double(words.count) * max(0, min(1, fraction))).rounded(.up)))
    return words.prefix(count).joined(separator: " ")
}

/// Voice-first home: dark screen, floating orb, hands-free conversation, live blue transcript.
struct OrbHomeView: View {
    @AppStorage("jarvis.server") private var server = ""
    @AppStorage("jarvis.conversation") private var conversationID = 1
    @State private var token = JarvisCredentials.read() ?? ""
    @StateObject private var voiceIn = VoiceInput()
    @StateObject private var voiceOut = VoiceOutput()
    @State private var mood: OrbMood = .idle
    @State private var talking = false          // hands-free conversation is on
    @State private var lines: [OrbLine] = []
    @State private var listeningLine: UUID?     // your sentence being heard
    @State private var speakingLine: UUID?      // JARVIS's sentence being spoken
    @State private var notice = ""
    @State private var showSettings = false
    @State private var browser: BrowserLaunch?
    @State private var lastHeard = Date()
    @State private var silenceWatch: Task<Void, Never>?
    @State private var reply: Task<Void, Never>?
    @State private var greetedAt = Date.distantPast
    @Environment(\.scenePhase) private var scenePhase

    private let blue = Color(red: 0.55, green: 0.86, blue: 1.0)

    private var client: JarvisClient? {
        guard let url = JarvisView.serverURL(server), !token.isEmpty else { return nil }
        return JarvisClient(baseURL: url, token: token)
    }

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.02, green: 0.06, blue: 0.13), .black],
                           center: .center, startRadius: 20, endRadius: 600)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    if client != nil {
                        Button { openBrowser() } label: {
                            Image(systemName: "globe").font(.body).frame(width: 40, height: 40)
                        }
                        .foregroundStyle(.white.opacity(0.22))
                        .accessibilityLabel("JARVIS Browser")
                    }
                    Button { openSettings() } label: {
                        Image(systemName: "gearshape").font(.body).frame(width: 40, height: 40)
                    }
                    .foregroundStyle(.white.opacity(0.22))
                    .accessibilityLabel("Connection and help")
                }
                .padding(.horizontal, 20).padding(.top, 6)
                OrbView(mood: mood, level: CGFloat(mood == .speaking ? voiceOut.level : voiceIn.level), beat: voiceOut.beat)
                    .contentShape(Circle())
                    .onTapGesture { tapOrb() }
                    .onLongPressGesture(minimumDuration: 0.6) { endConversation() }
                    .padding(.top, 10)
                transcript
                    .accessibilityLabel(status)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings, onDismiss: {
            token = JarvisCredentials.read() ?? ""
            greet()
        }) {
            ConnectionView(endpoint: server.isEmpty ? ConnectionView.defaultServer : server, token: token) { endpoint, value in
                try JarvisCredentials.save(value)
                token = value
                server = endpoint.absoluteString
            }
        }
        .fullScreenCover(item: $browser) { launch in
            if let client {
                BrowserAgentView(client: client, launch: launch) { summary in
                    if !summary.isEmpty { _ = add(summary, fromJarvis: true) }
                }
            }
        }
        .onChange(of: voiceIn.transcript) { _, text in
            guard voiceIn.listening, let id = listeningLine else { return }
            update(id, text)
            lastHeard = Date()
        }
        .onChange(of: voiceIn.listening) { _, on in
            if !on && mood == .listening { finishListening() }
        }
        .onChange(of: voiceIn.problem) { _, text in if !text.isEmpty { notice = text; endConversation() } }
        .task { greet() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: greet()
            case .background: endConversation()
            default: break
            }
        }
        .onOpenURL { url in
            // jarvis://listen from the widget, Control Center or Action button.
            guard url.scheme == "jarvis", url.host == "listen" else { return }
            showSettings = false
            browser = nil
            endConversation()
            guard client != nil else { return }
            talking = true
            listen()
        }
    }

    /// The conversation so far, in blue; JARVIS's words appear as he says them.
    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    if !notice.isEmpty {
                        Text(notice).font(.footnote).foregroundStyle(.orange.opacity(0.9))
                    }
                    ForEach(lines) { line in
                        let shown = line.id == speakingLine ? revealWords(line.text, fraction: voiceOut.progress) : line.text
                        Text(shown.isEmpty ? " " : shown)
                            .font(line.fromJarvis ? .title3.weight(.regular) : .body.weight(.light))
                            .foregroundStyle(line.fromJarvis ? blue : blue.opacity(0.62))
                            .shadow(color: line.fromJarvis ? blue.opacity(0.55) : .clear, radius: 8)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .animation(.easeOut(duration: 0.18), value: shown)
                            .id(line.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
            }
            .mask(LinearGradient(colors: [.clear, .black, .black, .black], startPoint: .top, endPoint: .bottom))
            .onChange(of: lines) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: voiceOut.progress) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .frame(maxHeight: .infinity)
    }

    /// "Open your browser" (optionally "… and find X") → the task for the browser, or nil if not a browser command.
    static func browserCommand(_ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
        let pattern = #"^(?:hey\s+)?(?:jarvis[,\s]+)?(?:please\s+|can you\s+|could you\s+)?(?:open|launch|pull up|bring up|start|go to)\s+(?:up\s+)?(?:your|the|my|a)?\s*browser(?:\s*(?:,|and|to|then)\s*(?:then\s+)?(.+))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)) else { return nil }
        if let range = Range(match.range(at: 1), in: clean) {
            return String(clean[range]).trimmingCharacters(in: .whitespaces)
        }
        return ""
    }

    private var status: String {
        if client == nil { return "TAP TO CONNECT" }
        switch mood {
        case .idle: return talking ? "" : "TAP TO TALK"
        case .listening: return "LISTENING"
        case .thinking: return "THINKING"
        case .speaking: return ""
        }
    }

    private func update(_ id: UUID, _ text: String) {
        if let index = lines.firstIndex(where: { $0.id == id }) { lines[index].text = text }
    }

    private func add(_ text: String, fromJarvis: Bool) -> UUID {
        let line = OrbLine(fromJarvis: fromJarvis, text: text)
        lines.append(line)
        if lines.count > 40 { lines.removeFirst(lines.count - 40) }
        return line.id
    }

    private func openSettings() {
        endConversation()
        showSettings = true
    }

    private func openBrowser() {
        endConversation()
        browser = BrowserLaunch(goal: nil, conversation: conversationID)
    }

    private func tapOrb() {
        guard client != nil else { openSettings(); return }
        switch mood {
        case .idle:
            talking = true
            listen()
        case .listening:
            voiceIn.stop()           // triggers finishListening via onChange
        case .speaking:
            voiceOut.stop()
            speakingLine = nil
            listen()
        case .thinking:
            break
        }
    }

    private func listen() {
        mood = .listening
        notice = ""
        lastHeard = Date()
        listeningLine = add("", fromJarvis: false)
        Task { await voiceIn.start() }
        // Stop on its own after a pause in speech.
        silenceWatch?.cancel()
        silenceWatch = Task { @MainActor in
            while !Task.isCancelled && mood == .listening {
                try? await Task.sleep(for: .milliseconds(250))
                let quiet = Date().timeIntervalSince(lastHeard)
                if !voiceIn.transcript.isEmpty && quiet > 1.4 { voiceIn.stop(); break }
                if voiceIn.transcript.isEmpty && quiet > 8 { voiceIn.stop(); break }
            }
        }
    }

    private func finishListening() {
        silenceWatch?.cancel()
        let heard = voiceIn.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = listeningLine {
            if heard.isEmpty { lines.removeAll { $0.id == id } } else { update(id, heard) }
        }
        listeningLine = nil
        guard !heard.isEmpty, let client else {
            mood = .idle
            talking = false
            return
        }
        if let task = Self.browserCommand(heard) {
            talking = false
            mood = .idle
            browser = BrowserLaunch(goal: task.isEmpty ? nil : task, conversation: conversationID)
            return
        }
        mood = .thinking
        reply = Task { @MainActor in
            var answer = ""
            do {
                for try await piece in client.stream(heard, conversation: conversationID) { answer += piece }
            } catch {
                notice = error.localizedDescription
                mood = .idle
                talking = false
                return
            }
            say(answer)
        }
    }

    /// Adds JARVIS's sentence and reveals it word by word as he speaks it.
    private func say(_ text: String, greeting: Bool = false) {
        let spoken = VoiceOutput.plain(text)
        speakingLine = add(spoken, fromJarvis: true)
        mood = .speaking
        let next = {
            speakingLine = nil
            if talking {
                listen()
            } else {
                mood = .idle
                if greeting && client == nil {
                    voiceOut.speak("I'm not connected yet, sir. Tap me to connect.")
                }
            }
        }
        if greeting { voiceOut.greet(using: client, then: next) } else { voiceOut.speak(spoken, using: client, then: next) }
    }

    /// Opens every visit with "Hello, sir.", then listens.
    private func greet() {
        guard !showSettings, browser == nil, mood == .idle, !talking,
              Date().timeIntervalSince(greetedAt) > 3 else { return }
        greetedAt = Date()
        talking = client != nil
        say("Hello, sir.", greeting: true)
        if client == nil {
            notice = "Not connected yet. Tap the orb to connect."
        }
    }

    private func endConversation() {
        talking = false
        silenceWatch?.cancel()
        reply?.cancel()
        voiceIn.stop()
        voiceOut.stop()
        if let id = listeningLine, voiceIn.transcript.isEmpty { lines.removeAll { $0.id == id } }
        listeningLine = nil
        speakingLine = nil
        mood = .idle
    }
}
