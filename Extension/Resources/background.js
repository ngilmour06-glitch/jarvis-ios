const api = browser;
const jobs = new Map();

api.action.onClicked.addListener(async tab => {
  try {
    await inject(tab.id);
    await api.tabs.sendMessage(tab.id, {type: 'show'});
  } catch {
    await api.runtime.openOptionsPage();
  }
});

function inject(tabId) {
  return api.scripting.executeScript({target: {tabId}, files: ['page.js']});
}

function webURL(value, base) {
  const url = new URL(value, base);
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) {
    throw new Error('Only ordinary web links are supported.');
  }
  return url.href;
}

function pageURL(value) {
  const url = new URL(webURL(value));
  url.search = '';
  url.hash = '';
  return url.href;
}

async function inspect(tabId) {
  for (let attempt = 0; attempt < 20; attempt++) {
    const tab = await api.tabs.get(tabId);
    if (tab.status === 'complete' && /^https?:/.test(tab.url || '')) {
      await inject(tabId);
      return api.tabs.sendMessage(tabId, {type: 'inspect'});
    }
    await new Promise(resolve => setTimeout(resolve, 500));
  }
  throw new Error('Safari did not finish loading the tab.');
}

async function settings() {
  const {endpoint, token} = await api.storage.local.get(['endpoint', 'token']);
  if (!endpoint || !token) throw new Error('Open JARVIS settings and connect your server.');
  const origin = new URL(endpoint);
  if (origin.protocol !== 'https:') throw new Error('Use an HTTPS server address.');
  return {origin: origin.origin, token};
}

