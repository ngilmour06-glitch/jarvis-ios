import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createJarvis} from '../server/jarvis.mjs';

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
  const server = createJarvis({token, apiKey: 'sk-test', database: ':memory:', request: model.request});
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
