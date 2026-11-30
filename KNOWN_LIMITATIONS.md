# Known Limitations

What iOS or the platforms don't allow, and what JARVIS does instead.

| Desktop-style ask | Why not on iPhone | What JARVIS does |
|---|---|---|
| Control any app or tap through the system | iOS sandboxes apps | App Intents and Shortcuts actions |
| Automate the browser in the background | Safari extensions run only while Safari is open, on pages the user allows | Tasks queue in the app; the user taps Run in the Safari panel |
| Act on pages without asking | Unsafe, and Safari asks per site | Each open, click or fill is shown for approval |
| Use Noah's ChatGPT chats, memory or plugins | The OpenAI API has no access to the ChatGPT account | JARVIS keeps its own history and memory on its backend |
| Use Apple Intelligence's ChatGPT link | Not offered to third-party apps | OpenAI API through the backend |
| Replace Siri | Not allowed | "Ask JARVIS" phrases via App Intents |
| Always-listening wake word | Background mic access isn't allowed for this | Push-to-talk and a hands-free mode while the app is open |
| Handle passwords, codes, payments | Blocked by design in the planner | JARVIS stops and hands control back |

## JARVIS Browser vs Safari

The JARVIS Browser (inside the app) is the one JARVIS can drive on request,
including tasks queued from Claude. It has its own logins, separate from
Safari's, because iOS doesn't let apps read Safari's cookies. Tasks still
run only while the JARVIS app is open; iOS suspends apps in the background.
