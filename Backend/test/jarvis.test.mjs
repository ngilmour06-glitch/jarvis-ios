import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createJarvis} from '../server/jarvis.mjs';
import {postgresStore} from '../server/store-postgres.mjs';

// JARVIS_TEST_STORE=postgres runs every test against Postgres (PGlite in memory).
const usePostgres = process.env.JARVIS_TEST_STORE === 'postgres';
async function testStore() {
  if (!usePostgres) return undefined;
  const {PGlite} = await import('@electric-sql/pglite');
  const pg = new PGlite();
  const adapter = runner => ({query: async (text, params = []) => (await runner.query(text, params)).rows});
  return postgresStore({...adapter(pg), transaction: fn => pg.transaction(tx => fn(adapter(tx)))});
}

const token = 't'.repeat(40);
const auth = {Authorization: 'Bearer ' + token, 'Content-Type': 'application/json'};

function fakeModel(text = 'At your service.') {
  const calls = [];
  const request = async (url, init) => {
    calls.push({url, body: JSON.parse(init.body)});
    return new Response(JSON.stringify({
      status: 'completed',
      output: [{content: [{type: 'output_text', text}]}]
    }), {status: 200});
  };
  return {calls, request};
}

async function start(model = fakeModel()) {
  const server = createJarvis({token, apiKey: 'sk-test', database: ':memory:', store: await testStore(), request: model.request});
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  return {base, model, close: () => new Promise(resolve => server.close(resolve))};
}

test('refuses a short token or missing key', () => {
  assert.throws(() => createJarvis({token: 'short', apiKey: 'k', database: ':memory:'}));
  assert.throws(() => createJarvis({token, apiKey: '', database: ':memory:'}));
});

test('rejects requests without the right token', async () => {
  const app = await start();
  try {
    const none = await fetch(app.base + '/conversation');
    assert.equal(none.status, 401);
    const wrong = await fetch(app.base + '/conversation', {headers: {Authorization: 'Bearer ' + 'x'.repeat(40)}});
    assert.equal(wrong.status, 401);
  } finally { await app.close(); }
});

test('chat stores the prompt and the answer', async () => {
  const app = await start();
  try {
    const res = await fetch(app.base + '/chat', {method: 'POST', headers: auth, body: JSON.stringify({prompt: 'Hello'})});
    assert.equal(res.status, 200);
    assert.equal((await res.json()).answer, 'At your service.');
    const {messages} = await (await fetch(app.base + '/conversation', {headers: auth})).json();
    assert.deepEqual(messages.map(m => [m.role, m.text]), [['user', 'Hello'], ['assistant', 'At your service.']]);
    assert.equal(app.model.calls[0].body.store, false);
  } finally { await app.close(); }
});

test('chat validates prompt length and body size', async () => {
  const app = await start();
  try {
    const empty = await fetch(app.base + '/chat', {method: 'POST', headers: auth, body: JSON.stringify({prompt: '  '})});
    assert.equal(empty.status, 400);
    const long = await fetch(app.base + '/chat', {method: 'POST', headers: auth, body: JSON.stringify({prompt: 'a'.repeat(4001)})});
    assert.equal(long.status, 400);
    const huge = await fetch(app.base + '/chat', {method: 'POST', headers: auth, body: JSON.stringify({prompt: 'a'.repeat(30000)})});
    assert.equal(huge.status, 413);
    const bad = await fetch(app.base + '/chat', {method: 'POST', headers: auth, body: '{nope'});
    assert.equal(bad.status, 400);
  } finally { await app.close(); }
});

test('a model failure is reported and nothing is stored', async () => {
  const app = await start({calls: [], request: async () => new Response('{}', {status: 500})});
  try {
    const res = await fetch(app.base + '/chat', {method: 'POST', headers: auth, body: JSON.stringify({prompt: 'Hi'})});
    assert.equal(res.status, 502);
    const {messages} = await (await fetch(app.base + '/conversation', {headers: auth})).json();
    assert.equal(messages.length, 0);
  } finally { await app.close(); }
});

test('safari task goes queued, running, done with a lease', async () => {
  const app = await start();
  try {
    const post = (path, body) => fetch(app.base + path, {method: 'POST', headers: auth, body: JSON.stringify(body)});
    const created = await (await post('/task', {prompt: 'Find the weather'})).json();
    const claim = await post('/claim', {id: created.id});
    assert.equal(claim.status, 200);
    const {lease} = await claim.json();
    assert.equal((await post('/claim', {id: created.id})).status, 409, 'cannot claim twice');
    assert.equal((await post('/finish', {id: created.id, lease: 'wrong', result: 'x'})).status, 409);
    assert.equal((await post('/finish', {id: created.id, lease, result: 'Sunny'})).status, 200);
    const {messages} = await (await fetch(app.base + '/conversation', {headers: auth})).json();
    assert.equal(messages[0].state, 'done');
    assert.equal(messages[0].result, 'Sunny');
  } finally { await app.close(); }
});

