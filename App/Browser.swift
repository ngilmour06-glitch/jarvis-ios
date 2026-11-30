import SwiftUI
import WebKit

/// What to do when the JARVIS Browser opens.
struct BrowserLaunch: Identifiable {
    let id = UUID()
    var goal: String?
    var conversation: Int = 1
}

/// A step waiting for Noah's go-ahead.
struct BrowserApproval: Equatable {
    let kind: String   // click, fill, open
    let label: String
    let detail: String?
}

/// Drives a WKWebView with the same plan → act loop as the Safari extension.
@MainActor
final class BrowserAgent: NSObject, ObservableObject {
    static let home = URL(string: "https://www.google.com")!

    let webView: WKWebView
    @Published var address = ""
    @Published var loading = false
    @Published var running = false
    @Published var events: [String] = []
    @Published var answer: String?
    @Published var approval: BrowserApproval?
    @Published var askFirst = true

    private let client: JarvisClient
    private let world = WKContentWorld.world(name: "jarvis")
    private var job: Task<Void, Never>?
    private var decision: CheckedContinuation<Bool, Never>?
    private var stopped = false
    private var watchers: [NSKeyValueObservation] = []

    init(client: JarvisClient) {
        self.client = client
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let script = WKUserScript(source: BrowserAgent.pageScript, injectionTime: .atDocumentEnd,
                                  forMainFrameOnly: true, in: WKContentWorld.world(name: "jarvis"))
        config.userContentController.addUserScript(script)
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        super.init()
        watchers.append(webView.observe(\.url) { [weak self] view, _ in
            let text = view.url?.absoluteString ?? ""
            Task { @MainActor in self?.address = text }
        })
        watchers.append(webView.observe(\.isLoading) { [weak self] view, _ in
            let value = view.isLoading
            Task { @MainActor in self?.loading = value }
        })
    }

    func go(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if let url = Self.webURL(value) {
            webView.load(URLRequest(url: url))
        } else {
            var search = URLComponents(string: "https://www.google.com/search")!
            search.queryItems = [URLQueryItem(name: "q", value: value)]
            if let url = search.url { webView.load(URLRequest(url: url)) }
        }
    }

