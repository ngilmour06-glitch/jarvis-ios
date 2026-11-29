# JARVIS for iPhone

A standalone SwiftUI app targeting iOS 17 and later. The first native build
includes the JARVIS launch greeting, shared chat history, a Safari task queue,
and a connection screen with Keychain storage for the server token.

## Build

Generate the Xcode project on a Mac with `xcodegen generate` in this folder.
Open `Jarvis.xcodeproj`, choose the Jarvis scheme, and build for an iPhone
simulator. For device distribution, register a separate app record and bundle
ID for JARVIS and sign it with the Apple Developer team. The placeholder in
`project.yml` is `com.noahgilmour.jarvis`.

## Connect

The included Backend directory contains the existing shared chat and task
server. Deploy it on a Node.js 24 host with HTTPS and a persistent SQLite file.
Set `OPENAI_API_KEY`, `COPILOT_TOKEN` (32+ characters), and `JARVIS_DB`, then
run `node Backend/server/start-jarvis.mjs`. The default port is 8787.

In the app, enter the HTTPS server origin and the server token. The app
verifies its connection before saving the token. Use Send to chat. Send to
Safari adds a task to the backend queue. Executing the task needs the
separate updated JARVIS Safari extension connected to the same backend.
The existing Safari Copilot TestFlight build does not read the JARVIS queue.

The native app has not yet been compiled on Xcode, signed, or uploaded.
