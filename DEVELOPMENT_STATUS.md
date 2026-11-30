# JARVIS Development Status

Branch: `jarvis-dev`. Plan: JARVIS_MASTER_PLAN.md.

## How work is verified

The development environment is Linux, so Swift code is compiled and run by the
GitHub Actions macOS job on every push. A change counts as verified only when
that job passes. Things only a real iPhone can prove (microphone, speech,
Safari extension on device, TestFlight install) are marked "needs device".

## Log

### 2026-11-28
- Audited repo at 191ae9a. Last CI run on main: success (simulator build and
  launch screenshot).
- Created this file and the master plan on `jarvis-dev`.
- Audited kat-app release pipeline: JARVIS snapshot matches main; signing,
  profile and ASC key already exist there. Added ARCHITECTURE.md,
  KNOWN_LIMITATIONS.md, TESTING_CHECKLIST.md.
- Item 3: backend `node --test` suite, 7/7 passing locally (Node 22).
- Item 2: `JarvisTests` unit test target and CI test step. ✅ CI: 4/4 Swift
  tests pass on macos-26 simulator.
- Item 4: multiple conversations. Backend (additive migration, old DBs keep
  history in "Main") and app list with new, rename, remove. ✅ CI build + tests.
- Items 8–9: push-to-talk speech input (on-device when available) and spoken
  replies (en-GB voice, speaker toggle). ✅ CI build. 📱 needs device for mic.
- Item 15–17 (in progress): Safari Copilot extension merged in as
  `JarvisSafari` (com.noahgilmour.jarvis.safari). Reads the JARVIS queue via new
  GET /tasks, runs with the same approval rules, saves results via /finish.
- Item 13 (partial): rate limits on bad tokens and on model routes.
- Read GPT's "Claude Jarvis Development Loop" (recommends merging Safari
  Copilot into JARVIS, now done) and Grok's audit (addressed: tests, docs,
  rate limiting, voice; still open: structured memory, polling, pinning).

### 2026-11-29
- Item 6: streaming replies (`/chat/stream`, SSE) with live typing in the app
  and fallback for older servers. ✅ CI.
- Item 7: inline Markdown in chat bubbles. ✅ CI.
- Structured memory (Grok): `memories` table, "Remember that …" in chat,
  Memory screen to add/delete. ✅ CI.
- Polling backs off from 5 s to 30 s when nothing changes (Grok). ✅ CI.
- Item 14: storage layer with SQLite and Postgres stores; Vercel entry
  (`Backend/api/jarvis.mjs`, `vercel.json`), `/health`, DEPLOY.md. Backend
  tests run against both stores in CI (PGlite for Postgres). ✅ CI.
- Item 18: App Intents — "Ask JARVIS" and "Send task to JARVIS in Safari"
  for Siri, Shortcuts and the Action button. ✅ CI build. 📱 needs device.

- Release prep: `scripts/release/make_snapshot.py`, v0.2.0, PrivacyInfo.xcprivacy,
  ITSAppUsesNonExemptEncryption=NO; CI compiles the release package for device. ✅
- **TestFlight: JARVIS 0.2.0 (build 3) uploaded** via kat-app
  jarvis-testflight run 46322544803 from jarvis-dev@e0bf6a7 (app only, no
  Safari extension). "Upload succeeded"; processing at Apple. 📱 install + test.
  Note: Apple warns builds must use the iOS 27 SDK from April 2027.

### 2026-11-29 (evening)
- Noah's target clarified: Claude/ChatGPT-style app, Safari panel that acts
  while he watches, JARVIS acting in a browser on request, JARVIS as a
  Claude connector. iOS can't drive Safari in the background → in-app
  JARVIS Browser is the "jump in anytime" path (see KNOWN_LIMITATIONS.md).
- Chat UI rework (drawer, new chat, bubbles, composer + menu). ✅ CI.
- JARVIS Browser: WKWebView agent on /plan, isolated script world,
  highlights targets, approvals (toggle), stop, take-over, saves runs to
  chat, runs queued tasks. ✅ CI build + tests. 📱 needs device.
- Claude connector: /mcp/<HMAC key> with 7 tools. ✅ tests (SQLite +
  Postgres), ✅ deployed (wrong key → 404). App shows/copies the address.
