# Unfinished work (Mac and iPhone)

Kept up to date so nothing is forgotten between tasks. The full feature status is in [STATUS.md](STATUS.md).
Android and Windows items are in [MyPet-Cross/docs/TODO.md](https://github.com/Gokulakrishnan610/MyPet-Cross/blob/main/docs/TODO.md).

Last updated: 7 December 2026.

## Where the code lives

| What | Where |
|---|---|
| Mac and iPhone source (work here) | `~/Downloads/MyPet` |
| Android, Windows, protocol (work here) | `~/Downloads/Rova-Cross` |
| Published repos | [MyPet-Apple](https://github.com/Gokulakrishnan610/MyPet-Apple), [MyPet-Cross](https://github.com/Gokulakrishnan610/MyPet-Cross) |
| Publish command | `python3 ~/Downloads/publish-rova.py --push "message"` |

The old single repo `Gokulakrishnan610/MyPet` was deleted on 1 December 2026.

## Done recently

### Mac agent upgrade (6 December 2026)
- [x] Plan the task first, then run it step by step
- [x] Split a request with several tasks into steps and run them in order
- [x] Skills: YouTube in Chrome, web answers, Google, Amazon and Flipkart prices
- [x] Use the bigger local models, with a separate coding model
- [x] Task queue with "done when" checks, retries and a repeat loop with Stop
- [x] Mac-aware model suggestions (runs well / tight fit / too large, download)
- [x] "Switch to Claude" only when the setting is on
- [x] Never types passwords, codes or card details
- [x] Quick vs extended planning (simple tasks fast, complex tasks deep with sub-steps)
- [x] Password delegation popup (secure macOS dialog, user types, Rova fills without seeing it)
- [x] Full-Chromium browsing with ad/tracker blocking (`browse` tool)
- [x] More model suggestions in the everyday list (dolphin-phi, dolphin3)
- [x] Scaled model suggestions for 8 GB, 16 GB, 32 GB+ Macs
- [x] More known sites and apps (Reddit, Stack Overflow, Figma, Canva, Notion, etc.)

### Agent tools and fixes (6 December 2026)
- [x] Primary model picker lists every downloaded model (it only offered the small built-in list before)
- [x] Agent page refreshes its model list; Auto uses the strongest installed model; phone agent and web answers no longer use an undownloaded model
- [x] Files and Terminal: read, list, find, write, edit, shell (writes and commands ask first)
- [x] Long-term memory (MEMORY.md and daily logs) and user skills (SKILL.md folders)
- [x] Reminders, scheduled and repeating requests, Reminders app items, with a list in Settings
- [x] Mac controls: volume, mute, dark/light, battery, Wi-Fi, disk, lock, date and time, speak, ask the user
- [x] Image questions use any installed image model; credential popups run on the main thread
- [x] A Stop marker left over from an old run no longer blocks tools; reminders and timers always notify
- [x] Context window scales with memory (16 GB and 32 GB Macs)

- [x] Parallel sub-agents for independent lookups, sized to memory; reviewer that fills one gap and saves lessons
- [x] MCP client (mcp.json, `mcpServers` format, approval unless autoApprove)
- [x] Retry a declined chat or coding reply with another installed model (Dolphin by default)
- [x] Undo for file writes and edits; long tool results saved to files; more actions for 7B+ models
- [x] News answers from Google News headlines; browser launch timeout and store page-reload race fixed

Checked end to end with qwen3:4b-instruct: MCP call through the agent (local test server), news headlines,
Amazon prices, the Chrome fallback when Amazon limits visits, `browse` on a live page, memory save and recall, reminder firing in the app, battery, volume,
folder listing, file reading, a user skill, coding, app opening, date and time.

### Everyday helpers (6 December 2026)
- [x] Morning briefing (weather, calendar, reminders, jobs, news, optional Gmail), daily time in Settings
- [x] Calendar read and add; reminders added to Apple Reminders so they reach the iPhone
- [x] Price and page watches with alerts; weekday times ("on Friday at 3pm")
- [x] Clipboard history (memory only) and translate/summarise/fix/explain/reply actions
- [x] Screen help (⌥⇧Space), PDF/Word/text questions, project mode with test and build detection
- [x] Downloads clean-up with undo, weekly summary, save-as-skill, resume after quit
- [x] Faster model for short questions, MCP presets, Services → Ask Rova, first-run setup, pet moods

Checked end to end: weather, headlines, page watch, PDF and Word answers, clean-up and undo, clipboard translation,
resume, fast model, save-as-skill, weekly summary, settings and setup screens.
Not yet checked in the running app: Calendar and Reminders (need permission), screen help, the Services menu,
price watch alerts, the first-run model download.

### Permissions and README (6 December 2026)
- [x] Builds signed with the Apple Development certificate when present, so permissions survive rebuilds
- [x] Screen Recording row: Allow, Open Settings, Restart Rova, Reset Rova's entry; Accessibility rechecks live
- [x] Installed to /Applications as version 0.2.0
- [x] Expanded README with system design, agent engine, tools, models, security, flows and file reference

Also checked on 6 December: YouTube inside a three-step plan (Believer played in Chrome, then an answer and a timer),
and the declined-reply retry (qwen2.5:1.5b declined a college-fest diss track; dolphin-phi:2.7b wrote it).

Still to check: the Ollama-app
import button. The credential popup needs a real sign-in test. Amazon may rate-limit repeated price checks.

## Not finished

### iPhone README screenshots
- The Home screen was captured on 1 December, but the files were in a temporary folder that was cleared. Nothing was published.
- Still needed: Home, Settings (top and scrolled), On iPhone chat with a timer request, Computer Connection, Alarms and timers.
- Crop the status bar before publishing, then add a screenshot table to the README.
- The installed iPhone build is signed with a free developer account and expires on **8 December 2026**. Rebuild and reinstall, then trust the profile again.

### Mac README screenshots
- The chat window and the Computer Connection window render blank when captured off screen. They need a capture from the running app with a demo profile (never the real desktop).

### Testing still owed
- iPhone: latest build features (history, alarms list, QR pairing, Mac Agent, live view), "Hey Rova" accuracy
- Mac: agent started from a phone, a remote Ollama server, the Apple model option in the app

### Larger items
See "Pending work" in [STATUS.md](STATUS.md): paired-device approval, pairing that survives a restart,
signing and notarisation, licence file, downloadable models on iPhone, built-in model engine.
