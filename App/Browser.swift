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

/// What Noah's words mean while the browser is open.
enum BrowserCommand: Equatable {
    case stop, pause, resume, approve, deny
    case instruct(String)

    static func parse(_ text: String, awaitingApproval: Bool) -> BrowserCommand {
        let clean = text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: "jarvis ", with: "")
        let stop = ["stop", "cancel", "stop stop", "abort", "never mind", "nevermind"]
        let pause = ["hold on", "wait", "pause", "take over", "let me take over", "let me do it", "hang on", "one second"]
        let resume = ["continue", "go ahead", "resume", "keep going", "carry on", "done", "i'm done", "im done", "ok continue", "okay continue", "all done"]
        let yes = ["yes", "yeah", "yep", "do it", "allow", "go for it", "approved", "confirm", "ok", "okay", "sure"]
        let no = ["no", "nope", "don't", "dont", "deny", "skip"]
        if stop.contains(clean) { return .stop }
        if pause.contains(clean) { return .pause }
        if awaitingApproval && yes.contains(clean) { return .approve }
        if awaitingApproval && no.contains(clean) { return .deny }
        if resume.contains(clean) { return awaitingApproval ? .approve : .resume }
        return .instruct(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Clicks that commit something get confirmed even in hands-free mode.
    static func isRisky(_ label: String) -> Bool {
        label.range(of: #"\b(buy|purchase|pay|place order|order now|checkout|check out|confirm|book|reserve|submit|send|post|publish|delete|remove|subscribe|sign up|transfer|donate)\b"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// Drives one or more WKWebView tabs with the same plan → act loop as the Safari extension.
/// Keeps the session's history so Noah can steer, pause, take over and continue.
@MainActor
final class BrowserAgent: NSObject, ObservableObject, WKUIDelegate {
    enum Phase: Equatable { case idle, working, paused }

    static let home = URL(string: "https://www.google.com")!

    @Published private(set) var tabs: [WKWebView] = []
    @Published var current = 0
    @Published private(set) var address = ""
    @Published private(set) var loading = false
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var approval: BrowserApproval?
    @Published private(set) var step = ""          // what he's doing right now
    @Published var askEveryStep = false
    /// Live: he looks at a fresh screenshot of what Noah sees before every step.
    @Published var live = false
    /// JARVIS says something (spoken aloud and added to the transcript).
    var say: ((String) -> Void)?

    private let client: JarvisClient
    private let world = WKContentWorld.world(name: "jarvis")
    private var job: Task<Void, Never>?
    private var decision: CheckedContinuation<Bool, Never>?
    private var resumeSignal: CheckedContinuation<Void, Never>?
    private var stopped = false
    private var redirected = false
    private var goal = ""
    private var latest = ""
    private var conversation = 1
    private var history: [[String: Any]] = []
    private var observed = Set<String>()
    private var watchers: [NSKeyValueObservation] = []

    var webView: WKWebView { tabs.indices.contains(current) ? tabs[current] : tabs[0] }

    init(client: JarvisClient) {
        self.client = client
        super.init()
        _ = newTab(Self.home)
    }

    // MARK: Tabs

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.addUserScript(WKUserScript(source: BrowserAgent.pageScript, injectionTime: .atDocumentEnd,
                                                                forMainFrameOnly: true, in: world))
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.uiDelegate = self
        watchers.append(view.observe(\.url) { [weak self] web, _ in
            Task { @MainActor in self?.refreshBar(web) }
        })
        watchers.append(view.observe(\.isLoading) { [weak self] web, _ in
            Task { @MainActor in self?.refreshBar(web) }
        })
        return view
    }

    private func refreshBar(_ web: WKWebView) {
        guard web === webView else { return }
        address = web.url?.absoluteString ?? ""
        loading = web.isLoading
    }

    @discardableResult
    func newTab(_ url: URL?) -> Int {
        let view = makeWebView()
        if let url { view.load(URLRequest(url: url)) }
        tabs.append(view)
        select(tabs.count - 1)
        return tabs.count - 1
    }

    func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        current = index
        refreshBar(tabs[index])
    }

    func closeTab(_ index: Int) {
        guard tabs.count > 1, tabs.indices.contains(index), phase == .idle else { return }
        tabs.remove(at: index)
        select(min(current, tabs.count - 1))
    }

    func title(_ index: Int) -> String {
        let view = tabs[index]
        return view.title?.isEmpty == false ? view.title! : (view.url?.host ?? "New tab")
    }

    /// Links that open a new window load in the same tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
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

    // MARK: Talking to him

    /// Everything Noah says or types while the browser is open goes through here.
    func hear(_ text: String, conversation: Int) {
        self.conversation = conversation
        switch BrowserCommand.parse(text, awaitingApproval: approval != nil) {
        case .stop: stop(); say?("Stopped, sir.")
        case .pause: takeOver()
        case .resume: resume()
        case .approve: respond(true)
        case .deny: respond(false); say?("Understood. I won't do that.")
        case .instruct(let words):
            guard !words.isEmpty else { return }
            if goal.isEmpty { goal = words }
            latest = words
            if phase == .idle {
                start()
            } else {
                // Change of plan mid-task: finish this step, then follow the new instruction.
                redirected = true
                respond(false)
                if phase == .paused { phaseResume() }
            }
        }
    }

    func takeOver() {
        guard phase == .working else { say?("Go ahead, sir. Tell me when you'd like me to carry on."); return }
        phase = .paused
        say?("All yours, sir. Say continue when you're done.")
    }

    func resume() {
        if phase == .paused {
            history.append(["action": ["type": "note"], "result": ["message": "Noah took over and may have changed the page."]])
            phaseResume()
            say?("Continuing.")
        } else if phase == .idle, !goal.isEmpty {
            latest = "Continue the task from where things are now."
            history.append(["action": ["type": "note"], "result": ["message": "Noah finished his part and asked to continue."]])
            start()
        }
    }

    private func phaseResume() {
        phase = .working
        resumeSignal?.resume()
        resumeSignal = nil
    }

    func stop() {
        stopped = true
        respond(false)
        if phase == .paused { phaseResume() }
        job?.cancel()
        phase = .idle
        step = ""
    }

    func respond(_ allowed: Bool) {
        approval = nil
        decision?.resume(returning: allowed)
        decision = nil
    }

    /// Starts a fresh task, forgetting earlier pages and instructions.
    func reset() {
        stop()
        goal = ""; latest = ""; history = []; observed = []
    }

    // MARK: The loop

    private func start() {
        guard phase == .idle else { return }
        stopped = false
        redirected = false
        phase = .working
        job = Task { await self.loop() }
    }

    private func ask(_ request: BrowserApproval, always: Bool = false) async -> Bool {
        guard askEveryStep || always else { return true }
        approval = request
        say?(Self.question(request))
        return await withCheckedContinuation { decision = $0 }
    }

    nonisolated static func question(_ approval: BrowserApproval) -> String {
        switch approval.kind {
        case "fill": return "Shall I type into \(approval.label), sir?"
        case "open": return "Shall I open \(approval.label)?"
        default: return "Shall I tap \(approval.label)?"
        }
    }

    private func waitIfPaused() async {
        while phase == .paused && !stopped {
            await withCheckedContinuation { resumeSignal = $0 }
        }
    }

    private func waitForPage(_ view: WKWebView) async {
        try? await Task.sleep(for: .milliseconds(300))
        for _ in 0..<40 where view.isLoading { try? await Task.sleep(for: .milliseconds(250)) }
        try? await Task.sleep(for: .milliseconds(450))
    }

    private func call(_ view: WKWebView, _ source: String, _ arguments: [String: Any] = [:]) async throws -> [String: Any] {
        let value = try await view.callAsyncJavaScript(source, arguments: arguments, in: nil, contentWorld: world)
        guard let json = value as? String, let data = json.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw JarvisError.server("The page could not be read.")
        }
        return object
    }

    private func inspect(_ view: WKWebView) async throws -> [String: Any] {
        try await call(view, "return JSON.stringify(globalThis.__jarvis ? __jarvis.inspect() : {url: location.href, title: document.title, text: '', controls: [], revision: ''})")
    }

    /// What Noah sees right now, as a small JPEG data URL.
    private func screenshot(_ view: WKWebView) async -> String? {
        guard let image = try? await view.takeSnapshot(configuration: nil), image.size.width > 0 else { return nil }
        let width: CGFloat = 720
        let size = CGSize(width: width, height: (image.size.height * width / image.size.width).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        for quality in [0.6, 0.4, 0.25] {
            if let data = small.jpegData(compressionQuality: quality), data.count < 300_000 {
                return "data:image/jpeg;base64," + data.base64EncodedString()
            }
        }
        return nil
    }

    private var prompt: String {
        let text = latest == goal || latest.isEmpty ? goal : "Task: \(goal)\nLatest instruction from Noah: \(latest)"
        return String(text.prefix(4000))
    }

    private func loop() async {
        var claim: JarvisClaim?
        if let id = try? await client.queue(String(prompt.prefix(4000)), conversation: conversation) {
            claim = try? await client.claim(id)
        }
        var final: String?
        do {
            for _ in 0..<24 {
                await waitIfPaused()
                if stopped || Task.isCancelled { break }
                if redirected {
                    redirected = false
                    history.append(["action": ["type": "note"], "result": ["message": "Noah changed the instruction: \(latest)"]])
                }
                step = live ? "Looking…" : "Thinking…"
                var body: [String: Any] = ["prompt": prompt, "history": Array(history.suffix(14)), "tabCount": tabs.count]
                if live, let shot = await screenshot(webView) { body["screenshot"] = shot }
                let action = try await client.plan(body)
                await waitIfPaused()
                if stopped { break }
                if redirected { continue }
                var result: [String: Any] = [:]
                let index = action.tab ?? current
                guard action.type == "answer" || tabs.indices.contains(index) else {
                    history.append(["action": action.dictionary, "result": ["message": "There is no such tab."]])
                    continue
                }
                switch action.type {
                case "answer":
                    final = action.text?.isEmpty == false ? action.text! : "Done, sir."
                case "read":
                    select(index)
                    step = "Reading \(title(index))"
                    result = try await inspect(tabs[index])
                    for control in (result["controls"] as? [[String: Any]]) ?? [] {
                        if let url = control["url"] as? String { observed.insert(url) }
                    }
                    history = history.map { entry in
                        guard var old = entry["result"] as? [String: Any], let text = old["text"] as? String else { return entry }
                        old["text"] = String(text.prefix(1500))
                        var copy = entry; copy["result"] = old; return copy
                    }
                case "open":
                    guard let raw = action.url, let url = URL(string: raw, relativeTo: tabs[index].url)?.absoluteURL,
                          let target = Self.webURL(url.absoluteString) else {
                        result = ["message": "That address isn't a web page. Skipped."]
                        break
                    }
                    let known = observed.contains(target.absoluteString) || goal.contains(target.absoluteString)
                    if !known {
                        let allowed = await ask(BrowserApproval(kind: "open", label: target.host ?? target.absoluteString,
                                                                detail: target.absoluteString))
                        guard allowed else { result = ["message": "Noah declined opening that page."]; break }
                    }
                    if stopped || redirected { break }
                    step = "Opening \(target.host ?? target.absoluteString)"
                    let tab: Int
                    if tabs.count < 8 {
                        tab = newTab(target)
                    } else {
                        tabs[index].load(URLRequest(url: target))
                        select(index)
                        tab = index
                    }
                    await waitForPage(tabs[tab])
                    result = ["tab": tab, "url": tabs[tab].url?.absoluteString ?? target.absoluteString]
                case "click", "fill":
                    select(index)
                    let view = tabs[index]
                    let page = try await inspect(view)
                    let controls = (page["controls"] as? [[String: Any]]) ?? []
                    guard let wanted = action.control,
                          let control = controls.first(where: { ($0["id"] as? Int) == wanted }) else {
                        result = ["message": "That control isn't on the page any more."]
                        break
                    }
                    let label = (control["label"] as? String) ?? "control"
                    _ = try? await call(view, "__jarvis.highlight(id); return '{}'", ["id": wanted])
                    let risky = action.type == "click" && BrowserCommand.isRisky(label)
                    let approved = await ask(BrowserApproval(kind: action.type, label: label,
                                                             detail: action.type == "fill" ? action.value : nil), always: risky)
                    if stopped || redirected { break }
                    guard approved else { result = ["message": "Noah declined that step."]; break }
                    await waitIfPaused()
                    step = action.type == "fill" ? "Typing into \(label)" : "Tapping \(label)"
                    let payload: [String: Any] = ["action": action.dictionary, "control": control,
                                                  "revision": page["revision"] ?? "", "url": page["url"] ?? ""]
                    let data = try JSONSerialization.data(withJSONObject: payload)
                    result = try await call(view, "return JSON.stringify(__jarvis.perform(JSON.parse(payload)))",
                                            ["payload": String(decoding: data, as: UTF8.self)])
                    await waitForPage(view)
                case "tap":
                    guard let x = action.x, let y = action.y, (0...1).contains(x), (0...1).contains(y) else {
                        result = ["message": "Give x and y between 0 and 1."]
                        break
                    }
                    select(index)
                    let view = tabs[index]
                    let peek = try await call(view, "return JSON.stringify(__jarvis.peekAt(x, y))", ["x": x, "y": y])
                    let label = (peek["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "that spot"
                    if peek["secret"] as? Bool == true {
                        result = ["message": "That is a password or payment field. Noah needs to fill it himself."]
                        break
                    }
                    let typing = action.value?.isEmpty == false
                    let risky = !typing && BrowserCommand.isRisky(label)
                    let approved = await ask(BrowserApproval(kind: typing ? "fill" : "click", label: label,
                                                             detail: typing ? action.value : nil), always: risky)
                    if stopped || redirected { break }
                    guard approved else { result = ["message": "Noah declined that step."]; break }
                    await waitIfPaused()
                    step = typing ? "Typing into \(label)" : "Tapping \(label)"
                    result = try await call(view, "return JSON.stringify(__jarvis.tapAt(x, y, value))",
                                            ["x": x, "y": y, "value": action.value ?? ""])
                    await waitForPage(view)
                case "scroll":
                    select(index)
                    step = "Scrolling"
                    result = try await call(tabs[index], "return JSON.stringify(__jarvis.scrollPage(direction))",
                                            ["direction": action.value == "up" ? "up" : "down"])
                    try? await Task.sleep(for: .milliseconds(700))
                default:
                    throw JarvisError.server("JARVIS asked for an unknown step.")
                }
                if final != nil || stopped { break }
                if redirected { continue }
                history.append(["action": action.dictionary, "result": result])
            }
        } catch {
            if !stopped { final = error.localizedDescription }
        }
        let summary = stopped ? "Stopped." : (final ?? "I've gone as far as I can for now, sir. Tell me how to continue.")
        if let claim { try? await client.finish(claim.id, lease: claim.lease, result: summary) }
        approval = nil
        step = ""
        phase = .idle
        if !stopped { say?(summary) }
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
      function ring(el, scroll = true) {
        if (scroll) el.scrollIntoView({block: 'center', inline: 'nearest'});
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
      const pressable = 'a,button,[role=button],[role=link],[role=tab],[role=menuitem],input,textarea,select,label,[contenteditable=""],[contenteditable=true]';
      function at(fx, fy) {
        const x = Math.max(0, Math.min(1, fx)) * innerWidth;
        const y = Math.max(0, Math.min(1, fy)) * innerHeight;
        const hit = document.elementFromPoint(x, y);
        return {x, y, el: hit ? (hit.closest(pressable) || hit) : null};
      }
      function guarded(el) {
        if (!el) return false;
        if (el.matches?.('input[type=password]') || /^cc-/.test(el.autocomplete || '')) return true;
        return secret.test([el.name, el.id, el.autocomplete, el.getAttribute?.('aria-label'), el.getAttribute?.('placeholder')].join(' '));
      }
      function peekAt(fx, fy) {
        const {el} = at(fx, fy);
        if (!el) return {label: '', secret: false};
        const label = summary(el.getAttribute?.('aria-label') || el.innerText || el.value || el.getAttribute?.('placeholder') ||
          el.getAttribute?.('title') || el.tagName.toLowerCase());
        return {label, secret: guarded(el)};
      }
      function dot(x, y) {
        const d = document.createElement('div');
        d.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;width:26px;height:26px;border-radius:50%;' +
          `left:${x - 13}px;top:${y - 13}px;background:#9bdeff55;border:2px solid #9bdeff;box-shadow:0 0 18px #9bdeff;transition:all .5s`;
        document.documentElement.appendChild(d);
        setTimeout(() => { d.style.opacity = '0'; d.style.transform = 'scale(1.8)'; setTimeout(() => d.remove(), 550); }, 700);
      }
      function tapAt(fx, fy, value) {
        const {el, x, y} = at(fx, fy);
        if (!el) return {message: 'There is nothing there to tap.'};
        if (guarded(el)) return {message: 'That is a password or payment field. Noah needs to fill it himself.'};
        const label = peekAt(fx, fy).label;
        dot(x, y);
        ring(el, false);
        if (typeof value === 'string' && value.length) {
          if (value.length > 4000) return {message: 'Text too long. Skipped.'};
          el.focus?.();
          if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement) {
            const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, value);
            el.dispatchEvent(new Event('input', {bubbles: true}));
            el.dispatchEvent(new Event('change', {bubbles: true}));
          } else if (el.isContentEditable) {
            document.execCommand('insertText', false, value);
          } else {
            return {message: 'That spot is not a text field.'};
          }
          return {message: 'Typed into ' + label};
        }
        el.focus?.();
        setTimeout(() => { if (el.isConnected) el.click(); }, 220);
        return {message: 'Tapped ' + label};
      }
      function scrollPage(direction) {
        scrollBy({top: (direction === 'up' ? -1 : 1) * innerHeight * 0.8, behavior: 'smooth'});
        return {message: 'Scrolled ' + (direction === 'up' ? 'up' : 'down')};
      }
      return {inspect, perform, highlight, peekAt, tapAt, scrollPage};
    })();
    """#
}
