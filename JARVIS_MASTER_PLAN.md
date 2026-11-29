# JARVIS Master Plan

Goal: a polished native iPhone assistant, TestFlight-ready. This file lists every
outstanding requirement in priority order. Status lives in DEVELOPMENT_STATUS.md.

## Audit baseline (2026-11-28, commit 191ae9a)

What already works and must be preserved:

- SwiftUI app (iOS 17+, iPhone, portrait, dark theme, "ice on ink" look,
  "Hello, sir." greeting, JARVIS app icon).
- Connection screen: HTTPS-only server URL, 32+ character token, verified
  before saving, token stored in Keychain (this-device-only).
- Chat via backend `/chat` (OpenAI Responses API) with shared history polled
  every 5 seconds; "Send to Safari" queues a task via `/task`.
- Node 24 backend (`Backend/server/jarvis.mjs`): SQLite history, bearer auth
  with constant-time compare, size limits, task claim/lease/finish, browser
  step planner (`/plan`) with a strict JSON schema and prompt-injection rules.
- CI: GitHub Actions on `macos-26` generates the project with pinned XcodeGen,
  builds for the simulator, launches the app and uploads a screenshot.

Gaps found:

- No unit or UI tests; no backend tests; CI does not run tests.
- One global conversation; no threads, no local cache, no streaming.
- No voice input or spoken replies.
- The Safari extension lives in a separate repo (`safari-copilot`) and does
  not read the JARVIS queue. There is no extension target in this project.
- No signing, archive or TestFlight upload; no privacy manifest.
- Repo is public. No secrets are committed, but keep it that way.

## Requirements in priority order

### P0 Foundation
1. Dedicated development branch `jarvis-dev`; CI runs on it.
2. Swift unit test target (URL validation, client decoding, error mapping).
3. Backend test suite with `node --test` (auth, limits, chat, task lease)
   using a stubbed model request; CI job on Ubuntu.

### P1 Core assistant
4. Conversations: multiple threads with titles, rename, delete; backend schema
   migration that keeps existing rows (additive only, no destructive changes).
5. Local persistence (SwiftData) so history shows offline and loads instantly.
6. Streaming replies (server-sent events) with a typing state and cancel.
7. Markdown rendering, copy, retry on failure, clear error states.
8. Voice input: on-device speech recognition with microphone and speech
   permission strings; push-to-talk button in the composer.
9. Spoken replies: AVSpeechSynthesizer with a toggle and voice choice.
10. Hands-free voice mode (listen, answer aloud, listen again) once 8 and 9 pass.

### P1 Backend and security
11. Model provider layer: OpenAI today, room for Anthropic or others by config.
12. Tool registry so new tools (web search, calendar, reminders, notes) plug in
    without touching chat code.
13. Per-device tokens with revoke, replacing the single shared token; rate limit.
14. Deployment guide and config for an HTTPS host with persistent storage.

### P1 Safari extension
15. Safari Web Extension target inside this project (supported on iOS 15+),
    ported from `safari-copilot`, sharing the app's token through an App Group
    keychain.
16. Extension popup: chat with JARVIS, run queued tasks, show step approvals.
17. Page actions (read, open, click, fill) through the existing `/plan` loop,
    with user approval for opening pages and acting on controls.

### P2 Extensions to the platform
18. App Intents: "Ask JARVIS" in Siri, Shortcuts and the Action button.
19. Share extension: send a page, text or image to JARVIS.
20. Home Screen and Lock Screen widget for quick ask.

### P3 Release
21. Signing settings with the team ID; bundle IDs for app and extension;
    App Group.
22. CI release lane: archive, sign and upload to TestFlight using an App Store
    Connect API key stored only in GitHub Actions secrets.
23. PrivacyInfo.xcprivacy, usage descriptions, privacy policy URL,
    export-compliance flag.

## Platform limits (documented, not bugs)

- iOS apps cannot control other apps or tap through the system. Browser
  automation is limited to Safari pages the user grants to the extension, and
  only while Safari is open.
- Extensions cannot run a task in the background when Safari is closed; the
  user starts a queued task from the extension panel.
- Third-party apps cannot use Apple Intelligence's built-in ChatGPT
  integration or drive the ChatGPT app. "ChatGPT compatibility" here means the
  OpenAI API through the backend, plus App Intents so Shortcuts can pass
  results between JARVIS and other assistants.
- Siri cannot be replaced; App Intents give phrases that launch JARVIS actions.

## Release infrastructure already in place (reuse, don't recreate)

- Team 4RWRV2TPA3; app record "JARVIS by Noah Gilmour", `com.noahgilmour.jarvis`.
- kat-app `jarvis-testflight.yml` signs and uploads from a source snapshot,
  using kat-app's `KAT_DISTRIBUTION_RSA_KEY_B64` and `ASC_PRIVATE_KEY` secrets
  and profile "JARVIS TestFlight Distribution". Last run succeeded 2026-11-29.
- kat-app `safari-copilot-testflight.yml` shows the two-profile pattern
  (app + extension) to copy for item 15.

## What needs Noah

- Approval to create a provisioning profile and App Group for a JARVIS Safari
  extension bundle ID (new Apple account resources; nothing revoked).
- Access for Claude to the `safari-copilot` repo, and write access to
  `kat-app` when it's time to refresh the release snapshot.
- A backend host with `OPENAI_API_KEY` and the server token set on it.
- Testing on his iPhone (voice, Safari extension, TestFlight install).
