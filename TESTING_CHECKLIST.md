# Testing Checklist

Status key: ✅ verified · 🧪 automated test exists · 📱 needs iPhone · ⬜ not built

## Automated (CI)
- 🧪 Backend: token checks, chat stores prompt and answer, length and size
  limits, model failure stores nothing, task queue lease flow, web panel CSP.
- 🧪 App: server URL validation, message decoding, error text.
- ✅ Simulator build and launch screenshot (main, 2026-11-28).

## On Noah's iPhone (TestFlight)
- 📱 App installs from TestFlight and opens to "Hello, sir."
- 📱 Connect with the server URL and token; bad token shows an error.
- 📱 Send a message, get a reply; history survives closing the app.
- 📱 Send to Safari queues a task; the Safari panel runs it.
- ⬜ Voice input asks for mic permission and transcribes.
- ⬜ Spoken replies play and can be turned off.
- ⬜ Multiple conversations: create, rename, delete.
