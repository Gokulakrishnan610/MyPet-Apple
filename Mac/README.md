# Rova

> Commands in this file are run from the `Mac/` folder. Shared Swift code is in `../Shared`. See the [repository README](../README.md) and [status](../docs/STATUS.md).

> Formerly NOVA. Renamed in December 2026 because several other apps and assistants already use that name. The first launch moves NOVA's settings, data and saved keys over.

Rova is a native macOS menu-bar assistant with local chat, two draggable desktop companions, and a studio for user-started automation tests.

## Start

Run `./scripts/make-dmg.sh` to get `build/Rova.dmg`, or `./scripts/install-local.sh` to install straight to **/Applications**. The app carries its own speech engine, Ollama server and Node.js, so nothing else needs installing. The installed app keeps its models in `~/Library/Application Support/Rova/runtime/models`. Click the sparkle in the menu bar and choose **Open Rova**, **Dictate in Rova**, or **Show Pet**. Drag the pet to move it and click it to open chat. Its toolbar opens chat, starts dictation, or shows pet actions. Switch between **Ember**, a sunset cat, and **Pip**, a cloud dragon, from pet actions or **Settings → Companion**. Rova remembers the selection. The menu’s **Stop Activity** item cancels chat, voice, and automation activity. The pet animates while moving or working and honors Reduce Motion.

To rebuild, run `./scripts/build.sh` with Xcode installed. The build uses Apple frameworks and no package dependencies. It targets macOS 13 or later and is locally ad-hoc signed.

## Models and memory

Rova was designed around the MacBook Pro Mac14,7 with Apple M2 and 8 GB of unified memory. One request runs at a time. A Rova-started Ollama server binds to loopback and allows one loaded model and one parallel request. The local agent uses a 4,096-token context and unloads its model when the turn ends. Image analysis uses a 2,048-token context. Rova starts Ollama on demand and stops its own server at quit.

| Role | Model | When it runs |
| --- | --- | --- |
| Primary | `qwen2.5:1.5b` Q4_K_M | **Primary · local** selection |
| Tamil text option | `gemma3:1b-it-qat` Q4_0 | Select as the primary local model |
| Secondary | `qwen3:1.7b` Q4_K_M | **Auto · local** and **Secondary · local** |
| Vision | `moondream:1.8b` Q4_0 | An approved attachment or a local agent screenshot |
| Optional Groq | `openai/gpt-oss-120b` | Explicit provider selection and confirmation |
| Optional OpenRouter | `openrouter/free` | Explicit provider selection and confirmation |

[Model configuration](Assets/models.json) also lists Qwen 2.5 3B, Llama 3.2 3B, and Phi-3 Mini as manual primary choices. Download and benchmark a candidate before using it. The small vision model is suited to basic image questions. Ask it in English for the most reliable results.

With no server active, Rova and `./scripts/serve-local.sh` use the workspace’s `build/models` directory if present, otherwise Ollama's normal model store. For a manual installation of the models, open two terminals here:

```sh
# Terminal 1
mkdir -p build/models
./scripts/serve-local.sh
```

```sh
# Terminal 2
ollama pull qwen2.5:1.5b
ollama pull qwen3:1.7b
ollama pull gemma3:1b-it-qat
# Optional, one-time download to enable image analysis
ollama pull moondream:1.8b
python3 scripts/benchmark.py
```

If an existing Ollama server is listening, Rova uses its model store and settings. Use the supplied server script for reproducible single-model limits. The benchmark reports cold first-visible-answer latency, wall time, model load time, generation throughput, and peak loaded-model memory sampled from Ollama. Its memory reading covers the model and its runtime allocation as reported by Ollama. It is not total system memory or process RSS. Reasoning throughput includes internal thinking tokens.

See [results from this Mac](BENCHMARK.md) for speed, memory, and language checks.

## English, Tamil, and cloud

English is the default. Write in Tamil or ask for a Tamil reply. Select English or Tamil dictation in **Settings**. Click the microphone to start recording and click it again to transcribe, or wait for the 45-second limit. Rova uses a local Whisper Base Q5_1 model on two CPU threads. It exits after transcription and removes the temporary recording. Review the draft before sending. macOS will ask for microphone access the first time. The speaker button reads the latest reply using an installed English or Tamil system voice. Enable **Read replies aloud** to hear new replies automatically.