    /// Accepts http(s) URLs and bare domains like "apple.com".
    nonisolated static func webURL(_ value: String) -> URL? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(" ") else { return nil }
        let candidate = text.contains("://") ? text : (text.contains(".") ? "https://" + text : "")
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else { return nil }
        return url
    }

    func start(goal: String, conversation: Int, task existing: JarvisTaskItem? = nil) {
        guard !running else { return }
        let text = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 4000 else { return }
        running = true
        stopped = false
        events = []
        answer = nil
        job = Task { await self.loop(goal: text, conversation: conversation, existing: existing) }
    }

    func stop() {
        stopped = true
        respond(false)
        job?.cancel()
    }

    func respond(_ allowed: Bool) {
        approval = nil
        decision?.resume(returning: allowed)
        decision = nil
    }

    private func log(_ line: String) {
        events.append(line)
        if events.count > 40 { events.removeFirst(events.count - 40) }
    }

    private func ask(_ request: BrowserApproval) async -> Bool {
        guard askFirst else { return true }
        approval = request
        return await withCheckedContinuation { decision = $0 }
    }

    private func waitForPage() async {
        try? await Task.sleep(for: .milliseconds(300))
        for _ in 0..<40 where webView.isLoading {
            try? await Task.sleep(for: .milliseconds(250))
        }
        try? await Task.sleep(for: .milliseconds(500))
    }

    private func call(_ source: String, _ arguments: [String: Any] = [:]) async throws -> [String: Any] {
        let value = try await webView.callAsyncJavaScript(source, arguments: arguments, in: nil, contentWorld: world)
        guard let json = value as? String, let data = json.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw JarvisError.server("The page could not be read.")
        }
        return object
    }

    private func inspect() async throws -> [String: Any] {
        try await call("return JSON.stringify(globalThis.__jarvis ? __jarvis.inspect() : {url: location.href, title: document.title, text: '', controls: [], revision: ''})")
    }

    private func loop(goal: String, conversation: Int, existing: JarvisTaskItem?) async {
        var claim: JarvisClaim?
        do {
            let id: Int
            if let existing { id = existing.id } else { id = try await client.queue(goal, conversation: conversation) }
            claim = try await client.claim(id)
            log("Saved to your chat as a browser task.")
        } catch {
            log("Running without saving to chat (\(error.localizedDescription)).")
        }
        if webView.url == nil {
            webView.load(URLRequest(url: Self.home))
            await waitForPage()
        }
        var history: [[String: Any]] = []
        var observed = Set<String>()
        var finalText = "Run ended. Ask a follow-up to continue."
        do {
            for _ in 0..<20 {
                if stopped || Task.isCancelled { break }
                log("Thinking…")
                let action = try await client.plan(["prompt": goal, "history": Array(history.suffix(14)), "tabCount": 1])
                if stopped { break }
                var result: [String: Any] = [:]
                switch action.type {
                case "answer":
                    finalText = action.text?.isEmpty == false ? action.text! : "Done."
                    stopped = true
                case "read":
                    log("Reading \(webView.title?.isEmpty == false ? webView.title! : "the page")")
                    result = try await inspect()
                    for control in (result["controls"] as? [[String: Any]]) ?? [] {
                        if let url = control["url"] as? String { observed.insert(url) }
                    }
                    // Keep older page text short so the request stays small.
                    history = history.map { entry in
                        guard var old = entry["result"] as? [String: Any], let text = old["text"] as? String else { return entry }
                        old["text"] = String(text.prefix(1500))
                        var copy = entry; copy["result"] = old; return copy
                    }
                case "open":
                    guard let raw = action.url, let url = URL(string: raw, relativeTo: webView.url)?.absoluteURL,
                          let target = Self.webURL(url.absoluteString) else {
                        result = ["message": "That address isn't a web page. Skipped."]
                        break
                    }
                    if !observed.contains(target.absoluteString) && !goal.contains(target.absoluteString) {
                        guard await ask(BrowserApproval(kind: "open", label: target.host ?? target.absoluteString,
                                                        detail: target.absoluteString)) else { stopped = true; break }
                    }
                    log("Opening \(target.host ?? target.absoluteString)")
                    webView.load(URLRequest(url: target))
                    await waitForPage()
                    result = ["tab": 0, "url": webView.url?.absoluteString ?? target.absoluteString]
                case "click", "fill":
                    let page = try await inspect()
                    let controls = (page["controls"] as? [[String: Any]]) ?? []
                    guard let wanted = action.control,
                          let control = controls.first(where: { ($0["id"] as? Int) == wanted }) else {
                        result = ["message": "That control isn't on the page any more."]
                        break
                    }
                    let label = (control["label"] as? String) ?? "control"
                    _ = try? await call("__jarvis.highlight(id); return '{}'", ["id": wanted])
                    let approved = await ask(BrowserApproval(kind: action.type, label: label,
                                                             detail: action.type == "fill" ? action.value : nil))
                    guard approved, !stopped else { stopped = true; break }
                    let payload: [String: Any] = ["action": action.dictionary, "control": control,
                                                  "revision": page["revision"] ?? "", "url": page["url"] ?? ""]
                    let data = try JSONSerialization.data(withJSONObject: payload)
                    result = try await call("return JSON.stringify(__jarvis.perform(JSON.parse(payload)))",
                                            ["payload": String(decoding: data, as: UTF8.self)])
                    log((result["message"] as? String) ?? (action.type == "fill" ? "Typed into \(label)" : "Clicked \(label)"))
                    await waitForPage()
                default:
                    throw JarvisError.server("JARVIS asked for an unknown step.")
                }
                if action.type == "answer" { break }
                if stopped { finalText = "Stopped."; break }
                history.append(["action": action.dictionary, "result": result])
            }
        } catch {
            finalText = stopped ? "Stopped." : error.localizedDescription
        }
        if stopped && finalText.hasPrefix("Run ended") { finalText = "Stopped." }
        answer = finalText
        log(finalText)
        if let claim {
            try? await client.finish(claim.id, lease: claim.lease, result: finalText)
        }
        approval = nil
        running = false
    }

    /// Runs in an isolated content world, so pages can't see or change it.
    static let pageScript = #"""
    globalThis.__jarvis = (() => {
      let snapshot;
      const inputs = 'input:not([type]), input[type=text], input[type=search], input[type=email], input[type=tel], input[type=url], input[type=number], textarea';
      const secret = /password|passwd|secret|credit.card|card.number|security.code|one.time|otp|ssn|payment|verification.code/i;
      const visible = el => el.getClientRects().length > 0 && getComputedStyle(el).visibility === 'visible' &&
        !el.closest('[hidden], [inert], [aria-hidden="true"]');
      const clean = () => location.origin + location.pathname;
      const summary = v => v.replace(/\s+/g, ' ').trim().slice(0, 160);
      function describe(el, index) {
        const label = summary(el.getAttribute('aria-label') ||
          Array.from(el.labels || []).map(i => i.innerText).join(' ') || el.innerText ||
          el.getAttribute('placeholder') || el.getAttribute('title') || el.name || el.value || '');
        const fill = el.matches(inputs);
        if (!label || el.disabled || (fill && (el.readOnly ||
          secret.test([label, el.name, el.id, el.autocomplete].join(' ')) || /^cc-/.test(el.autocomplete)))) return null;
        if (el.matches('input[type=password]')) return null;
        const item = {id: index, label, kind: fill ? 'fill' : 'click'};
        if (el instanceof HTMLAnchorElement && /^https?:/.test(el.href)) item.url = el.href;
        return item;
      }
      function inspect() {
        const nodes = [...document.querySelectorAll('a[href], button, [role=button], [role=link], input[type=submit], input[type=button], ' + inputs)]
          .filter(visible).slice(0, 150);
        const controls = nodes.map(describe).filter(Boolean);
        const text = (document.querySelector('main') || document.body)?.innerText || '';
        snapshot = {nodes, revision: Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-')};
        return {title: document.title, url: clean(), revision: snapshot.revision, text: text.trim().slice(0, 10000), controls};
      }
      function ring(el) {
        el.scrollIntoView({block: 'center', inline: 'nearest'});
        const r = el.getBoundingClientRect();
        const box = document.createElement('div');
        box.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;border:3px solid #9bdeff;' +
          'border-radius:10px;box-shadow:0 0 0 4px #9bdeff55,0 0 24px #9bdeff;transition:opacity .4s;' +
          `left:${r.left - 6}px;top:${r.top - 6}px;width:${r.width + 12}px;height:${r.height + 12}px`;
        document.documentElement.appendChild(box);
        setTimeout(() => { box.style.opacity = '0'; setTimeout(() => box.remove(), 450); }, 1600);
      }
      function highlight(id) {
        const el = snapshot?.nodes[id];
        if (el?.isConnected) ring(el);
      }
      function perform({action, revision, control, url}) {
        const el = snapshot?.nodes[control.id];
        const now = el && describe(el, control.id);
        if (url !== clean() || snapshot?.revision !== revision || !el?.isConnected || !visible(el) ||
            JSON.stringify(now) !== JSON.stringify(control) || now.kind !== action.type) {
          return {message: 'Page changed. The step was skipped.'};
        }
        ring(el);
        if (action.type === 'fill') {
          if (typeof action.value !== 'string' || action.value.length > 4000) return {message: 'Invalid text. Skipped.'};
          el.focus();
          const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
          Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, action.value);
          el.dispatchEvent(new Event('input', {bubbles: true}));
          el.dispatchEvent(new Event('change', {bubbles: true}));
          return {message: 'Typed into ' + control.label};
        }
        setTimeout(() => { if (el.isConnected) el.click(); }, 250);
        return {message: 'Clicked ' + control.label};
      }
      return {inspect, perform, highlight};
    })();
    """#
}

private struct WebViewBox: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

struct BrowserAgentView: View {
    let client: JarvisClient
    let launch: BrowserLaunch
    var done: (String) -> Void
    @StateObject private var agent: BrowserAgent
    @Environment(\.dismiss) private var dismiss
    @State private var goal = ""
    @State private var addressField = ""
    @State private var queued: [JarvisTaskItem] = []
    @FocusState private var editingAddress: Bool

    private let ice = Color(red: 0.61, green: 0.87, blue: 1)

    init(client: JarvisClient, launch: BrowserLaunch, done: @escaping (String) -> Void) {
        self.client = client
        self.launch = launch
        self.done = done
        _agent = StateObject(wrappedValue: BrowserAgent(client: client))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack(alignment: .top) {
                WebViewBox(webView: agent.webView)
                if agent.loading { ProgressView().progressViewStyle(.linear).tint(ice) }
                if agent.running {
                    Label("JARVIS is browsing", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 8)
                }
            }
            panel
        }
        .tint(ice)
        .task {
            agent.go(BrowserAgent.home.absoluteString)
            if let first = launch.goal {
                goal = first
                agent.start(goal: first, conversation: launch.conversation)
            } else {
                queued = (try? await client.tasks()) ?? []
            }
        }
        .onChange(of: agent.address) { _, value in if !editingAddress { addressField = value } }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button("Done") {
                agent.stop()
                done(agent.answer.map { "JARVIS Browser: " + $0 } ?? "")
                dismiss()
            }
            Button { agent.webView.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!agent.webView.canGoBack)
                .accessibilityLabel("Back")
            TextField("Search or enter address", text: $addressField)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.webSearch)
                .focused($editingAddress)
                .submitLabel(.go)
                .onSubmit { agent.go(addressField) }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            Button { agent.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                .accessibilityLabel("Reload")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let approval = agent.approval {
                VStack(alignment: .leading, spacing: 6) {
                    Text(approvalTitle(approval)).font(.subheadline.weight(.semibold))
                    if let detail = approval.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    HStack {
                        Button("Allow") { agent.respond(true) }.buttonStyle(.borderedProminent)
                        Button("Stop", role: .destructive) { agent.stop() }.buttonStyle(.bordered)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ice.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
            }
            if let last = agent.events.last {
                ScrollView {
                    Text(agent.answer ?? last).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: agent.answer == nil ? 44 : 140)
            }
            if !agent.running && !queued.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(queued) { task in
                            Button {
                                goal = task.prompt
                                queued.removeAll { $0.id == task.id }
                                agent.start(goal: task.prompt, conversation: task.conversation ?? 1, task: task)
                            } label: {
                                Label(task.prompt, systemImage: "tray.and.arrow.down").lineLimit(1)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Tell JARVIS what to do here", text: $goal, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(10)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .disabled(agent.running)
                if agent.running {
                    Button { agent.stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 30)) }
                        .accessibilityLabel("Stop JARVIS")
                } else {
                    Button { agent.start(goal: goal, conversation: launch.conversation) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                    }
                    .disabled(goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Start")
                }
            }
            Toggle("Ask before clicking or typing", isOn: $agent.askFirst)
                .font(.caption)
                .disabled(agent.running)
        }
        .padding(12)
        .background(.ultraThinMaterial)
    }

    private func approvalTitle(_ approval: BrowserApproval) -> String {
        switch approval.kind {
        case "fill": return "Type into “\(approval.label)”?"
        case "open": return "Open \(approval.label)?"
        default: return "Click “\(approval.label)”?"
        }
    }
}
