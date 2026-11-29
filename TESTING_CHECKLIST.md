# Testing Checklist

Status key: ✅ verified · 🧪 automated test exists · 📱 needs iPhone · ⬜ not built

## Automated (CI)
- 🧪 Backend: token checks, chat stores prompt and answer, length and size
  limits, model failure stores nothing, task queue lease flow, web panel CSP.
- 🧪 Backend: conversations (create, auto-title, rename, archive), old
  database migration, task list across conversations, rate limits.
- 🧪 App: server URL validation, message decoding, error text, route URLs,
  conversation list decoding, Markdown stripped before speaking.
- 🧪 CI checks the Safari extension files are inside the app bundle.
- ✅ Simulator build and launch screenshot (main, 2026-11-28).

## On Noah's iPhone (TestFlight)
- 📱 App installs from TestFlight and opens to "Hello, sir."
- 📱 Connect with the server URL and token; bad token shows an error.
- 📱 Send a message, get a reply; history survives closing the app.
- 📱 Send to Safari queues a task; the Safari panel runs it.
- 📱 Voice input asks for mic and speech permission and transcribes.
- 📱 Spoken replies play in a British voice and stop when toggled off.
- 📱 Conversations: create, switch, rename, remove (swipe).
- 📱 Safari: Settings → Apps → Safari → Extensions → JARVIS → allow; open
  JARVIS on a page; "Run from JARVIS" runs a task queued in the app; the result
  appears in the app's chat.