The local speech engine is built into `build/voice` and copied into the app by `build.sh`. To rebuild it from source, run `./scripts/setup-voice.sh` with CMake installed. It fetches the pinned whisper.cpp release and verifies the multilingual model’s SHA-256.

Rova uses macOS Keychain for optional Groq and OpenRouter API keys. Enter the keys in **Settings**. Groq usage follows the account’s plan and quota, so use a free-tier account for zero-cost requests. OpenRouter uses its free router. Rova asks before sending the current prompt and recent text context to the selected provider. Image analysis is local.

## Automation Studio

Open **Automation Studio** from the menu bar, the pet’s actions, or the chat header. To try the first workflow, choose **Review Workflow → Start**. The bundled sample validates Rova’s model JSON and checks for the primary-model key. Each run shows its result and the steps completed. Review the same plan again to replay it.

| Action | Effect |
| --- | --- |
| `checkJSON` | Parse the selected local file as JSON |
| `containsText` | Assert that the selected UTF-8 file contains the literal `value` |
| `checkSwift` | Run the fixed `swiftc -frontend -parse` check on the selected file |
| `openApp` | Open the app you selected in the file picker |
| `assertButton` | Find one button with the exact accessibility label in `value` |
| `movePointer` | Move the cursor to the matching button |
| `pressButton` | Activate the matching button through macOS Accessibility |

A plan is a JSON array of up to 12 steps. Use the **Examples** menu for templates. Desktop button actions require an earlier `openApp` step, macOS Accessibility access for Rova, and the selected app’s focused window. A missing or ambiguous label, focus change, or failed check stops the workflow. Press actions can affect the selected app, so the review shows every label before Start. **Stop Automation** cancels pending steps and the active Swift parser. Actions already performed retain their effects.

For a desktop smoke test, choose Calculator in **Choose App** and use the workflow below. It opens Calculator, checks for its **7** button, and moves the pointer there. To draft a different plan from a natural-language instruction, give chat the supported action names above and paste the returned JSON into the editor for review.

```json
[
  { "action": "openApp" },
  { "action": "assertButton", "value": "7" },
  { "action": "movePointer", "value": "7" }
]
```

The **Terminal** tab starts with `pwd`. Review or edit the command and add notes, then **Copy Command** and **Open Terminal**. Paste and run it in Terminal yourself to use the full shell under your macOS account. Rova's workflow language has no arbitrary shell action. Chat can draft JSON or suggest commands as text. The bundled app has no command-line, network, URL scheme, or subprocess endpoint for starting workflows. The separately reviewed Coding CLI launcher opens an interactive Terminal session. The Swift check has fixed arguments, a short timeout, and parses source without running the selected code.

Run `./scripts/test-automation.sh` to exercise JSON and Swift checks, replay, cancellation, and rejection of unsupported actions. Desktop control depends on the selected app exposing accessible buttons. The desktop runner uses accessibility labels and does not inject arbitrary keystrokes. The Browser tab below handles web controls separately.

## Architecture and phase boundaries

- **AppKit shell and SwiftUI views** provide the menu, desktop pet, chat, settings, and generation controls. Ember and Pip use native vector drawing in [Pet.swift](Sources/Pet.swift). [rova.svg](Assets/rova.svg) is the original robot artwork.
- **Assistant** handles routing, streamed UI updates, bounded context, cancellation, and local chat history. It atomically saves the current conversation to `~/Library/Application Support/Rova/history.json`. Image bytes and API keys stay out of that file. Start a fresh transcript from the chat header. Editable companion memory is saved separately and supplied directly to local text requests. Recent chat text can still contain preferences discussed in that chat.
- **ModelClient and LocalRuntime** handle Ollama chat and image streams, provider SSE, and on-demand server startup.
- **Voice** handles permission-gated dictation and local speech synthesis. It launches Whisper only while transcribing.

Subsequent phases can add searchable project memory, persistent workflow checkpoints, and model-generated plans with user review. Browser and GitHub integrations remain separate from the current local workflow runner.