test('the web panel loads without a token and sets a CSP', async () => {
  const app = await start();
  try {
    const res = await fetch(app.base + '/');
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-security-policy'), /frame-ancestors 'none'/);
  } finally { await app.close(); }
});

test('conversations: create, chat, auto-title, rename, archive', async () => {
  const app = await start();
  try {
    const post = (path, body) => fetch(app.base + path, {method: 'POST', headers: auth, body: JSON.stringify(body)});
    const created = await (await post('/conversations', {})).json();
    assert.ok(created.id > 1);
    assert.equal((await post('/chat', {prompt: 'Plan my Chicago move', conversation: created.id})).status, 200);
    await post('/chat', {prompt: 'Main thread hello'});
    const own = await (await fetch(app.base + '/conversation?id=' + created.id, {headers: auth})).json();
    assert.deepEqual(own.messages.map(m => m.text), ['Plan my Chicago move', 'At your service.']);
    const main = await (await fetch(app.base + '/conversation', {headers: auth})).json();
    assert.equal(main.messages[0].text, 'Main thread hello');
    let {conversations} = await (await fetch(app.base + '/conversations', {headers: auth})).json();
    assert.equal(conversations.find(c => c.id === created.id).title, 'Plan my Chicago move');
    assert.equal((await post('/conversations/rename', {id: created.id, title: '  Chicago  '})).status, 200);
    assert.equal((await post('/conversations/rename', {id: created.id, title: ''})).status, 400);
    assert.equal((await post('/conversations/archive', {id: 1})).status, 400);
    assert.equal((await post('/conversations/archive', {id: created.id})).status, 200);
    ({conversations} = await (await fetch(app.base + '/conversations', {headers: auth})).json());
    assert.deepEqual(conversations.map(c => c.id), [1]);
    assert.equal((await post('/chat', {prompt: 'x', conversation: created.id})).status, 404);
    assert.equal((await fetch(app.base + '/conversation?id=999', {headers: auth})).status, 404);
  } finally { await app.close(); }
});

test('an existing database keeps its history in the main conversation', {skip: usePostgres}, async () => {
  const {DatabaseSync} = await import('node:sqlite');
  const {mkdtempSync, rmSync} = await import('node:fs');
  const {join} = await import('node:path');
  const {tmpdir} = await import('node:os');
  const dir = mkdtempSync(join(tmpdir(), 'jarvis-'));
  const file = join(dir, 'old.sqlite');
  const old = new DatabaseSync(file);
  old.exec(`CREATE TABLE messages (id INTEGER PRIMARY KEY, role TEXT NOT NULL, text TEXT NOT NULL,
    state TEXT, result TEXT, lease TEXT, expires INTEGER)`);
  old.prepare('INSERT INTO messages (role,text) VALUES (?,?)').run('user', 'Before the upgrade');
  old.close();
  const server = createJarvis({token, apiKey: 'sk-test', database: file, request: fakeModel().request});
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  try {
    const base = 'http://127.0.0.1:' + server.address().port;
    const {messages} = await (await fetch(base + '/conversation', {headers: auth})).json();
    assert.deepEqual(messages.map(m => m.text), ['Before the upgrade']);
  } finally {
    await new Promise(resolve => server.close(resolve));
    rmSync(dir, {recursive: true, force: true});
  }
});

test('queued tasks are listed across conversations until claimed', async () => {
  const app = await start();
  try {
    const post = (path, body) => fetch(app.base + path, {method: 'POST', headers: auth, body: JSON.stringify(body)});
    const thread = await (await post('/conversations', {})).json();
    const a = await (await post('/task', {prompt: 'Task A'})).json();
    await post('/task', {prompt: 'Task B', conversation: thread.id});
    let {tasks} = await (await fetch(app.base + '/tasks', {headers: auth})).json();
    assert.deepEqual(tasks.map(t => t.prompt), ['Task A', 'Task B']);
    await post('/claim', {id: a.id});
    ({tasks} = await (await fetch(app.base + '/tasks', {headers: auth})).json());
    assert.deepEqual(tasks.map(t => t.prompt), ['Task B']);
  } finally { await app.close(); }
});

