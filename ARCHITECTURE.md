# JARVIS Architecture

## Pieces

```
iPhone app (SwiftUI) ──HTTPS + bearer token──► Backend (Node 24, SQLite)
Safari extension     ──HTTPS + bearer token──►   ├─ /chat   → OpenAI Responses API
                                                 ├─ /task, /tasks, /claim, /finish  (Safari queue)
                                                 ├─ /conversations (+ /rename, /archive)
                                                 ├─ /plan   → one browser step as strict JSON
                                                 └─ /conversation (shared history)
```

- **App** (`App/`): `JarvisView` (chat, composer, connection sheet),
  `JarvisClient` (HTTP), `JarvisCredentials` (Keychain, this device only).
- **Backend** (`Backend/server/jarvis.mjs`): one process, one SQLite file.
  The OpenAI key lives only on the server. The app never holds it.
- **Safari extension** (`Extension/`, target `JarvisSafari`): Web Extension
  ported from Safari Copilot. `background.js` runs the plan loop against
  `/plan`, lists `/tasks`, claims and finishes tasks; `page.js` draws the
  floating panel and performs approved clicks and fills. Settings hold the
  server address and token in extension storage (an App Group to share the
  app's token is a later step and needs a new Apple resource).
- **Rate limits**: in-memory per client address; behind a single proxy all
  traffic shares one bucket, which is fine for one user.

## Build and release

- `jarvis-ios` → `.github/workflows/ios.yml`: backend tests on Ubuntu;
  XcodeGen + simulator build, unit tests, launch screenshot on macOS. No secrets.
- `kat-app` → `.github/workflows/jarvis-testflight.yml` (manual, `main` only):
  unpacks a snapshot of this repo from `.github/jarvis/source.zip.b64`,
  archives, signs with the shared Apple Distribution key and the
  `com.noahgilmour.jarvis` profile (team 4RWRV2TPA3), uploads for internal
  TestFlight. Secrets: `KAT_DISTRIBUTION_RSA_KEY_B64`, `ASC_PRIVATE_KEY`
  (kat-app only). Build number = that workflow's run number.
- To ship: refresh the snapshot in kat-app from `jarvis-ios`, then run the
  workflow. The snapshot matched `jarvis-ios` main on 2026-11-28.

## Rules

- Schema changes are additive only (new tables or columns), never drops.
- Secrets never enter the repo; this repo is public.
- Every page action from the extension goes through the user's approval.