[Ollama chat API](https://docs.ollama.com/api/chat) · [Groq free-plan limits](https://console.groq.com/docs/rate-limits) · [OpenRouter free models](https://openrouter.ai/collections/free-models) · [whisper.cpp](https://github.com/ggml-org/whisper.cpp)

## Quick actions, browser checks, and coding CLIs

Use Send in chat after typing or dictating one of these:

- `Open Chrome` opens the installed Google Chrome app.
- `Hi Rova, search hosting` or `Hi Rova, open Chrome and search for hosting` opens Google results directly in Chrome. After a spoken `Open Chrome`, you can also say `Search hosting` while the listening session is open.
- `Open Gmail`, `Open Hostinger`, and `Open Google Analytics` open those sites in Chrome in either mode. `Read the current Chrome tab` shows page text locally in chat without saving or sending that result to a model. Enable Chrome’s Apple Events setting in the Chrome profile you use for the read command.
- `Check website http://localhost:3000 for Dashboard` prepares a browser check. Review the URL and expected text. Add a field and click selector if the check should interact with a control.
- `Use Codex to run the tests` or `Use Claude Code to review the login form` prepares a coding task. Choose the project folder, review the command, and choose **Start in Terminal**.

Say **“What can you do?”** to see the command list in Rova. Use **“Open Calendar”**, **“Open Reminders”**, **“Open Notes”**, **“Open Calculator”**, **“Open Safari”**, or **“Open Mail”** for everyday apps. **“Set a timer for 5 minutes”** starts a timer while Rova is running. **“Cancel timer”** clears it.

Say **“Compose email”** to fill in a draft, or type **“Send email to person@example.com subject Update body The test passed.”** to prefill it. Review the draft, choose **Open Mail Draft**, and send it from your default mail app. For cursor actions, say **“Move cursor to button 7 in Calculator”** or **“Click button 7 in Calculator”**, then review the workflow and press **Start**. Desktop actions use macOS Accessibility and the named button’s accessibility label.

For Claude Code, run `claude auth login` in Terminal if the CLI is signed out. Then choose a project and review the task in Rova’s **Coding CLI** tab.

For an offline first run, open **Automation Studio → Browser → Load Demo → Review Browser Check → Start Browser Check**. The demo fills a project field, clicks Preview, and checks the resulting text. Toggle **Move Mac pointer** to move the pointer to the matched controls while Rova is in front. The browser runs in a separate nonpersistent WebKit session. Its automation handles uniquely matched CSS selectors in the top-level page, and it keeps top-level navigation on the reviewed origin. Pages that need an existing Chrome login, cross-origin redirects, or browser-specific trusted input may require manual testing.

The CLI launcher finds the installed binaries in common locations, including the Codex CLI bundled with ChatGPT. It uses Codex workspace-write with on-request approval and Claude Code's default permission mode. The CLI handles sign-in and project trust in Terminal. Its provider may receive project context and apply usage charges under your account. Stop the CLI from Terminal. Rova only starts the handoff after the local review button is pressed.

[Codex CLI reference](https://developers.openai.com/codex/cli/reference) · [Claude Code CLI reference](https://code.claude.com/docs/en/cli-reference)

## Hands-free wake word

From the Rova menu bar icon, choose **Listen for “Hey Rova”** and allow microphone access if macOS asks. Rova remembers this choice while the app is running and across relaunches. Say **“Hey Rova”** or **“Rova”** at the start of an utterance. Say the whole request at once or start speaking immediately after the wake word. Rova keeps the session open for follow-up requests. Say **Close** or **Stop listening** to return to wake-word standby. After two idle minutes, Rova asks whether to keep listening. Rova submits the captured request through the same flow as Send. Spoken Google searches open directly in Chrome. Cloud requests and automation retain their review steps. Enable **Read replies aloud** in **Settings → Models & Voice** for spoken answers.

Wake recognition runs locally with the installed Whisper model. Rova keeps a short audio buffer in memory, decodes speech after a pause, and removes the temporary audio used by Whisper. It pauses during manual dictation, reply generation, playback, and when a draft or attachment is waiting. Use **Stop Listening for “Hey Rova”** or **Stop Activity** to release the microphone.

## Local agent: plans, skills and task queue

A local request is first planned into steps. Rova detects whether a task is quick or complex:

- **Quick plan:** simple, direct requests ("open Notes", "play Believer on YouTube") use rule-based classification and execute immediately — no model call, no overthinking.
- **Extended plan:** complex, multi-part or research-heavy requests ("research the best laptops under 50k, compare on Amazon and Flipkart, summarise") get model-planned decomposition with up to 10 sub-steps, verification after each step, and a summary if anything fails.

Built-in skills handle common tasks without clicking: YouTube playback in Chrome, store prices from Amazon (.in, .com, .co.uk) and Flipkart, web answers with sources, Google searches, apps, 30+ known sites, timers, coding and writing. Anything else goes to the step-by-step computer agent. Tamil-English phrasing ("youtube la believer song podu") is recognised by rules.

**Chromium browser.** The agent has a `browse` tool that loads any page in a full Chromium browser with ad and tracker blocking (30+ ad networks blocked). It returns page text, links and form fields directly, and is faster and more reliable than opening Chrome via AppleScript. The existing `web_read` and store-price tools continue to work alongside it.

**Models.** *Settings → Agent* picks the planning model and the coding model, or leaves them on Automatic, which takes the best installed model (for example `qwen3:4b-instruct` for planning and `qwen2.5-coder:3b` for code). If Rova's server uses a different folder from the Ollama app, *Settings → Models* offers to add the Ollama app's models without copying them (APFS clones).

**Suggested for this Mac.** *Settings → Models* shows this Mac's chip, GPU cores, GPU memory budget and free disk, then suggests models by job (agent, coding, vision, reasoning, Tamil), each marked *Runs well*, *Tight fit* or *Too large*, with Download (or *Download anyway* for models that will run slowly). Suggestions scale from 8 GB to 64+ GB Macs, and bigger Macs also get a longer context window. The Primary model picker lists every downloaded model, and screenshots and image questions use whichever image model is installed.

## Everyday helpers

*Settings → Everyday* holds the options for all of these.

| Say or do | What happens |
|---|---|
| "Morning briefing" (or a daily time in Settings) | Weather for your city, today's calendar and reminders, Rova's jobs for the day, headlines on your topics, and optionally the top of Gmail |
| "What's on my calendar tomorrow?" · "Add a meeting called design review on Friday at 3pm" | Reads and adds Calendar events |
| "Remind me to call amma at 6:30 pm" | Adds it to Apple Reminders, which alerts on this Mac and, through iCloud, on your iPhone. Reminders made on the iPhone show in the briefing |
| "Tell me when AirPods Pro drop below 20k on Flipkart" · "Tell me when example.com changes" | Checks every few hours and notifies once the price is below the target or the page changes |
| Copy text, then "translate this to Tamil", "summarise this", "fix this code", "explain this", "reply to this" | Works on the clipboard and copies translations and fixes back. Recent copied text is kept in memory only |
| ⌥⇧Space, or "what's on my screen?" / "explain this error" | Reads the window you were looking at and explains it |
| Attach a PDF, Word or text file (paperclip), or "summarise ~/Documents/report.pdf" | Answers from the most relevant passages and names the file |
| Choose a project folder, then "run the tests" or "fix the failing test" | Commands run in that folder; Rova detects the test and build commands |
| "Clean up my downloads" · "Undo the clean-up" | Sorts files older than 14 days (adjustable) into "Sorted by Rova" by type after one approval. Nothing is deleted |
| "Weekly summary" | What Rova did over seven days, by day and by kind |
| "Save that as a skill" | Keeps the last request as a skill. Rova offers this after you ask for something similar three times |
| "Resume" | Continues a multi-step task that stopped when Rova quit, from the last finished step |
| Select text or a file in any app → Services → **Ask Rova** | Opens Rova with it ready to ask about |

Short questions use a small installed model for speed; plans use the larger one. The desktop pet celebrates finished tasks, looks worried after an error, and dozes when Rova has been idle for five minutes. On first launch a short setup recommends models for this Mac, asks for permissions, and runs a test.

**Several agents on one request.** Independent lookups in a plan (web answers and store prices) run side by side as separate sub-agents: two at once on 16 GB Macs, four on 32 GB and up, one after another on 8 GB. After a multi-step request a reviewer checks the result against what you asked. If a part was missed it runs one more step, and it keeps a short lesson in `memory/lessons.md` that later requests can use.

**News.** "Latest news about …" reads recent dated headlines from Google News and answers with sources, instead of guessing from general search results.

**If a reply is declined.** When a chat or coding answer only declines an ordinary request, Rova asks a second installed model (*Settings → Agent → If a reply is declined*). Automatic uses an installed Dolphin model.

**Connected services (MCP).** *Settings → Agent → MCP servers* opens `mcp.json`, which uses the common `mcpServers` format (`command`, `args`, `env`). The agent lists the servers' tools and calls them. Each call asks first unless the tool is listed in that server's `autoApprove`.

**Bigger models, longer plans.** 7B and larger models get more actions per step. Long tool results are saved to a file the agent can read in parts, so small models keep a short context.

**Files and Terminal.** The agent can read files, list folders, find files with Spotlight, and look at images. Writing or editing a file and running a Terminal command always show Allow or Deny first, and Rova keeps a copy of a file before changing it, so *undo* puts it back. Key, password and cookie stores (such as `~/.ssh` and Keychains) are off limits.

**Memory.** Say "remember that …" and Rova keeps the fact in `~/Library/Application Support/Rova/MEMORY.md`. Finished requests are logged by day in `memory/`. Today's and yesterday's notes are given to the local agent, so follow-up questions work. Passwords and codes are never stored. *Settings → Agent → Saved memory* opens the file.

**Your own skills.** Add a folder in `~/Library/Application Support/Rova/skills/` with a `SKILL.md` file. The file starts with `name` and `description` lines between `---` markers, followed by the steps. When a request matches a skill, Rova follows its steps. *Settings → Agent → Skills folder* opens the folder and adds an example skill.

**Reminders and schedules.** "Remind me to stretch in 30 minutes", "remind me at 6:30 pm to call amma", "every day at 8am, summarise the news" or "check the price of airpods on amazon every 6 hours". Reminders show a notification. Scheduled requests run through the normal agent while Rova is open. *Settings → Agent* lists them, with a button to remove each one. The agent can also add items to the Reminders app.

**Mac controls.** Volume, mute, dark or light mode, battery, Wi-Fi, disk space, lock screen, the current date and time, reading text aloud, and asking you a question in a dialog when something is unclear.

**Claude stays opt-in.** Local mode never suggests Claude unless *Suggest Claude when the local agent gets stuck* is on.

**Passwords and credentials.** Rova never sees passwords. When a password, OTP or card field is detected, a native macOS popup asks you to type it. Rova fills the value directly from the popup into the field — it never touches a model, a log or saved history. If you cancel the popup, Rova skips that step and continues. Secrets in the request text are still replaced with •••• before reaching any model.

**Task queue.** The chat header's list button opens a queue: prompts run one after another through the normal chat path. Each can have a "done when" check that the local model verifies; a failed check is retried up to three times with feedback. The queue can repeat with a wait between rounds, for a set number of rounds or until **Stop**.

Run `./scripts/test-planner.sh` for the planner and password checks.

## Local and Claude agents

The chat header switches between **Local** and **Claude**. Local is the default and uses the downloaded Qwen3 model through Ollama. Claude uses your optional Claude Code sign-in. Both use Rova's own Mac and browser tools, show actions in the chat, and use the same macOS permission grants. Choose **Primary · local** to use your configured primary model for a local task.

In **Rova → Settings → Agent**, grant **Accessibility** for clicks and typing and **Screen Recording** for screenshots and OCR. Choose **Connect Chrome** to request Automation access and test Chrome scripting. Enable *View → Developer → Allow JavaScript from Apple Events* in Chrome for direct page scripting. The Chrome accessibility tree is also available for visible page content and controls. **Re-check setup** checks permissions and Claude sign-in. Run `claude auth login` only if you choose Claude. Mail and Messages ask for Automation access on first use.

Desktop and signed-in website actions use your current Chrome session. Local public research uses an isolated Playwright session and can check results in Chrome if it needs another search. Try `Look up what Playwright browser contexts isolate`. Rova refines the query, checks public sources, and shows links to the evidence it found. If it cannot verify an answer, **Retry with Claude** sends the original request to Claude when you select it.

The Playwright worker uses your installed Chrome and Node.js 20 or newer. The build downloads the pinned Playwright package on first setup. Local tool results stay on this Mac and tool turns are excluded from saved chat history. Public queries go to the search provider. Claude receives the page or app content it reads for a task. Local can take a screenshot and use the installed vision model to describe it.

`rovactl` is the Rova binary run as `Rova tool <name> …`. Rova installs a `rovactl` shim in `~/Library/Application Support/Rova/agent/bin`. Run `rovactl help` for the full list:

| Area | Tools |
| --- | --- |
| See | `screenshot`, `screen`, `ocr`, `ui --app "Name"` (Accessibility tree), `apps`, `frontmost` |
| Pointer and keys | `move`, `click`, `click_text`, `press`, `drag`, `scroll`, `type`, `paste`, `key` |
| Apps and web | `open_app`, `open_url`, `search`, `web_search`, `web_read`, `browser_tabs`, `browser_url`, `browser_text`, `browser_js`, `browser_click`, `browser_fill`, `clipboard_*`, `wait` |
| Communicate | `mail_draft`, `mail_send`, `whatsapp_send`, `imessage_send`, `notify` |
| Safety | `confirm`, `applescript` |

**Safety.** Anything that sends mail or messages, and every `applescript` call, shows a native Allow/Deny dialog. The agent is told to use `confirm` before purchases, deletions or posts. It must not enter passwords, payment details or CAPTCHAs, and it treats on-screen text as data, not instructions. **Stop** ends Claude and makes `rovactl` refuse further actions. Claude Code is limited to `Bash(rovactl:*)`, `Read`, `WebSearch` and `WebFetch`. Screenshots stay in `~/Library/Application Support/Rova/agent/shots`, and only the 20 newest are kept. Claude receives screenshots and page text you ask it to read, and your Claude account usage applies.

**Global hotkey:** press ⌥Space in any app to open Rova.

The screenshot covers the main display only. Pixel positions equal click coordinates.

## Rova for iPhone

Open `../iOS/Rova-iOS.xcodeproj` in Xcode and select the **Rova-iOS** scheme. In **Signing & Capabilities**, choose your Apple developer team. Select your iPhone as the run destination and press Run. The target requires iOS 26 or later.

- **On iPhone** streams English replies from the system’s on-device Foundation Models. It supports on-device English dictation, photo text extraction, and spoken replies. Apple Intelligence must be available for local chat. Back returns to the workspace picker.
- **Computer Connection** works with the companion build of Mac Rova. Build it with `./scripts/build.sh`, quit any running copy of Rova, and open `build/Rova.app`. On the Mac, choose **Rova → Computer Connection → Start Sharing**. Copy the pairing code to your iPhone using a trusted channel. On the iPhone, choose **Computer Connection**, select the discovered Mac, paste the code, and connect. Both devices should be on the same local network. Allow Local Network access when the OS asks.
- **Tasks and Activity** shows Mac chat, public web search, and app requests and supports per-task cancellation. The queue runs one Mac chat and up to two independent searches at a time. A repeated submission with the same request ID reuses the original task. Stop Sharing or wait for the one-hour session to end to invalidate its code and clear the session queue.

- **Tools and Automation** lets the iPhone request a supported Mac app. On the Mac, review the exact app in **Computer Connection**, then select **Open** or **Decline**.
- **See My Mac** shows a single window snapshot. On the Mac, select **Share Window Snapshot** and pick a window in the system picker. On the phone, tap **Refresh Snapshot**. Clear the snapshot on the Mac to prevent new fetches. The phone clears its displayed copy when it leaves the screen or goes to the background.

Both devices need the phase-two build for this version of Computer Connection. The bridge uses a certificate fingerprint and a random session secret, both contained in the pairing code. Anyone who has the code can access that session. The Mac creates a new certificate and code each time sharing starts. The bridge uses a session queue and a text pairing code. The downloadable iPhone model, persistent pairing, live screen streaming, broader workflows, and automatic task decomposition remain in the [architecture guide](Plans/NOVA-Architecture.html).

To compile the iPhone target without signing:

```sh
xcodebuild -project ../iOS/Rova-iOS.xcodeproj -scheme Rova-iOS -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build/iphone CODE_SIGNING_ALLOWED=NO build
```