test('repeated bad tokens and heavy model use are rate limited', async () => {
  const server = createJarvis({token, apiKey: 'sk-test', database: ':memory:', store: await testStore(), request: fakeModel().request,
    limits: {failures: 2, model: 2, windowMs: 60_000}});
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  try {
    const base = 'http://127.0.0.1:' + server.address().port;
    const bad = () => fetch(base + '/conversation', {headers: {Authorization: 'Bearer nope'}});
    assert.deepEqual([(await bad()).status, (await bad()).status, (await bad()).status], [401, 401, 429]);
    const chat = () => fetch(base + '/chat', {method: 'POST', headers: auth, body: JSON.stringify({prompt: 'hi'})});
    assert.deepEqual([(await chat()).status, (await chat()).status, (await chat()).status], [200, 200, 429]);
    assert.equal((await fetch(base + '/conversation', {headers: auth})).status, 200, 'reading history still works');
  } finally { await new Promise(resolve => server.close(resolve)); }
});

function streamingModel(pieces, {fail = false} = {}) {
  const calls = [];
  const request = async (url, init) => {
    calls.push(JSON.parse(init.body));
    const events = pieces.map(delta => ({type: 'response.output_text.delta', delta}));
    if (fail) events.push({type: 'response.failed'});
    // Split mid-event to prove the parser buffers across chunks.
    const text = events.map(e => 'event: x\ndata: ' + JSON.stringify(e) + '\n\n').join('') + 'data: [DONE]\n\n';
    const half = Math.floor(text.length / 2);
    return new Response(new ReadableStream({start(c) {
      c.enqueue(new TextEncoder().encode(text.slice(0, half)));
      c.enqueue(new TextEncoder().encode(text.slice(half)));
      c.close();
    }}), {status: 200});
  };
  return {calls, request};
}

async function readEvents(res) {
  const text = await res.text();
  return text.split('\n\n').filter(Boolean).map(b => JSON.parse(b.replace(/^data: /, '')));
}

test('streamed chat sends pieces, then saves the full answer', async () => {
  const app = await start(streamingModel(['Good ', 'evening, ', 'sir.']));
  try {
    const res = await fetch(app.base + '/chat/stream', {method: 'POST', headers: auth, body: JSON.stringify({prompt: 'Hi'})});
    assert.equal(res.headers.get('content-type'), 'text/event-stream');
    const events = await readEvents(res);
    assert.deepEqual(events.filter(e => e.delta).map(e => e.delta), ['Good ', 'evening, ', 'sir.']);
    assert.deepEqual(events.at(-1), {done: true, answer: 'Good evening, sir.'});
    assert.equal(app.model.calls[0].stream, true);
    const {messages} = await (await fetch(app.base + '/conversation', {headers: auth})).json();
    assert.equal(messages.at(-1).text, 'Good evening, sir.');
  } finally { await app.close(); }
});

test('a stream that fails reports an error and stores nothing', async () => {
  const app = await start(streamingModel(['Half'], {fail: true}));
  try {
    const res = await fetch(app.base + '/chat/stream', {method: 'POST', headers: auth, body: JSON.stringify({prompt: 'Hi'})});
    const events = await readEvents(res);
    assert.ok(events.at(-1).error);
    const {messages} = await (await fetch(app.base + '/conversation', {headers: auth})).json();
    assert.equal(messages.length, 0);
  } finally { await app.close(); }
});

test('memory: remember in chat, list, add, delete, and it reaches the model', async () => {
  const app = await start();
  try {
    const post = (path, body) => fetch(app.base + path, {method: 'POST', headers: auth, body: JSON.stringify(body)});
    await post('/chat', {prompt: 'Remember that I drive an Aston Martin'});
    assert.equal((await post('/memories', {text: '  prefers short answers '})).status, 201);
    assert.equal((await post('/memories', {text: ''})).status, 400);
    let {memories} = await (await fetch(app.base + '/memories', {headers: auth})).json();
    assert.deepEqual(memories.map(m => m.text), ['prefers short answers', 'I drive an Aston Martin']);
    await post('/chat', {prompt: 'What do I drive?'});
    const sent = JSON.parse(app.model.calls.at(-1).body.input);
    assert.match(sent.memory, /Aston Martin/);
    assert.equal((await post('/memories/delete', {id: memories[0].id})).status, 200);
    ({memories} = await (await fetch(app.base + '/memories', {headers: auth})).json());
    assert.equal(memories.length, 1);
  } finally { await app.close(); }
});

