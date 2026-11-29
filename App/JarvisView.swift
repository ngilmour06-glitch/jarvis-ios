import SwiftUI

struct JarvisView: View {
    @AppStorage("jarvis.server") private var server = ""
    @State private var token = JarvisCredentials.read() ?? ""
    @State private var messages: [JarvisMessage] = []
    @State private var prompt = ""
    @State private var busy = false
    @State private var status = ""
    @State private var settings = false
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let ice = Color(red: 0.61, green: 0.87, blue: 1)
    private let ink = Color(red: 0.04, green: 0.07, blue: 0.12)

    private var client: JarvisClient? {
        guard let url = Self.serverURL(server), !token.isEmpty else { return nil }
        return JarvisClient(baseURL: url, token: token)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty { introduction }
                        ForEach(messages) { message in
                            messageCard(message).id(message.id)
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
                status = "Connected."
            }
        }
        .task(id: "\(server)|\(token)|\(scenePhase)") {
            if reduceMotion { revealed = true }
            else { withAnimation(.easeOut(duration: 0.8)) { revealed = true } }
            guard scenePhase == .active, let client else { return }
            while !Task.isCancelled {
                await refresh(client)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var header: some View {
        HStack {
            Text("JARVIS")
                .font(.system(.headline, design: .monospaced))
                .tracking(5)
            Spacer()
            Button { settings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Connection settings")
            .disabled(busy)
        }
        .padding(.horizontal, 20)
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

    private func messageCard(_ message: JarvisMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message.role == "assistant" ? "JARVIS" : "YOU")
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(ice)
            Text(message.text).textSelection(.enabled)
            if let state = message.state {
                Text("Safari · " + state.capitalized).font(.caption).foregroundStyle(.secondary)
            }
            if let result = message.result {
                Text(result).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(ice) }
            TextField("Message JARVIS", text: $prompt, axis: .vertical)
                .lineLimit(1...5)
                .padding(12)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Button("Send") { submit(.chat) }.buttonStyle(.borderedProminent)
                Button("Send to Safari") { submit(.task) }.buttonStyle(.bordered)
                Spacer()
                if busy { ProgressView().accessibilityLabel("Working") }
            }
            .disabled(busy || client == nil || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      || prompt.utf16.count > 4000)
        }
        .padding(16)
        .background(.ultraThinMaterial)
    }

    @MainActor private func submit(_ route: JarvisClient.Route) {
        guard let client, !busy else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 4000 else { return }
        busy = true
        status = ""
        Task {
            defer { busy = false }
            do {
                try await client.submit(text, to: route)
                if prompt.trimmingCharacters(in: .whitespacesAndNewlines) == text { prompt = "" }
                if route == .task { status = "Queued. Open the JARVIS panel in Safari and tap Run here." }
                await refresh(client)
            } catch { status = error.localizedDescription }
        }
    }

    @MainActor private func refresh(_ client: JarvisClient) async {
        do {
            let latest = try await client.conversation()
            if !Task.isCancelled { messages = latest }
        } catch {
            if !Task.isCancelled && status.isEmpty { status = error.localizedDescription }
        }
    }

    static func serverURL(_ value: String) -> URL? {
        guard let parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        return parts.url
    }
}

private struct ConnectionView: View {
    @State var endpoint: String
    @State var token: String
    var save: (URL, String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("HTTPS server URL", text: $endpoint)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("Server access token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !status.isEmpty { Text(status) }
                Button(busy ? "Connecting…" : "Connect") { connect() }.disabled(busy)
            }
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
