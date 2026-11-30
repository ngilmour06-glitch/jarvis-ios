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

/// Voice-first home: dark screen, floating orb, hands-free conversation.
struct OrbHomeView: View {
    @AppStorage("jarvis.server") private var server = ""
    @AppStorage("jarvis.conversation") private var conversationID = 1
    @State private var token = JarvisCredentials.read() ?? ""
    @StateObject private var voiceIn = VoiceInput()
    @StateObject private var voiceOut = VoiceOutput()
    @State private var mood: OrbMood = .idle
    @State private var talking = false          // hands-free conversation is on
    @State private var caption = ""
    @State private var showChats = false
    @State private var lastHeard = Date()
    @State private var silenceWatch: Task<Void, Never>?
    @State private var reply: Task<Void, Never>?
    @State private var greetedAt = Date.distantPast
    @Environment(\.scenePhase) private var scenePhase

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
                    Text("J.A.R.V.I.S.")
                        .font(.system(.footnote, design: .monospaced).weight(.semibold))
                        .tracking(4)
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                }
                .padding(.horizontal, 24).padding(.top, 8)
                Spacer()
                OrbView(mood: mood, level: CGFloat(mood == .speaking ? voiceOut.level : voiceIn.level), beat: voiceOut.beat)
                    .contentShape(Circle())
                    .onTapGesture { tapOrb() }
                    .onLongPressGesture(minimumDuration: 0.6) { endConversation() }
                Text(status)
                    .font(.system(.caption, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(Color(red: 0.55, green: 0.86, blue: 1).opacity(0.8))
                    .padding(.top, 8)
                ScrollView {
                    Text(caption)
                        .font(.title3.weight(.light))
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 28)
                        .animation(.easeOut(duration: 0.2), value: caption)
                }
                .frame(maxHeight: 170)
                .padding(.top, 14)
                Spacer()
                HStack {
                    Button { open() } label: {
                        Image(systemName: "bubble.left.and.bubble.right").font(.title3)
                            .frame(width: 54, height: 54)
                            .background(.white.opacity(0.07), in: Circle())
                    }
                    .accessibilityLabel("Chats")
                    Spacer()
                    if talking {
                        Button("End") { endConversation() }
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 20).padding(.vertical, 12)
                            .background(.white.opacity(0.08), in: Capsule())
                    }
                    Spacer()
                    Button { open() } label: {
                        Image(systemName: "keyboard").font(.title3)
                            .frame(width: 54, height: 54)
                            .background(.white.opacity(0.07), in: Circle())
                    }
                    .accessibilityLabel("Type instead")
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 28).padding(.bottom, 18)
            }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showChats, onDismiss: {
            token = JarvisCredentials.read() ?? ""
        }) {
            JarvisView(onClose: { showChats = false })
        }
        .onChange(of: voiceIn.transcript) { _, text in
            guard voiceIn.listening else { return }
            caption = text
            lastHeard = Date()
        }
        .onChange(of: voiceIn.listening) { _, on in
            if !on && mood == .listening { finishListening() }
        }
        .onChange(of: voiceIn.problem) { _, text in if !text.isEmpty { caption = text; endConversation() } }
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
            showChats = false
            endConversation()
            guard client != nil else { return }
            talking = true
            listen()
        }
    }

    private var status: String {
        if client == nil { return "TAP CHATS TO CONNECT" }
        switch mood {
        case .idle: return talking ? "" : "TAP TO TALK"
        case .listening: return "LISTENING"
        case .thinking: return "THINKING"
        case .speaking: return "SPEAKING"
        }
    }

    private func open() {
        endConversation()
        showChats = true
    }

    private func tapOrb() {
        guard client != nil else { open(); return }
        switch mood {
        case .idle:
            talking = true
            listen()
        case .listening:
            voiceIn.stop()           // triggers finishListening via onChange
        case .speaking:
            voiceOut.stop()
            listen()
        case .thinking:
            break
        }
    }

    private func listen() {
        mood = .listening
        caption = ""
        lastHeard = Date()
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
        guard !heard.isEmpty, let client else {
            mood = .idle
            talking = false
            return
        }
        mood = .thinking
        caption = ""
        reply = Task { @MainActor in
            var answer = ""
            do {
                for try await piece in client.stream(heard, conversation: conversationID) {
                    answer += piece
                    caption = answer
                }
            } catch {
                caption = error.localizedDescription
                mood = .idle
                talking = false
                return
            }
            mood = .speaking
            voiceOut.speak(answer, using: client) {
                if talking { listen() } else { mood = .idle }
            }
        }
    }

    /// Opens every visit with "Hello, sir.", then listens.
    private func greet() {
        guard client != nil, !showChats, mood == .idle, !talking,
              Date().timeIntervalSince(greetedAt) > 3 else { return }
        greetedAt = Date()
        talking = true
        mood = .speaking
        caption = "Hello, sir."
        voiceOut.greet(using: client) {
            if talking { listen() } else { mood = .idle }
        }
    }

    private func endConversation() {
        talking = false
        silenceWatch?.cancel()
        reply?.cancel()
        voiceIn.stop()
        voiceOut.stop()
        mood = .idle
    }
}