test('MCP connector: secret path, tools, ask, queue and check a task', async () => {
  const {mcpKey} = await import('../server/mcp.mjs');
  const app = await start();
  try {
    const url = app.base + '/mcp/' + mcpKey(token);
    const rpc = (method, params, id = 1) => fetch(url, {method: 'POST', headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({jsonrpc: '2.0', id, method, params})}).then(r => r.json());
    assert.notEqual(mcpKey(token), token);
    assert.equal((await fetch(app.base + '/mcp/' + 'f'.repeat(40), {method: 'POST', body: '{}'})).status, 404);
    assert.equal((await fetch(app.base + '/mcp', {method: 'POST', body: '{}'})).status, 404);
    const init = await rpc('initialize', {protocolVersion: '2025-06-18', capabilities: {}, clientInfo: {name: 't', version: '1'}});
    assert.equal(init.result.serverInfo.name, 'jarvis');
    const note = await fetch(url, {method: 'POST', headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({jsonrpc: '2.0', method: 'notifications/initialized'})});
    assert.equal(note.status, 202);
    const {result: {tools}} = await rpc('tools/list', {});
    assert.ok(tools.some(t => t.name === 'ask_jarvis') && tools.some(t => t.name === 'queue_browser_task'));
    const asked = await rpc('tools/call', {name: 'ask_jarvis', arguments: {message: 'Hello from Claude'}});
    assert.equal(asked.result.content[0].text, 'At your service.');
    const queued = await rpc('tools/call', {name: 'queue_browser_task', arguments: {task: 'Find a table for two'}});
    const {id} = JSON.parse(queued.result.content[0].text);
    const status = await rpc('tools/call', {name: 'get_task', arguments: {id}});
    assert.equal(JSON.parse(status.result.content[0].text).state, 'queued');
    const convo = await rpc('tools/call', {name: 'read_conversation', arguments: {}});
    assert.match(convo.result.content[0].text, /Hello from Claude/);
    const bad = await rpc('tools/call', {name: 'nope', arguments: {}});
    assert.equal(bad.error.code, -32602);
    assert.equal((await fetch(url)).status, 405);
  } finally { await app.close(); }
});

test('speak returns audio from the speech model and checks length', async () => {
  const calls = [];
  const app = await start({calls, request: async (url, init) => {
    calls.push({url, body: JSON.parse(init.body)});
    return new Response(new Uint8Array([0x49, 0x44, 0x33, 1, 2, 3]), {status: 200, headers: {'Content-Type': 'audio/mpeg'}});
  }});
  try {
    const post = body => fetch(app.base + '/speak', {method: 'POST', headers: auth, body: JSON.stringify(body)});
    const res = await post({text: 'Good evening, sir.'});
    assert.equal(res.status, 200);
    assert.equal(res.headers.get('content-type'), 'audio/mpeg');
    assert.deepEqual([...new Uint8Array(await res.arrayBuffer())].slice(0, 3), [0x49, 0x44, 0x33]);
    assert.match(calls[0].url, /audio\/speech$/);
    assert.equal(calls[0].body.voice, 'fable');
    assert.equal((await post({text: ''})).status, 400);
    assert.equal((await post({text: 'a'.repeat(2001)})).status, 400);
  } finally { await app.close(); }
});

test('plan: live screenshot reaches the model and a tap comes back', async () => {
  const calls = [];
  const step = {type: 'tap', tab: 0, control: null, url: null, value: null, text: null, x: 0.5, y: 0.25};
  const app = await start({calls, request: async (url, init) => {
    calls.push(JSON.parse(init.body));
    return new Response(JSON.stringify({status: 'completed', output: [{content: [{type: 'output_text', text: JSON.stringify(step)}]}]}), {status: 200});
  }});
  try {
    const plan = body => fetch(app.base + '/plan', {method: 'POST', headers: auth, body: JSON.stringify(body)});
    const shot = 'data:image/jpeg;base64,' + Buffer.from('fake-jpeg').toString('base64');
    const res = await plan({prompt: 'Tap the blue button', history: [], tabCount: 1, screenshot: shot});
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), step);
    const content = calls[0].input[0].content;
    assert.equal(content[0].type, 'input_text');
    assert.doesNotMatch(content[0].text, /fake-jpeg|base64/);
    assert.deepEqual(content[1], {type: 'input_image', image_url: shot, detail: 'high'});
    assert.ok(calls[0].text.format.schema.properties.type.enum.includes('tap'));
    assert.equal((await plan({prompt: 'x', history: [], tabCount: 1, screenshot: 'data:image/png;base64,AAAA'})).status, 400);
    assert.equal((await plan({prompt: 'x', history: [], tabCount: 1})).status, 200, 'screenshot stays optional');
    assert.equal(typeof calls.at(-1).input, 'string');
  } finally { await app.close(); }
});