- **TestFlight build 5** (0.2.0) uploaded from jarvis-dev@bcda16b, app only.

- App ID com.noahgilmour.jarvis.safari registered and App Store profile
  "JARVIS Safari TestFlight Distribution" (KTA97K7YPH) created in the
  developer portal (with Noah, in his browser).
- **TestFlight build 6** (0.2.0) uploaded WITH the Safari extension,
  signed com.noahgilmour.jarvis + .safari (kat-app run 46330704912). 📱 test.

- TestFlight group "JARVIS Internal" is manual-distribution: builds 3/5
  were never assigned. Added build 6 by hand; kat-app workflow now adds
  each build automatically after processing (✅ worked for build 7).
  Noah's tester status was "Invited" — he must accept the invite.
- Orb home: animated glowing orb (idle/listening/thinking/speaking), tap to
  talk, silence ends a turn, spoken replies in best en-GB male system voice
  (Daniel), auto re-listen; chats one tap away. Not a copy of the film's
  voice or graphics. ✅ CI.
- **TestFlight build 7** with orb + Safari extension, auto-added to group.

- Noah installed build 6 on iPhone (TestFlight shows "Installed 0.2.0 (6)").
- Natural voice: backend /speak (OpenAI gpt-4o-mini-tts, voice "fable",
  calm British delivery) ✅ tests + deployed; app plays it with the orb
  pulsing to real loudness, falls back to Daniel; toggle "Natural voice".
- **TestFlight build 8** uploaded and auto-added to JARVIS Internal.

### Full sweep (2026-11-29 night)
- Supabase security + performance advisors: no findings. anon/authenticated
  have no access to the jarvis schema; RLS now enabled on all jarvis tables
  (owner role used by the backend bypasses it). ✅
- CI green on jarvis-dev@9e04d1a; backend redeployed; wrong connector key → 404. ✅
- TestFlight: builds 6, 7, 8 in JARVIS Internal; Noah installed 6.
- `main` is still the pre-work commit 191ae9a while Vercel production builds
  from `main` on push. Proposed: fast-forward main to jarvis-dev with tag
  rollback-2026-11-29 (needs Noah's OK).

- One-tap Safari pairing (app → https://<server>/#jarvis-pair=…, extension
  pre-fills settings, Noah taps Save). ✅ CI.
- Widgets extension (iOS 18+): Home Screen orb, Lock Screen circular and
  rectangular, Control Center control; jarvis://listen opens the orb
  listening. App ID com.noahgilmour.jarvis.widgets + profile C2LK548WQG. ✅ CI.
- Release workflow signs every extension in the package.
- **TestFlight build 9**: app + Safari extension + widgets, auto-added to
  JARVIS Internal.

- Orb greets with "Hello, sir." on every open (natural voice, cached on the
  phone), then listens. **TestFlight build 10**, auto-added to JARVIS Internal.

## Open items (not blocking daily use)
- Supabase free tier pauses after ~7 days without traffic; free tier has no
  downloadable backups.
- Builds must move to the iOS 27 SDK before April 2027 (runner Xcode update).
- 2FA not enabled on Vercel.
- Share sheet: via a Shortcut that runs Ask JARVIS (documented in app help);
  a dedicated share extension would need keychain sharing for the token.
- Needs device testing: voice loop timing, natural voice, JARVIS Browser,
  Safari panel, Claude connector.

## Blockers
- TestFlight with the extension needs a provisioning profile for
  com.noahgilmour.jarvis.safari. The kat-app release workflow only fetches
  the app profile today, so the release snapshot must stay app-only until a
  second profile exists.
- Safari extension profile and App Group need Noah's approval (blocks 15).
- kat-app is attached read-only; refreshing the release snapshot needs write.
- (resolved 2026-11-29) Backend configured and ✅ verified end to end: chat
  from the web panel returned a reply and both messages were stored in
  Supabase (jarvis.messages = 2).

## Next
- Noah: install TestFlight build 3, connect with the server address + token.
- Noah: install build 6; enable the Safari extension; device-test chat,
  voice, JARVIS Browser, Safari panel, Claude connector.
- Deploy backend once approved, then refresh the kat-app release snapshot
  (app-only until the extension profile exists) and upload to TestFlight.
- Share extension (19), widget (20), PrivacyInfo.xcprivacy (23).
