// Vercel entry point. All routes are rewritten here by vercel.json.
// Env: COPILOT_TOKEN (32+ chars), OPENAI_API_KEY, DATABASE_URL (Supabase pooler URL),
// optional OPENAI_MODEL.
import {createHandler} from '../server/jarvis.mjs';
import {postgresAdapter, postgresStore} from '../server/store-postgres.mjs';

let handler;

function build() {
  const store = postgresAdapter(process.env.DATABASE_URL).then(postgresStore);
  // If the database can't be reached, let the next request try again.
  store.catch(() => { handler = undefined; });
  return createHandler({
    token: process.env.COPILOT_TOKEN,
    apiKey: process.env.OPENAI_API_KEY,
    store,
    trustProxy: true
  });
}

export default async function jarvis(req, res) {
  try {
    handler ??= build();
  } catch {
    res.writeHead(503, {'Content-Type': 'application/json', 'Cache-Control': 'no-store'});
    return res.end(JSON.stringify({error: 'JARVIS is not configured. Set COPILOT_TOKEN, OPENAI_API_KEY and DATABASE_URL.'}));
  }
  return handler(req, res);
}
