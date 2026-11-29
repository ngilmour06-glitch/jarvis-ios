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

// Names what is wrong without revealing any value.
function configProblems() {
  const problems = [];
  const token = (process.env.COPILOT_TOKEN || '').length;
  if (!token) problems.push('COPILOT_TOKEN is missing');
  else if (token < 32) problems.push(`COPILOT_TOKEN is ${token} characters; it needs at least 32`);
  if (!process.env.OPENAI_API_KEY) problems.push('OPENAI_API_KEY is missing');
  const db = process.env.DATABASE_URL || '';
  if (!db) problems.push('DATABASE_URL is missing');
  else if (!/^postgres(ql)?:\/\//.test(db)) problems.push('DATABASE_URL should start with postgresql://');
  else if (db.includes('[YOUR')) problems.push('DATABASE_URL still contains the [YOUR-PASSWORD] placeholder');
  return problems;
}

export default async function jarvis(req, res) {
  try {
    handler ??= build();
  } catch {
    res.writeHead(503, {'Content-Type': 'application/json', 'Cache-Control': 'no-store'});
    return res.end(JSON.stringify({error: 'JARVIS is not configured.', problems: configProblems()}));
  }
  return handler(req, res);
}
