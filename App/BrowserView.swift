import SwiftUI
import WebKit

/// Hosts whichever tab is showing; swaps the web view when the tab changes.
private struct WebViewBox: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let box = UIView()
        box.backgroundColor = .black
        place(webView, in: box)
        return box
    }

    func updateUIView(_ box: UIView, context: Context) {
        if box.subviews.first !== webView {
            box.subviews.forEach { $0.removeFromSuperview() }
            place(webView, in: box)
        }
    }

    private func place(_ view: WKWebView, in box: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            view.topAnchor.constraint(equalTo: box.topAnchor),
            view.bottomAnchor.constraint(equalTo: box.bottomAnchor)
        ])
    }
}

/// JARVIS's own browser: Noah watches, talks to the little orb, steers, and takes over whenever needed.
struct BrowserAgentView: View {
    let client: JarvisClient
    let launch: BrowserLaunch
    var done: (String) -> Void
    @StateObject private var agent: BrowserAgent
    @StateObject private var voiceIn = VoiceInput()
    @StateObject private var voiceOut = VoiceOutput()
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var addressField = ""
    @State private var lines: [OrbLine] = []
    @State private var speakingLine: UUID?
    @State private var listeningLine: UUID?
    @State private var lastHeard = Date()
    @State private var silenceWatch: Task<Void, Never>?
    @State private var expanded = true
    @State private var queued: [JarvisTaskItem] = []
    @FocusState private var editingAddress: Bool
    @FocusState private var typing: Bool

    private let blue = Color(red: 0.55, green: 0.86, blue: 1.0)

    init(client: JarvisClient, launch: BrowserLaunch, done: @escaping (String) -> Void) {
        self.client = client
        self.launch = launch
        self.done = done
        _agent = StateObject(wrappedValue: BrowserAgent(client: client))
    }

    private var mood: OrbMood {
        if voiceIn.listening { return .listening }
        if voiceOut.speaking { return .speaking }
        if agent.phase == .working { return .thinking }
        return .idle
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack(alignment: .bottomTrailing) {
                WebViewBox(webView: agent.webView)
                    .ignoresSafeArea(edges: .bottom)
                if agent.loading {
                    VStack { ProgressView().progressViewStyle(.linear).tint(blue); Spacer() }
                }
                OrbView(mood: mood, level: CGFloat(voiceOut.speaking ? voiceOut.level : voiceIn.level), beat: voiceOut.beat)
                    .scaleEffect(0.3)
                    .frame(width: 96, height: 96)
                    .contentShape(Circle())
                    .onTapGesture { tapOrb() }
                    .accessibilityLabel(voiceIn.listening ? "Stop listening" : "Talk to JARVIS")
                    .padding(.trailing, 8).padding(.bottom, 4)
            }
            drawer
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .tint(blue)
        .onAppear {
            agent.say = { text in speak(text) }
            if let first = launch.goal?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty {
                lines.append(OrbLine(fromJarvis: false, text: first))
                speak("On it, sir.")
                agent.hear(first, conversation: launch.conversation)
            } else {
                speak("Where to, sir?")
            }
        }
        .task { if launch.goal == nil { queued = (try? await client.tasks()) ?? [] } }
        .onChange(of: agent.address) { _, value in if !editingAddress { addressField = value } }
        .onChange(of: voiceIn.transcript) { _, text in
            guard voiceIn.listening, let id = listeningLine else { return }
            update(id, text)
            lastHeard = Date()
        }
        .onChange(of: voiceIn.listening) { _, on in if !on { finishListening() } }
    }

    // MARK: Pieces

