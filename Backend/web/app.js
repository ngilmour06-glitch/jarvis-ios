const access = document.querySelector('#access');
const chat = document.querySelector('#chat');
const status = document.querySelector('#status');
const messages = document.querySelector('#messages');
let token;
let displayed;

// Opened by "Set up Safari panel" in the app. If the JARVIS extension had been on,
// it would already have taken and removed this link fragment.
if (location.hash.startsWith('#jarvis-pair=')) {
  history.replaceState(null, '', location.pathname);
  const hint = document.createElement('p');
  hint.setAttribute('role', 'status');
  hint.style.cssText = 'color:#ffcf8a;line-height:1.45';
  hint.textContent = 'The JARVIS Safari extension is not on yet. Go to Settings → Apps → Safari → Extensions → JARVIS, ' +
    'turn it on and allow All Websites. Then tap Set up Safari panel in the JARVIS app again.';
  access.before(hint);
}

async function call(path, body) {
  const response = await fetch(path, {
    method: body ? 'POST' : 'GET',
    headers: {Authorization:'Bearer ' + token, 'Content-Type':'application/json'},
    body: body && JSON.stringify(body)
  });
  const data = await response.json();
  if (!response.ok) throw new Error(data.error);
  return data;
}

async function refresh() {
  const {messages: rows} = await call('/conversation');
  const next = JSON.stringify(rows);
  if (displayed === next) return;
  displayed = next;
  messages.replaceChildren(...rows.map(row => {
    const card = document.createElement('article');
    const heading = row.role === 'assistant' ? 'JARVIS' : 'You';
    const task = row.state ? ' · Safari task #' + row.id + ' · ' + row.state : '';
    card.textContent = heading + task + '\n' + row.text + (row.result ? '\n\n' + row.result : '');
    return card;
  }));
}

access.addEventListener('submit', async event => {
  event.preventDefault();
  token = document.querySelector('#token').value.trim();
  try {
    await refresh();
    document.querySelector('#token').value = '';
    access.hidden = true;
    document.querySelector('main').hidden = false;
    status.textContent = 'Connected';
    setInterval(() => refresh().catch(error => { status.textContent = error.message; }), 4000);
  } catch (error) { status.textContent = error.message; }
});

chat.addEventListener('submit', async event => {
  event.preventDefault();
  const prompt = document.querySelector('#prompt');
  const route = event.submitter.value;
  Array.from(chat.elements).forEach(element => { element.disabled = true; });
  status.textContent = route === '/task' ? 'Queuing Safari task…' : 'JARVIS is thinking…';
  try {
    await call(route,{prompt:prompt.value});
    prompt.value = '';
    status.textContent = route === '/task' ? 'Open the JARVIS panel in Safari to run the queued task.' : '';
    await refresh();
  } catch (error) { status.textContent = error.message; }
  finally { Array.from(chat.elements).forEach(element => { element.disabled = false; }); }
});