async function server(path, body) {
  const {origin, token} = await settings();
  const response = await fetch(origin + path, {
    method: body ? 'POST' : 'GET',
    headers: {'Content-Type': 'application/json', Authorization: 'Bearer ' + token},
    body: body ? JSON.stringify(body) : undefined
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || 'JARVIS server returned HTTP ' + response.status + '.');
  return data;
}

function addEvent(job, message) {
  job.events.push(message);
}

async function requestApproval(job, details) {
  if (job.stopped) return false;
  const approved = await new Promise(resolve => {
    let timeout;
    job.approve = result => {
      clearTimeout(timeout);
      job.pending = null;
      job.approve = null;
      resolve(result);
    };
    job.pending = {...details, id: crypto.randomUUID()};
    timeout = setTimeout(() => job.approve?.(false), 120000);
  });
  return approved;
}

async function run(job, firstTab, prompt) {
  try {
    const {origin, token} = await settings();
    const planURL = origin + '/plan';

    const tabs = [firstTab];
    const history = [];
    const observedLinks = new Set();
    for (let step = 0; step < 14 && !job.stopped; step++) {
      const response = await fetch(planURL, {
        method: 'POST',
        headers: {'Content-Type': 'application/json', Authorization: 'Bearer ' + token},
        body: JSON.stringify({prompt, history, tabCount: tabs.length}),
        signal: job.controller.signal
      });
      if (!response.ok) throw new Error('Assistant server returned HTTP ' + response.status + '.');
      const action = await response.json();
      if (job.stopped) break;
      if (action.type === 'answer') {
        job.answer = String(action.text || '');
        return;
      }
      const tabId = tabs[action.tab];
      if (!Number.isInteger(action.tab) || !Number.isInteger(tabId)) throw new Error('Unknown tab.');
      let result;
      if (action.type === 'read') {
        addEvent(job, 'Reading tab ' + (action.tab + 1));
        result = await inspect(tabId);
        for (const control of result.controls) {
          if (control.url) observedLinks.add(control.url);
        }
      } else if (action.type === 'open') {
        const base = (await api.tabs.get(tabId)).url;
        const url = webURL(action.url, base);
        if (!observedLinks.has(url) && !prompt.includes(url)) {
          if (!await requestApproval(job, {type: 'open', label: 'New destination', url})) break;
        }
        if (job.stopped) break;
        const tab = await api.tabs.create({url, active: false});
        tabs.push(tab.id);
        result = {tab: tabs.length - 1, url: pageURL(url)};
        job.opened.push({id: tab.id, label: new URL(url).hostname});
        addEvent(job, 'Opened tab ' + tabs.length + ' · ' + result.url);
      } else if (action.type === 'click' || action.type === 'fill') {
        const page = await inspect(tabId);
        if (job.stopped) break;
        const control = page.controls.find(entry => entry.id === action.control);
        if (!control) throw new Error('The requested page control is unavailable.');
        const approved = await requestApproval(job, {
          type: action.type, label: control.label, value: action.value, url: page.url
        });
        if (!approved || job.stopped) break;
        result = await api.tabs.sendMessage(tabId, {
          type: 'perform', action, control, url: page.url, revision: page.revision
        });
        addEvent(job, result.message);
      } else {
        throw new Error('The assistant returned an unknown action.');
      }
      history.push({action, result});
    }
    job.answer = job.stopped ? 'Stopped.' : 'Run ended. Ask a follow-up to continue.';
  } catch (error) {
    job.answer = job.stopped ? 'Stopped.' : error.message;
  } finally {
    if (job.task && !job.stopped) {
      try {
        await server('/finish', {id: job.task.id, lease: job.task.lease, result: job.answer || 'No result.'});
        addEvent(job, 'Result saved to JARVIS.');
      } catch {
        addEvent(job, 'Could not save the result to JARVIS.');
      }
    }
    job.done = true;
  }
}

api.runtime.onMessage.addListener((message, sender) => {
  if (!sender.tab || sender.frameId !== 0) return;
  const tabId = sender.tab.id;
  const job = jobs.get(tabId);
  switch (message.type) {
    case 'start': {
      if (job && !job.done) return Promise.resolve(false);
      const next = {controller: new AbortController(), events: [], opened: []};
      jobs.set(tabId, next);
      void run(next, tabId, String(message.prompt).slice(0, 4000));
      return Promise.resolve(true);
    }
    case 'tasks':
      return server('/tasks').then(data => data.tasks, error => ({error: error.message}));
    case 'runTask': {
      if (job && !job.done) return Promise.resolve(false);
      if (!Number.isSafeInteger(message.id)) return Promise.resolve(false);
      return server('/claim', {id: message.id}).then(task => {
        const next = {controller: new AbortController(), events: ['Running JARVIS task: ' + task.prompt], opened: [], task};
        jobs.set(tabId, next);
        void run(next, tabId, String(task.prompt).slice(0, 4000));
        return true;
      }, () => false);
    }
    case 'status':
      return Promise.resolve(job && {
        events: job.events, opened: job.opened, pending: job.pending,
        done: job.done, answer: job.answer
      });
    case 'approve':
      if (job?.approve && job.pending?.id === message.id && !job.stopped) job.approve(true);
      return Promise.resolve(true);
    case 'stop':
      if (job && !job.done) {
        job.stopped = true;
        job.controller.abort();
        job.approve?.(false);
      }
      return Promise.resolve(true);
    case 'switch':
      if (job?.opened.some(tab => tab.id === message.id)) {
        return api.tabs.update(message.id, {active: true}).then(() => true);
      }
      break;
    case 'pair': {
      // From pair.js on the server's own page. Held briefly until confirmed in settings.
      if (!sender.tab || typeof message.server !== 'string' || typeof message.token !== 'string') return false;
      let origin;
      try { origin = new URL(message.server); } catch { return false; }
      if (origin.protocol !== 'https:' || message.token.length < 32 || message.token.length > 512) return false;
      return api.storage.local.set({pairing: {server: origin.origin, token: message.token, at: Date.now()}})
        .then(() => api.runtime.openOptionsPage()).then(() => true);
    }
    case 'settings':
      return api.runtime.openOptionsPage().then(() => true);
  }
});

api.tabs.onRemoved.addListener(tabId => {
  const job = jobs.get(tabId);
  if (job) {
    job.stopped = true;
    job.controller.abort();
    job.approve?.(false);
    jobs.delete(tabId);
  }
});

api.tabs.onUpdated.addListener(async (tabId, change, tab) => {
  if (change.status !== 'complete' || !jobs.has(tabId) || !/^https?:/.test(tab.url || '')) return;
  try {
    await inject(tabId);
    await api.tabs.sendMessage(tabId, {type: 'show'});
  } catch {
    // A destination may require additional site permission.
  }
});