    private var topBar: some View {
        HStack(spacing: 10) {
            Button("Done") { close() }
            Button { agent.webView.goBack() } label: { Image(systemName: "chevron.backward") }
                .accessibilityLabel("Back")
            TextField("Search or enter address", text: $addressField)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.webSearch)
                .focused($editingAddress)
                .submitLabel(.go)
                .onSubmit { agent.go(addressField) }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            Menu {
                ForEach(agent.tabs.indices, id: \.self) { index in
                    Button { agent.select(index) } label: {
                        Label(agent.title(index), systemImage: index == agent.current ? "checkmark" : "square.on.square")
                    }
                }
                Button { agent.newTab(BrowserAgent.home) } label: { Label("New tab", systemImage: "plus") }
                if agent.tabs.count > 1 {
                    Button(role: .destructive) { agent.closeTab(agent.current) } label: { Label("Close this tab", systemImage: "xmark") }
                }
                Divider()
                Toggle(isOn: $agent.askEveryStep) { Label("Ask before every step", systemImage: "hand.raised") }
                Button { agent.reset(); lines = []; speak("Fresh start. Where to, sir?") } label: {
                    Label("New task", systemImage: "arrow.counterclockwise")
                }
            } label: {
                Text("\(agent.tabs.count)")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 26, height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(blue, lineWidth: 1.5))
            }
            .accessibilityLabel("Tabs")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Capsule().fill(.white.opacity(0.25)).frame(width: 36, height: 4)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.spring(duration: 0.3)) { expanded.toggle() } }
                    .accessibilityLabel(expanded ? "Collapse conversation" : "Expand conversation")
                HStack {
                    Spacer()
                    Button { setLive(!agent.live) } label: {
                        Label(agent.live ? "LIVE" : "Live", systemImage: agent.live ? "eye.fill" : "eye")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(agent.live ? blue.opacity(0.25) : .white.opacity(0.07), in: Capsule())
                            .overlay(Capsule().stroke(agent.live ? blue : .clear, lineWidth: 1))
                            .shadow(color: agent.live ? blue.opacity(0.6) : .clear, radius: 6)
                    }
                    .accessibilityLabel(agent.live ? "Turn off live screen" : "Work together live")
                }
            }
            if expanded {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(lines) { line in
                                let shown = line.id == speakingLine ? revealWords(line.text, fraction: voiceOut.progress) : line.text
                                Text(shown.isEmpty ? " " : shown)
                                    .font(line.fromJarvis ? .callout.weight(.medium) : .callout.weight(.light))
                                    .foregroundStyle(line.fromJarvis ? blue : blue.opacity(0.6))
                                    .frame(maxWidth: .infinity, alignment: line.fromJarvis ? .leading : .trailing)
                                    .multilineTextAlignment(line.fromJarvis ? .leading : .trailing)
                                    .id(line.id)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                    }
                    .frame(maxHeight: 150)
                    .onChange(of: lines) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                    .onChange(of: voiceOut.progress) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
            }
            if !voiceIn.problem.isEmpty {
                Text(voiceIn.problem).font(.caption).foregroundStyle(.orange)
            }
            if !agent.step.isEmpty {
                Label(agent.step, systemImage: "sparkles").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let approval = agent.approval {
                HStack {
                    Text(BrowserAgent.question(approval)).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Spacer()
                    Button("No") { agent.respond(false) }.buttonStyle(.bordered)
                    Button("Yes") { agent.respond(true) }.buttonStyle(.borderedProminent)
                }
            }
            if agent.phase == .paused {
                Text("Your turn: do what you need on the page, then tap Continue or say “continue”.")
                    .font(.caption).foregroundStyle(blue)
            }
            if agent.phase == .idle && !queued.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(queued) { task in
                            Button {
                                queued.removeAll { $0.id == task.id }
                                lines.append(OrbLine(fromJarvis: false, text: task.prompt))
                                agent.hear(task.prompt, conversation: task.conversation ?? launch.conversation)
                            } label: { Label(task.prompt, systemImage: "tray.and.arrow.down").lineLimit(1) }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Tell JARVIS what to do", text: $draft, axis: .vertical)
                    .lineLimit(1...3)
                    .focused($typing)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                    .onSubmit { send() }
                if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)) }
                        .accessibilityLabel("Send")
                }
                switch agent.phase {
                case .working:
                    Button("Take over") { agent.takeOver() }.buttonStyle(.bordered)
                    Button { agent.stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 28)) }
                        .accessibilityLabel("Stop")
                case .paused:
                    Button("Continue") { agent.resume() }.buttonStyle(.borderedProminent)
                case .idle:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: Actions

    private func update(_ id: UUID, _ text: String) {
        if let index = lines.firstIndex(where: { $0.id == id }) { lines[index].text = text }
    }

    private func speak(_ text: String) {
        if voiceIn.listening && voiceIn.transcript.isEmpty { quietStop() }
        let line = OrbLine(fromJarvis: true, text: VoiceOutput.plain(text))
        lines.append(line)
        if lines.count > 60 { lines.removeFirst(lines.count - 60) }
        speakingLine = line.id
        voiceOut.speak(line.text, using: client) {
            if speakingLine == line.id { speakingLine = nil }
            listenIfLive()
        }
    }

    /// Live: hands-free. He sees your screen with every request and listens whenever he isn't talking.
    private func setLive(_ on: Bool) {
        agent.live = on
        if on {
            speak("I'm with you, sir. I can see your screen.")
        } else {
            quietStop()
            speak("Live view off.")
        }
    }

    private func listenIfLive() {
        guard agent.live, !voiceIn.listening, !voiceOut.speaking else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            if agent.live && !voiceIn.listening && !voiceOut.speaking { startListening() }
        }
    }

    /// Stops the mic without treating it as something Noah said.
    private func quietStop() {
        if let id = listeningLine { lines.removeAll { $0.id == id } }
        listeningLine = nil
        silenceWatch?.cancel()
        voiceIn.stop()
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        typing = false
        lines.append(OrbLine(fromJarvis: false, text: text))
        agent.hear(text, conversation: launch.conversation)
    }

    private func tapOrb() {
        if voiceIn.listening { voiceIn.stop(); return }
        voiceOut.stop()
        speakingLine = nil
        startListening()
    }

    private func startListening() {
        let line = OrbLine(fromJarvis: false, text: "")
        lines.append(line)
        listeningLine = line.id
        lastHeard = Date()
        Task { await voiceIn.start() }
        silenceWatch?.cancel()
        silenceWatch = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard voiceIn.listening else { continue }
                let quiet = Date().timeIntervalSince(lastHeard)
                if !voiceIn.transcript.isEmpty && quiet > 1.3 { voiceIn.stop(); break }
                if voiceIn.transcript.isEmpty && quiet > 8 { voiceIn.stop(); break }
            }
        }
    }

    private func finishListening() {
        silenceWatch?.cancel()
        guard let id = listeningLine else { return }
        listeningLine = nil
        let heard = voiceIn.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if heard.isEmpty {
            lines.removeAll { $0.id == id }
            listenIfLive()          // keep the line open in live mode
            return
        }
        update(id, heard)
        agent.hear(heard, conversation: launch.conversation)
        if agent.phase != .idle { listenIfLive() }   // so "hold on" / "stop" work hands-free
    }

    private func close() {
        agent.live = false
        agent.stop()
        voiceIn.stop()
        voiceOut.stop()
        let last = lines.last(where: { $0.fromJarvis })?.text ?? ""
        done(last.isEmpty ? "" : "From my browser: " + last)
        dismiss()
    }
}
