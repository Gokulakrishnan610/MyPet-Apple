# NOVA project status: Mac and iPhone

Code state as of 10 November 2026.

**Marks:** "Verified" means it was seen working on a real device or covered by an automated test.
"Built" means it compiles, but nobody has confirmed it in use.

| Platform | Stage | Run on real hardware? |
|---|---|---|
| Mac | Working beta | Yes |
| iPhone | Beta, partly verified | Yes (iPhone 18 Pro Max) |

## Features

| Feature | Mac | iPhone |
| --- | --- | --- |
| Local chat on the device | Verified | Built (Apple model) |
| Download and delete models | Built | Mac's models only |
| Memory-fit badges | Built | Shows Mac's |
| Custom Ollama server address | Built | No |
| Apple on-device model | Built; helper tested | Built |
| Dictation and spoken replies | Built | Built |
| Photo questions or photo text | Built | Built (text) |
| "Hey Nova" | Built | Partly working, accuracy needs work |
| Pet | Built | Built |
| Floating pet over other apps | Yes (desktop pet) | Not allowed by iOS |
| Chat history with retention | History, no retention setting | Built |
| Alarms and timers | No | Built; listed inside NOVA, not in Clock |
| Reminders and calendar | No | Built |
| Live Activity / ongoing notification | Not applicable | Verified with the test button |
| Computer agent (automation) | Built | Controls Mac: built |
| Task planner and skills (YouTube, store prices, web) | Built; tested with local models | Through the Mac |
| Task queue with checks and repeat | Built; tested | No |
| Mac-aware model suggestions | Built | No |
| Web search for the phone | Built | Built |

## Computer connection (NovaLink)

| Item | State |
|---|---|
| QR pairing, TLS 1.3 with pinned certificate | Verified (iPhone and Android with Mac) |
| Address hints in the QR, capability list | Automated tests only. The iPhone app ignores both |
| Mac chat from the phone | Connection confirmed; individual screens only partly checked |
| Live view of the screen (about 1 frame per second) | Built |
| Tasks: stop, delete, clear | Automated tests |
| Phone controls the computer (off by default, owner switches it on) | Gate tested; real agent runs not tested |
| iPhone with Windows | Protocol tested with the iPhone's code; no real devices |
| Android with Windows | Protocol tested; no real devices |

## Pending work

### Mac
- Test the agent when started from a phone, a remote Ollama server, and the Apple model option inside the app.
- Developer ID signing and notarisation (builds are signed ad hoc).
- NOVA's own model engine: a llama.cpp trial ran the existing model files at about Ollama's speed. It is not part of the app.
- Smoother live screen streaming and splitting large tasks automatically.

### iPhone
- Reinstall the latest build and check alarms, history, QR pairing, Mac Agent and live view.
- Improve "Hey Nova" accuracy.
- Hide buttons a computer does not support (needed for Windows).
- Downloadable models that run on the phone.

### Both
- "Allow this phone?" approval and a list of paired devices.
- Pairing that survives a restart (today a session lasts one hour).
- Release builds, signing, installers and automatic builds (CI).
- A licence file. The repository is public and has none yet.
- Tamil support on phones.

## Platform limits (not bugs)
- iOS cannot show a pet over other apps, control other apps, or add alarms to the Clock app's list.
- Apple's built-in model is managed by the system and does not support Tamil.

Earlier planning documents are in [plans/](plans/). They describe intentions, not the current state.
