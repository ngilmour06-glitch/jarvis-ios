# Deploying the JARVIS backend

Hosted setup: **Vercel** runs the server (`Backend/api/jarvis.mjs`) and
**Supabase Postgres** stores history, conversations, tasks and memory in its
own `jarvis` schema (not exposed through Supabase's public REST API). Tables
are created automatically on first request.

## Live setup (created 2026-11-29)

- Vercel project **jarvis-backend** → https://jarvis-backend-sage.vercel.app
  (root `Backend`, Node 24, deployed from `jarvis-dev`). Vercel login applies
  to preview builds only; production is protected by the JARVIS token.
- Supabase project **jarvis** (ref `vbweihdysvsicundqqfe`, us-east-2, free),
  in the Nightshift organization, separate from Nightshift's data.
- Remaining: set the three variables below, then redeploy.

## Environment variables (Vercel → Project → Settings → Environment Variables)

| Name | What it is | Who sets it |
|---|---|---|
| `COPILOT_TOKEN` | Random secret, 32+ characters. The app and Safari extension use it to sign in. | Noah |
| `OPENAI_API_KEY` | OpenAI API key. Stays on the server only. | Noah |
| `DATABASE_URL` | Supabase → Project → Connect → **Transaction pooler** URI (port 6543), with the database password filled in. | Noah |
| `OPENAI_MODEL` | Optional. Defaults to `gpt-4o-mini`. | Optional |

Generate a token on a Mac or in any terminal: `openssl rand -hex 32`.

## Vercel project settings

- Root directory: `Backend`
- Framework preset: Other. No build command.
- Node.js version: 22.x or 24.x.

## After deploying

1. Open `https://<your-project>.vercel.app/health` with the token
   (the app does this for you when you tap Connect).
2. In the JARVIS app: Settings → server `https://<your-project>.vercel.app`
   and the same token.
3. In Safari: JARVIS extension → Settings → same address and token.

## Running locally instead

`cd Backend && COPILOT_TOKEN=… OPENAI_API_KEY=… node server/start-jarvis.mjs`
uses SQLite (`JARVIS_DB`, default `jarvis.sqlite`).
