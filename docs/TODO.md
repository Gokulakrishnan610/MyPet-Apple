# Unfinished work (Mac and iPhone)

Kept up to date so nothing is forgotten between tasks. The full feature status is in [STATUS.md](STATUS.md).
Android and Windows items are in [MyPet-Cross/docs/TODO.md](https://github.com/Gokulakrishnan610/MyPet-Cross/blob/main/docs/TODO.md).

Last updated: 7 December 2026.

## Where the code lives

| What | Where |
|---|---|
| Mac and iPhone source (work here) | `~/Downloads/MyPet` |
| Android, Windows, protocol (work here) | `~/Downloads/NOVA-Cross` |
| Published repos | [MyPet-Apple](https://github.com/Gokulakrishnan610/MyPet-Apple), [MyPet-Cross](https://github.com/Gokulakrishnan610/MyPet-Cross) |
| Publish command | `python3 ~/Downloads/publish-nova.py --push "message"` |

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
- [x] Password delegation popup (secure macOS dialog, user types, NOVA fills without seeing it)
- [x] Full-Chromium browsing with ad/tracker blocking (`browse` tool)
- [x] Uncensored model suggestions (dolphin-phi, dolphin-mistral, dolphin-llama3)
- [x] Scaled model suggestions for 8 GB, 16 GB, 32 GB+ Macs
- [x] More known sites and apps (Reddit, Stack Overflow, Figma, Canva, Notion, etc.)

Still to check: YouTube inside a multi-step plan, Chrome fallback when Amazon rate-limits, the Ollama-app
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
- iPhone: latest build features (history, alarms list, QR pairing, Mac Agent, live view), "Hey Nova" accuracy
- Mac: agent started from a phone, a remote Ollama server, the Apple model option in the app

### Larger items
See "Pending work" in [STATUS.md](STATUS.md): paired-device approval, pairing that survives a restart,
signing and notarisation, licence file, downloadable models on iPhone, built-in model engine.
