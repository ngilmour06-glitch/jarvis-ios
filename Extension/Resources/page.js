(() => {
  if (globalThis.jarvisInstalled) return;
  globalThis.jarvisInstalled = true;
  let panel, timer, snapshot;
  const send = message => browser.runtime.sendMessage(message);
  const visible = element => element.getClientRects().length > 0 &&
    getComputedStyle(element).visibility === 'visible' &&
    !element.closest('[hidden], [inert], [aria-hidden="true"]');
  const cleanURL = () => location.origin + location.pathname;
  const inputs = 'input:not([type]), input[type=text], input[type=search], textarea';
  const summary = value => value.replace(/\s+/g, ' ').trim().slice(0, 160);
  const secretField = /password|passwd|secret|credit.card|card.number|security.code|one.time|otp|ssn|payment|verification.code/i;

  function describe(element, index) {
    const label = summary(element.getAttribute('aria-label') ||
      Array.from(element.labels || []).map(item => item.innerText).join(' ') ||
      element.innerText || element.getAttribute('placeholder') ||
      element.getAttribute('title') || element.name || '');
    const fill = element.matches(inputs);
    if (!label || element.disabled || (fill && (element.readOnly ||
      secretField.test([label, element.name, element.id, element.autocomplete].join(' ')) ||
      /^cc-/.test(element.autocomplete)))) return null;
    const item = {id: index, label, kind: fill ? 'fill' : 'click'};
    if (element instanceof HTMLAnchorElement && /^https?:/.test(element.href)) {
      item.url = element.href;
    }
    return item;
  }

  function inspect() {
    const nodes = [...document.querySelectorAll('a[href], button, [role=button], input[type=submit], ' + inputs)]
      .filter(visible).slice(0, 120);
    const controls = nodes.map(describe).filter(Boolean);
    const text = (document.querySelector('main') || document.body)?.innerText || '';
    snapshot = {nodes, revision: Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-')};
    return {
      title: document.title, url: cleanURL(), revision: snapshot.revision,
      text: text.trim().slice(0, 10000), controls
    };
  }

  function perform(message) {
    const {action, revision, control, url} = message;
    const element = snapshot?.nodes[control.id];
    const current = element && describe(element, control.id);
    if (url !== cleanURL() || snapshot?.revision !== revision ||
        !element?.isConnected || !visible(element) ||
        JSON.stringify(current) !== JSON.stringify(control) ||
        current.kind !== action.type) {
      return {message: 'Page changed. The action was skipped.'};
    }
    if (action.type === 'fill') {
      if (typeof action.value !== 'string' || action.value.length > 4000) {
        return {message: 'Invalid text. The action was skipped.'};
      }
      const prototype = element instanceof HTMLTextAreaElement ?
        HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(prototype, 'value').set.call(element, action.value);
      element.dispatchEvent(new Event('input', {bubbles: true}));
      element.dispatchEvent(new Event('change', {bubbles: true}));
    } else {
      setTimeout(() => { if (element.isConnected) element.click(); }, 0);
    }
    return {message: (action.type === 'fill' ? 'Filled ' : 'Clicked ') + control.label};
  }

  function show() {
    if (panel?.isConnected) return;
    panel = document.createElement('aside');
    panel.style.cssText = 'all:initial;position:fixed;right:12px;bottom:12px;width:min(390px,calc(100vw - 24px));z-index:2147483647';
    const root = panel.attachShadow({mode: 'closed'});
    root.innerHTML = `<style>
      section{background:#0a1220;color:#eef3ff;border:1px solid #43526a;border-radius:20px;padding:16px;
      font:15px system-ui;box-shadow:0 10px 40px #0008}
      header,footer{display:flex;gap:8px;align-items:center} header strong{margin-right:auto}
      button{font:inherit;background:#1d3550;color:white;border:0;padding:8px 12px;border-radius:9px;cursor:pointer}
      button.primary{background:#9bdeff;color:#14223a;font-weight:700}
      textarea{box-sizing:border-box;width:100%;background:#1c2636;color:white;border:1px solid #52607a;
      border-radius:10px;padding:10px;margin:12px 0;font:16px system-ui;resize:vertical}
      #output{white-space:pre-wrap;overflow:auto;max-height:35vh;overflow-wrap:anywhere}
      #tabs{display:flex;gap:6px;overflow:auto;margin:8px 0}
      p{color:#c6d3e9;margin:8px 0}
      #queue{display:flex;flex-direction:column;gap:6px;margin:6px 0}
      #queue button{text-align:left;background:#12314a}
    </style><section aria-label="JARVIS"><header><strong style="letter-spacing:4px;font-family:ui-monospace,monospace">JARVIS</strong>
    <button id="settings">Settings</button><button id="close" aria-label="Close">×</button></header>
    <p id="output" role="status">How can I help on this page, sir?</p><div id="tabs"></div><div id="queue"></div>
    <textarea id="prompt" rows="2" aria-label="Task" placeholder="Open and compare three listings…"></textarea>
    <footer><button class="primary" id="start">Take Over</button>
    <button id="stop" hidden>Stop</button><button id="approve" hidden>Approve action</button></footer></section>`;
    const get = id => root.getElementById(id);
    function bind(id, callback) {
      get(id).addEventListener('click', event => { if (event.isTrusted) void callback(); });
    }
    let approvalId;
    async function refresh() {
      const status = await send({type: 'status'});
      if (!status) {
        if (get('start').disabled) get('output').textContent = 'Safari ended the run. You can start again.';
        get('start').disabled = false;
        get('stop').hidden = true;
        get('approve').hidden = true;
        return;
      }
      get('output').textContent = [
        ...status.events,
        status.pending && ('Review ' + status.pending.type + ' · ' + status.pending.label +
          '\n' + status.pending.url + (status.pending.value ? '\n' + status.pending.value : '')),
        status.answer
      ].filter(Boolean).join('\n');
      approvalId = status.pending?.id;
      get('approve').hidden = !status.pending;
      get('stop').hidden = !!status.done;
      get('start').disabled = !status.done;
      const tabs = get('tabs');
      if (tabs.childElementCount !== status.opened.length ||
          tabs.firstElementChild?.dataset.id !== String(status.opened[0]?.id)) {
        tabs.replaceChildren(...status.opened.map(tab => {
          const button = document.createElement('button');
          button.textContent = tab.label;
          button.dataset.id = tab.id;
          button.onclick = event => { if (event.isTrusted) void send({type: 'switch', id: tab.id}); };
          return button;
        }));
      }
    }
    async function loadQueue() {
      const queue = get('queue');
      const tasks = await send({type: 'tasks'}).catch(() => null);
      if (!Array.isArray(tasks) || !tasks.length) { queue.replaceChildren(); return; }
      queue.replaceChildren(...tasks.map(task => {
        const button = document.createElement('button');
        button.textContent = 'Run from JARVIS: ' + task.prompt.slice(0, 120);
        button.onclick = async event => {
          if (!event.isTrusted) return;
          if (await send({type: 'runTask', id: task.id})) { queue.replaceChildren(); await refresh(); }
          else { get('output').textContent = 'That task is no longer available.'; await loadQueue(); }
        };
        return button;
      }));
    }
    bind('settings', () => send({type: 'settings'}));
    bind('close', () => { clearInterval(timer); panel.remove(); });
    bind('stop', async () => { await send({type: 'stop'}); await refresh(); });
    bind('approve', async () => { await send({type: 'approve', id: approvalId}); await refresh(); });
    bind('start', async () => {
      const prompt = get('prompt').value.trim();
      if (prompt && await send({type: 'start', prompt})) await refresh();
    });
    document.documentElement.append(panel);
    void refresh().catch(() => {});
    void loadQueue();
    timer = setInterval(() => void refresh().catch(() => {}), 750);
  }

  browser.runtime.onMessage.addListener(message => {
    if (message.type === 'show') { show(); return Promise.resolve(true); }
    if (message.type === 'inspect') return Promise.resolve(inspect());
    if (message.type === 'perform') return Promise.resolve(perform(message));
  });
})();
