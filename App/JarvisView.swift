import SwiftUI
import UIKit

struct JarvisView: View {
    var onClose: (() -> Void)?
    @AppStorage("jarvis.server") private var server = ""
    @AppStorage("jarvis.conversation") private var conversationID = 1
    @State private var conversations: [JarvisConversation] = []
    @State private var threads = false
    @AppStorage("jarvis.speak") private var speakReplies = false
    @AppStorage("jarvis.naturalVoice") private var naturalVoice = true
    @State private var spokenID: Int?
    @StateObject private var voiceIn = VoiceInput()
    @StateObject private var voiceOut = VoiceOutput()
    @State private var token = JarvisCredentials.read() ?? ""
    @State private var messages: [JarvisMessage] = []
    @State private var prompt = ""
    @State private var busy = false
    @State private var pendingPrompt: String?
    @State private var pendingReply = ""
    @State private var status = ""
    @State private var settings = false
    @State private var revealed = false
    @State private var browser: BrowserLaunch?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let ice = Color(red: 0.61, green: 0.87, blue: 1)
    private let ink = Color(red: 0.04, green: 0.07, blue: 0.12)

    private var client: JarvisClient? {
        guard let url = Self.serverURL(server), !token.isEmpty else { return nil }
        return JarvisClient(baseURL: url, token: token)
    }

    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if messages.isEmpty { introduction }
                        ForEach(messages) { message in
                            messageCard(message).id(message.id)
                        }
                        if let pendingPrompt {
                            messageCard(JarvisMessage(id: -1, role: "user", text: pendingPrompt, state: nil, result: nil))
                            messageCard(JarvisMessage(id: -2, role: "assistant",
                                                      text: pendingReply.isEmpty ? "…" : pendingReply + " ▍",
                                                      state: nil, result: nil))
                                .id(-2)
                        }
                    }
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: messages.last?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
                .onChange(of: pendingReply) { _, _ in
                    if pendingPrompt != nil { proxy.scrollTo(-2, anchor: .bottom) }
                }
            }
            composer
        }
        .background {
            RadialGradient(colors: [Color(red: 0.08, green: 0.19, blue: 0.30), ink],
                           center: .top, startRadius: 10, endRadius: 540)
                .ignoresSafeArea()
        }
        .tint(ice)
        .sheet(isPresented: $settings) {
            ConnectionView(endpoint: server, token: token) { endpoint, value in
                try JarvisCredentials.save(value)
                token = value
                server = endpoint.absoluteString
                messages = []
                conversationID = 1
                spokenID = nil
                status = "Connected."
            }
        }
        .fullScreenCover(item: $browser) { launch in
            if let client {
                BrowserAgentView(client: client, launch: launch) { summary in
                    status = summary
                    Task { await refresh(client) }
                }
            }
        }
        .sheet(isPresented: $threads) {
            if let client {
                ConversationsView(client: client, selected: conversationID) { id in
                    if id != conversationID { messages = []; status = ""; spokenID = nil }
                    conversationID = id
                }
            }
        }
        .task(id: "\(server)|\(token)|\(scenePhase)|\(conversationID)") {
            if reduceMotion { revealed = true }
            else { withAnimation(.easeOut(duration: 0.8)) { revealed = true } }
            guard scenePhase == .active, let client else { return }
            // Poll quickly while things change, back off to 30 s when idle.
            var delay = 5.0
            while !Task.isCancelled {
                let changed = await refresh(client)
                await loadTitles(client)
                delay = changed ? 5 : min(delay * 1.5, 30)
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            if let onClose {
                Button { voiceOut.stop(); onClose() } label: {
                    Image(systemName: "circle.circle.fill").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back to JARVIS orb")
            }
            Button { threads = true } label: {
                Image(systemName: "line.3.horizontal").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Chats")
            .disabled(client == nil)
            Spacer()
            VStack(spacing: 1) {
                Text("JARVIS").font(.system(.headline, design: .monospaced)).tracking(5)
                Text(currentTitle ?? "Main").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { newChat() } label: {
                Image(systemName: "square.and.pencil").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("New chat")
            .disabled(busy || client == nil)
            Menu {
                Button { browser = BrowserLaunch(goal: nil) } label: { Label("JARVIS Browser", systemImage: "globe") }
                    .disabled(client == nil)
                Toggle(isOn: $speakReplies) { Label("Read replies aloud", systemImage: "speaker.wave.2") }
                Toggle(isOn: $naturalVoice) { Label("Natural voice", systemImage: "waveform.badge.mic") }
                Button { settings = true } label: { Label("Connection & help", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("More")
            .onChange(of: speakReplies) { _, on in if !on { voiceOut.stop() } }
        }
        .padding(.horizontal, 12)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var introduction: some View {
        VStack(spacing: 17) {
            ZStack {
                Circle().strokeBorder(ice.opacity(0.22), lineWidth: 1).frame(width: 122, height: 122)
                Circle().strokeBorder(ice.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 7]))
                    .frame(width: 104, height: 104)
                Circle().fill(ice.opacity(0.14)).frame(width: 76, height: 76)
                Image(systemName: "waveform").font(.system(size: 33, weight: .light)).foregroundStyle(ice)
            }
            .accessibilityHidden(true)
            Text("Hello, sir.").font(.largeTitle.weight(.light))
            if client == nil {
                Button("Connect JARVIS") { settings = true }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
        .opacity(revealed ? 1 : 0)
    }

    @ViewBuilder
    private func messageCard(_ message: JarvisMessage) -> some View {
        if message.role == "assistant" {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "waveform.circle.fill").font(.title3).foregroundStyle(ice)
                    .accessibilityHidden(true)
                Text(Self.rich(message.text)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("JARVIS: " + message.text)
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                Text(Self.rich(message.text)).textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(ice.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
                if let state = message.state {
                    Label(taskLabel(state), systemImage: state == "done" ? "checkmark.circle" : "clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let result = message.result {
                    Text(Self.rich(result)).textSelection(.enabled)
                        .font(.callout)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)
        }
    }

    private func taskLabel(_ state: String) -> String {
        switch state {
        case "queued": return "Browser task queued"
        case "running": return "Browser task running"
        case "done": return "Browser task done"
        default: return "Browser task · " + state
        }
    }

    private var canSend: Bool {
        !busy && client != nil && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && prompt.utf16.count <= 4000
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(ice) }
            if !voiceIn.problem.isEmpty { Text(voiceIn.problem).font(.footnote).foregroundStyle(.orange) }
            HStack(alignment: .bottom, spacing: 6) {
                Menu {
                    Button { startBrowserTask() } label: { Label("Do it in JARVIS Browser", systemImage: "globe") }
                    Button { submit(.task) } label: { Label("Send to Safari", systemImage: "safari") }
                    Button { browser = BrowserLaunch(goal: nil) } label: { Label("Open JARVIS Browser", systemImage: "rectangle.on.rectangle") }
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.medium)).frame(width: 40, height: 40)
                }
                .accessibilityLabel("Browser actions")
                .disabled(busy || client == nil)
                TextField(voiceIn.listening ? "Listening…" : "Message JARVIS", text: $prompt, axis: .vertical)
                    .lineLimit(1...6)
                    .padding(.vertical, 10)
                if canSend {
                    Button { voiceIn.stop(); submit(.chat) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).foregroundStyle(ice)
                    }
                    .accessibilityLabel("Send")
                } else {
                    Button {
                        voiceOut.stop()
                        Task { await voiceIn.toggle() }
                    } label: {
                        Image(systemName: voiceIn.listening ? "stop.circle.fill" : "mic")
                            .font(.title3).frame(width: 40, height: 40)
                            .symbolEffect(.pulse, isActive: voiceIn.listening && !reduceMotion)
                    }
                    .accessibilityLabel(voiceIn.listening ? "Stop listening" : "Speak to JARVIS")
                    .disabled(busy || client == nil)
                }
            }
            .padding(.horizontal, 8)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(ice.opacity(0.18)))
            .onChange(of: voiceIn.transcript) { _, text in
                if voiceIn.listening || !text.isEmpty { prompt = text }
            }
            if busy { ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Working") }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    @MainActor private func startBrowserTask() {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 4000 else {
            browser = BrowserLaunch(goal: nil)
            return
        }
        prompt = ""
        browser = BrowserLaunch(goal: text, conversation: conversationID)
    }

    @MainActor private func newChat() {
        guard let client, !busy else { return }
        Task {
            do {
                let item = try await client.createConversation()
                messages = []
                spokenID = nil
                status = ""
                conversationID = item.id
                await loadTitles(client)
            } catch { status = error.localizedDescription }
        }
    }

    @MainActor private func submit(_ route: JarvisClient.Route) {
        guard let client, !busy else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 4000 else { return }
        busy = true
        status = ""
        Task {
            defer { busy = false; pendingPrompt = nil; pendingReply = "" }
            do {
                if route == .chat {
                    prompt = ""
                    pendingPrompt = text
                    do {
                        for try await piece in client.stream(text, conversation: conversationID) {
                            pendingReply += piece
                        }
                    } catch JarvisError.notFound {
                        // Older backend without streaming.
                        try await client.submit(text, to: .chat, conversation: conversationID)
                    }
                } else {
                    try await client.submit(text, to: route, conversation: conversationID)
                    if prompt.trimmingCharacters(in: .whitespacesAndNewlines) == text { prompt = "" }
                    status = "Queued. Run it from the JARVIS panel in Safari, or from JARVIS Browser here."
                }
                await refresh(client)
            } catch {
                status = error.localizedDescription
                if prompt.isEmpty { prompt = text }
            }
        }
    }

    @MainActor private func speakNewest(skip: Bool) {
        let newest = messages.last(where: { $0.role == "assistant" })?.id ?? 0
        defer { spokenID = max(spokenID ?? 0, newest) }
        guard !skip, speakReplies, let spokenID, newest > spokenID,
              let reply = messages.last(where: { $0.id == newest }) else { return }
        voiceOut.speak(reply.text, using: client)
    }

    private var currentTitle: String? {
        conversations.first { $0.id == conversationID }?.title
    }

    @MainActor private func loadTitles(_ client: JarvisClient) async {
        if let latest = try? await client.conversations(), !Task.isCancelled { conversations = latest }
    }

    /// Returns true when the conversation changed.
    @discardableResult
    @MainActor private func refresh(_ client: JarvisClient) async -> Bool {
        do {
            let latest = try await client.conversation(conversationID)
            guard !Task.isCancelled, latest != messages else { return false }
            messages = latest
            speakNewest(skip: spokenID == nil)
            return true
        } catch JarvisError.notFound where conversationID != 1 {
            spokenID = nil
            conversationID = 1
            return true
        } catch {
            if !Task.isCancelled && status.isEmpty { status = error.localizedDescription }
            return false
        }
    }

    /// Inline Markdown (bold, italics, code, links); falls back to plain text.
    static func rich(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// Link that lets the Safari extension pick up the server and token (fragment only, never sent to a server).
    static func pairingLink(server: String, token: String) -> URL? {
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = serverURL(server), secret.count >= 32,
              let json = try? JSONSerialization.data(withJSONObject: ["server": base.absoluteString, "token": secret]) else { return nil }
        let code = json.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)
        parts?.path = "/"
        parts?.fragment = "jarvis-pair=" + code
        return parts?.url
    }

    static func serverURL(_ value: String) -> URL? {
        guard let parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        return parts.url
    }
}

struct ConnectionView: View {
    static let defaultServer = "https://jarvis-backend-sage.vercel.app"
    @State var endpoint: String
    @State var token: String
    var save: (URL, String) throws -> Void

    init(endpoint: String, token: String, save: @escaping (URL, String) throws -> Void) {
        _endpoint = State(initialValue: endpoint)
        _token = State(initialValue: token)
        self.save = save
    }
    @Environment(\.dismiss) private var dismiss
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("HTTPS server URL", text: $endpoint)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField("Server access token", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !status.isEmpty { Text(status) }
                    Button(busy ? "Connecting…" : "Connect") { connect() }.disabled(busy)
                } header: {
                    Text("Server")
                } footer: {
                    Text("The token is the COPILOT_TOKEN you set on the server. It's stored only in this iPhone's Keychain.")
                }
                Section("Safari") {
                    Label("Settings → Apps → Safari → Extensions → JARVIS → turn on, and allow All Websites.", systemImage: "safari")
                    if let link = JarvisView.pairingLink(server: endpoint, token: token) {
                        Button {
                            UIApplication.shared.open(link)
                        } label: { Label("Set up Safari panel", systemImage: "link.badge.plus") }
                        Text("Opens Safari; JARVIS's settings appear filled in. Tap Save.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Label("In Safari, tap the page menu (puzzle icon) → JARVIS → Settings, and enter the same server and token.", systemImage: "gearshape")
                    }
                    Label("Queue a task here with Send to Safari, then tap Run from JARVIS in the Safari panel.", systemImage: "play.circle")
                }
                if let url = JarvisView.serverURL(endpoint), token.trimmingCharacters(in: .whitespaces).count >= 32 {
                    Section {
                        let link = JarvisClient(baseURL: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines)).connectorURL.absoluteString
                        Text(link).font(.caption.monospaced()).textSelection(.enabled).lineLimit(3)
                        Button {
                            UIPasteboard.general.string = link
                            status = "Connector address copied."
                        } label: { Label("Copy connector address", systemImage: "doc.on.doc") }
                    } header: {
                        Text("Use JARVIS from Claude")
                    } footer: {
                        Text("In Claude: Settings → Connectors → Add custom connector → paste this address. Keep it private; anyone with it can talk to JARVIS.")
                    }
                }
                Section("Siri and Shortcuts") {
                    Label("Say “Ask JARVIS” or add Ask JARVIS to the Action button in Settings.", systemImage: "waveform")
                    Label("Share sheet: in Shortcuts, make a shortcut that receives text or URLs from the share sheet and runs Ask JARVIS with it.", systemImage: "square.and.arrow.up")
                    Label("Say “Remember that …” in any chat to add to JARVIS's memory.", systemImage: "brain")
                }
            }
            .font(.callout)
            .onAppear { if endpoint.isEmpty { endpoint = Self.defaultServer } }
            .navigationTitle("Connection")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .interactiveDismissDisabled(busy)
        }
    }

    @MainActor private func connect() {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = JarvisView.serverURL(endpoint), value.count >= 32 else {
            status = "Enter the HTTPS server address and a token of at least 32 characters."
            return
        }
        busy = true
        status = ""
        Task {
            defer { busy = false }
            do {
                _ = try await JarvisClient(baseURL: url, token: value).conversation()
                try save(url, value)
                dismiss()
            } catch { status = error.localizedDescription }
        }
    }
}

private struct ConversationsView: View {
    let client: JarvisClient
    let selected: Int
    var choose: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [JarvisConversation] = []
    @State private var status = ""
    @State private var renaming: JarvisConversation?
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            List {
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
                Section {
                    NavigationLink {
                        MemoryView(client: client)
                    } label: {
                        Label("What JARVIS remembers", systemImage: "brain")
                    }
                }
                ForEach(items) { item in
                    Button {
                        choose(item.id)
                        dismiss()
                    } label: {
                        HStack {
                            Text(item.title).lineLimit(1)
                            Spacer()
                            if item.id == selected { Image(systemName: "checkmark") }
                        }
                    }
                    .swipeActions {
                        if item.id != 1 {
                            Button("Remove", role: .destructive) { remove(item) }
                        }
                        Button("Rename") { newTitle = item.title; renaming = item }
                    }
                }
            }
            .navigationTitle("Conversations")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { create() } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New conversation")
                }
            }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $newTitle)
                Button("Save") { if let item = renaming { rename(item) } }
                Button("Cancel", role: .cancel) {}
            }
            .task { await load() }
        }
    }

    @MainActor private func load() async {
        do { items = try await client.conversations() }
        catch { status = "This server has one conversation. Update the backend for more." }
    }

    @MainActor private func create() {
        Task {
            do {
                let item = try await client.createConversation()
                choose(item.id)
                dismiss()
            } catch { status = error.localizedDescription }
        }
    }

    @MainActor private func rename(_ item: JarvisConversation) {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        Task {
            do { try await client.rename(item.id, to: title); await load() }
            catch { status = error.localizedDescription }
        }
    }

    @MainActor private func remove(_ item: JarvisConversation) {
        Task {
            do {
                try await client.archive(item.id)
                if item.id == selected { choose(1) }
                await load()
            } catch { status = error.localizedDescription }
        }
    }
}

private struct MemoryView: View {
    let client: JarvisClient
    @State private var items: [JarvisMemory] = []
    @State private var draft = ""
    @State private var status = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add something to remember", text: $draft)
                    Button("Add") { add() }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } footer: {
                Text("You can also say “Remember that …” in any chat. JARVIS uses these in every conversation.")
            }
            if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            Section {
                ForEach(items) { item in Text(item.text) }
                    .onDelete { offsets in
                        let doomed = offsets.map { items[$0] }
                        Task {
                            for item in doomed { try? await client.deleteMemory(item.id) }
                            await load()
                        }
                    }
            }
        }
        .navigationTitle("Memory")
        .task { await load() }
    }

    @MainActor private func load() async {
        do { items = try await client.memories(); status = items.isEmpty ? "Nothing saved yet." : "" }
        catch { status = "This server doesn't support memory yet. Update the backend." }
    }

    @MainActor private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            do { try await client.addMemory(text); draft = ""; await load() }
            catch { status = error.localizedDescription }
        }
    }
}
