const access = document.querySelector('#access');
const chat = document.querySelector('#chat');
const status = document.querySelector('#status');
const messages = document.querySelector('#messages');
let token;
let displayed;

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
