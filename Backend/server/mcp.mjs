import {createHmac, timingSafeEqual} from 'node:crypto';

// MCP (Model Context Protocol) endpoint so Claude can use JARVIS as a connector.
// Claude's custom connectors can't send a bearer header, so the endpoint lives
// at /mcp/<key>, where key is derived from COPILOT_TOKEN. The key is not the token.

export function mcpKey(token) {
  return createHmac('sha256', token).update('jarvis-mcp-v1').digest('hex').slice(0, 40);
}

const TOOLS = [
  {
    name: 'ask_jarvis',
    description: "Send a message to JARVIS, Noah's personal assistant, and get its reply. The exchange is saved in JARVIS's chat history.",
    inputSchema: {type: 'object', properties: {
      message: {type: 'string', description: 'What to say to JARVIS (up to 4,000 characters).'},
      conversation: {type: 'integer', description: 'Conversation ID. Defaults to 1, the main chat.'}
    }, required: ['message']}
  },
  {
    name: 'queue_browser_task',
    description: 'Queue a web task for JARVIS to carry out in a browser (the JARVIS Browser in the iPhone app, or the JARVIS panel in Safari). iOS only lets JARVIS browse while Noah has the app or Safari open, so the task waits until he starts it. Returns a task ID; check it with get_task.',
    inputSchema: {type: 'object', properties: {
      task: {type: 'string', description: 'What JARVIS should do on the web, in plain words.'},
      conversation: {type: 'integer', description: 'Conversation to file the task under. Defaults to 1.'}
    }, required: ['task']}
  },
  {
    name: 'get_task',
    description: 'Get the status (queued, running, done) and result of a browser task.',
    inputSchema: {type: 'object', properties: {id: {type: 'integer'}}, required: ['id']}
  },
  {
    name: 'list_conversations',
    description: "List JARVIS's conversations with their IDs and titles.",
    inputSchema: {type: 'object', properties: {}}
  },
  {
    name: 'read_conversation',
    description: 'Read the latest messages in a JARVIS conversation.',
    inputSchema: {type: 'object', properties: {id: {type: 'integer', description: 'Conversation ID. Defaults to 1.'}}}
  },
  {
    name: 'list_memories',
    description: 'List the facts JARVIS remembers about Noah.',
    inputSchema: {type: 'object', properties: {}}
  },
  {
    name: 'remember',
    description: 'Add a fact to JARVIS memory. Only use when Noah asks.',
    inputSchema: {type: 'object', properties: {text: {type: 'string'}}, required: ['text']}
  }
];

const text = value => ({content: [{type: 'text', text: typeof value === 'string' ? value : JSON.stringify(value, null, 2)}]});
const fail = message => ({...text(message), isError: true});

export function makeMcp({token, complete, cleanTitle}) {
  const key = Buffer.from(mcpKey(token));
  const matches = supplied => {
    const value = Buffer.from(supplied || '');
    return value.length === key.length && timingSafeEqual(value, key);
  };

  async function callTool(db, name, args = {}) {
    const conversationOf = async value => {
      const id = value === undefined || value === null ? 1 : value;
      return Number.isSafeInteger(id) && id > 0 && await db.conversation(id) ? id : null;
    };
    switch (name) {
      case 'ask_jarvis': {
        const message = typeof args.message === 'string' ? args.message.trim() : '';
        if (!message || message.length > 4000) return fail('Message must be 1 to 4,000 characters.');
        const conversation = await conversationOf(args.conversation);
        if (!conversation) return fail('Conversation not found.');
        return text(await complete(db, conversation, message));
      }
      case 'queue_browser_task': {
        const task = typeof args.task === 'string' ? args.task.trim() : '';
        if (!task || task.length > 4000) return fail('Task must be 1 to 4,000 characters.');
        const conversation = await conversationOf(args.conversation);
        if (!conversation) return fail('Conversation not found.');
        const id = await db.queueTask(conversation, task, Date.now());
        return text({id, state: 'queued',
          next: 'Noah starts it from the JARVIS app (JARVIS Browser) or the JARVIS panel in Safari. Check progress with get_task.'});
      }
      case 'get_task': {
        if (!Number.isSafeInteger(args.id)) return fail('Give a task ID.');
        const task = await db.task(args.id);
        return task ? text(task) : fail('Task not found.');
      }
      case 'list_conversations':
        return text(await db.conversations());
      case 'read_conversation': {
        const conversation = await conversationOf(args.id);
        if (!conversation) return fail('Conversation not found.');
        return text((await db.recent(conversation, 30)).map(({role, text, state, result}) =>
          ({role, text, ...(state ? {task: state} : {}), ...(result ? {result} : {})})));
      }
      case 'list_memories':
        return text((await db.memories()).map(m => m.text));
      case 'remember': {
        const value = cleanTitle(typeof args.text === 'string' ? args.text : '').slice(0, 300);
        if (!value) return fail('Nothing to remember.');
        if ((await db.memories()).length >= 100) return fail('Memory is full.');
        await db.addMemory(value, Date.now());
        return text('Saved to JARVIS memory.');
      }
      default:
        return null;
    }
  }

  async function handleMessage(db, message) {
    const id = message?.id;
    const respond = result => ({jsonrpc: '2.0', id, result});
    const error = (code, msg) => ({jsonrpc: '2.0', id: id ?? null, error: {code, message: msg}});
    if (!message || message.jsonrpc !== '2.0' || typeof message.method !== 'string') return error(-32600, 'Invalid request');
    const isNotification = id === undefined;
    switch (message.method) {
      case 'initialize':
        return respond({
          protocolVersion: typeof message.params?.protocolVersion === 'string' ? message.params.protocolVersion : '2025-06-18',
          capabilities: {tools: {listChanged: false}},
          serverInfo: {name: 'jarvis', title: 'JARVIS', version: '0.2.0'},
          instructions: "JARVIS is Noah's personal assistant with its own chat history, memory, and a browser it can operate. " +
            'Use queue_browser_task for web chores; Noah must have the JARVIS app or Safari open for it to run.'
        });
      case 'ping':
        return respond({});
      case 'tools/list':
        return respond({tools: TOOLS});
      case 'tools/call': {
        const result = await callTool(db, message.params?.name, message.params?.arguments || {});
        return result ? respond(result) : error(-32602, 'Unknown tool');
      }
      default:
        return isNotification ? null : error(-32601, 'Method not found');
    }
  }

  return {
    matches,
    async handle(req, res, db, body) {
      const send = (status, data, headers = {}) => {
        res.writeHead(status, {'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers});
        res.end(data === undefined ? '' : JSON.stringify(data));
      };
      if (req.method !== 'POST') return send(405, {error: 'Use POST'}, {Allow: 'POST'});
      try {
        if (Array.isArray(body)) {
          const replies = (await Promise.all(body.map(m => handleMessage(db, m)))).filter(Boolean);
          return replies.length ? send(200, replies) : send(202);
        }
        const reply = await handleMessage(db, body);
        return reply ? send(200, reply) : send(202);
      } catch (error) {
        return send(200, {jsonrpc: '2.0', id: body?.id ?? null, result: fail('JARVIS hit an error: ' + error.message)});
      }
    }
  };
}
