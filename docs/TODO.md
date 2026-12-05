# Unfinished work (Mac and iPhone)

Kept up to date so nothing is forgotten between tasks. The full feature status is in [STATUS.md](STATUS.md).
Android and Windows items are in [MyPet-Cross/docs/TODO.md](https://github.com/Gokulakrishnan610/MyPet-Cross/blob/main/docs/TODO.md).

Last updated: 6 December 2026.

## Where the code lives

| What | Where |
|---|---|
| Mac and iPhone source (work here) | `~/Downloads/MyPet` |
| Android, Windows, protocol (work here) | `~/Downloads/NOVA-Cross` |
| Published repos | [MyPet-Apple](https://github.com/Gokulakrishnan610/MyPet-Apple), [MyPet-Cross](https://github.com/Gokulakrishnan610/MyPet-Cross) |
| Publish command | `python3 ~/Downloads/publish-nova.py --push "message"` |

The old single repo `Gokulakrishnan610/MyPet` was deleted on 1 December 2026.

## In progress

### Mac agent upgrade (started 6 December 2026)
- [ ] Plan the task first, then act step by step and check each step (observe, act, verify)
- [ ] Split a request with several tasks into steps and run them in order
- [ ] Reliable skills: play a song on YouTube in Chrome, search the web, look up a product price on Amazon and other shops
- [ ] Use the bigger local models now in Ollama, including a coding model for coding tasks
- [ ] Task queue: run prompts one after another, check each finished, optional repeat loop with a Stop button
- [ ] Mac-aware model suggestions like LM Studio (this Mac's chip and memory, fits / tight / too big, download)
- [ ] "Switch to Claude" suggestion only when a setting is on; local mode stays local
- [ ] Agent never types passwords, even when given one in the request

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
