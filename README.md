<div align="center">
  <img src="docs/images/icon.png" alt="Rova icon" width="150" />

  # ✨ Rova

  ### A local-first personal agent for Mac and iPhone, with a desktop pet
  *Plans like an agent. Runs on your own machine. Asks before it acts.*

[![Platform](https://img.shields.io/badge/Platform-macOS%2013%2B%20%7C%20iOS%2026%2B-black.svg)](#-setup--development-guide)
[![Swift](https://img.shields.io/badge/Swift-6%20toolchain-orange.svg)](https://swift.org)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-blue.svg)](#-uiux-design-system)
[![Models](https://img.shields.io/badge/Models-Ollama%20%7C%20Apple%20Foundation-green.svg)](#️-models-hardware--adaptivity)
[![Agent](https://img.shields.io/badge/Agent-Planner%20%2B%20Sub--agents%20%2B%20MCP-purple.svg)](#-agent-engine)
[![Privacy](https://img.shields.io/badge/Privacy-Local--first-red.svg)](#-security-privacy--approval-model)
[![Version](https://img.shields.io/badge/Version-0.2.0-yellow.svg)](#)

<img src="docs/images/pets.png" width="560" alt="Ember the sunset cat and Pip the cloud dragon">

**Mac:** working beta · **iPhone:** beta · [Full status](docs/STATUS.md) · [Android and Windows](https://github.com/Gokulakrishnan610/MyPet-Cross)


</div>

> **🏷️ Formerly NOVA.** This project was called **NOVA** until December 2026. Several other apps and AI assistants already use that name, so it was renamed **Rova**, from *rover*: the explorer that goes out and does the work for you. Commits before the rename, and the plan documents in [`docs/plans`](docs/plans), still say NOVA. They are the same project.
>
> **Coming from a NOVA build?** On the first launch, Rova moves your settings, data folder and saved API keys over by itself. macOS treats Rova as a new app, so grant Microphone, Screen Recording and Accessibility once more, and delete the old `NOVA.app`. On iPhone, Rova installs as a new app beside the old one. The wake word is now **“Hey Rova”**.

---

## 📖 Table of Contents

1. [🌟 Executive Summary](#-executive-summary)
2. [🎯 Core Capabilities](#-core-capabilities)
3. [🏗 System Architecture](#-system-architecture)
   - [3.1 Layered Architecture](#31-layered-architecture)
   - [3.2 Process Model](#32-process-model)
   - [3.3 Request Lifecycle](#33-request-lifecycle)
   - [3.4 Concurrency Model](#34-concurrency-model)
4. [🧠 Agent Engine](#-agent-engine)
   - [4.1 Quick and Extended Planning](#41-quick-and-extended-planning)
   - [4.2 Step Types](#42-step-types)
   - [4.3 Runner: Sub-agents, Reviewer and Resume](#43-runner-sub-agents-reviewer-and-resume)
   - [4.4 The Computer Agent Loop](#44-the-computer-agent-loop)
   - [4.5 Declined-Reply Retry](#45-declined-reply-retry)
5. [🧰 Tool Layer](#-tool-layer)
6. [⚙️ Models, Hardware & Adaptivity](#️-models-hardware--adaptivity)
7. [☀️ Everyday Helpers](#️-everyday-helpers)
8. [🗂 Memory, Skills & MCP](#-memory-skills--mcp)
9. [🌐 Web, Browser & News](#-web-browser--news)
10. [🎙 Voice](#-voice)
11. [📱 iPhone App & RovaLink](#-iphone-app--rovalink)
12. [🔐 Security, Privacy & Approval Model](#-security-privacy--approval-model)
13. [📈 Key Interaction Flows](#-key-interaction-flows)
14. [🎨 UI/UX Design System](#-uiux-design-system)
15. [📊 Performance & Measurements](#-performance--measurements)
16. [🛠 Setup & Development Guide](#-setup--development-guide)
17. [🧩 File-by-File Reference](#-file-by-file-reference)
18. [⚠️ Known Limitations](#️-known-limitations)
19. [🗺 Roadmap](#-roadmap)
20. [📚 Built With](#-built-with)
21. [📄 License](#-license)

---

## 🌟 Executive Summary

**Rova** is a personal assistant that lives in the Mac menu bar with an animated companion (Ember the sunset cat or Pip the cloud dragon). It turns a plain request such as *"look up the latest Chennai metro news, check the price of AirPods Pro on Amazon, and remind me to call amma at 6:30 pm"* into a plan, runs each step with the most reliable tool for the job, checks the result, and reports back. The models run on your own Mac, through Ollama or Apple's built-in Foundation Model. No cloud account is needed.

Rova is built on three pillars:

- **Local-first intelligence.** Planning, chat, coding, vision and speech run on the Mac. Rova reads the Mac's GPU memory budget and picks models that fit, from 8 GB laptops up to 64 GB workstations. Claude, Groq and OpenRouter are optional and stay off unless you choose them.
- **A real agent, not a chat box.** A planner splits work into steps. Built-in skills handle common jobs instantly. Independent lookups run as parallel sub-agents. A step-by-step computer agent operates any app, and a reviewer checks the result and keeps short lessons for next time. Files, Terminal, MCP servers, memory, schedules and your own skills are all available to it.
- **Human in control.** Anything that sends, deletes, buys, runs a command or changes a file shows an Allow/Deny dialog first. Rova never sees your passwords: a secure macOS popup lets you type them, and Rova fills the field without reading the value.

The iPhone app runs on its own with Apple's on-device model, and doubles as a remote for the Mac over an end-to-end encrypted, certificate-pinned local link called **RovaLink**.

<p align="center"><img src="docs/images/mac-chat.png" width="420" alt="Rova planning one request into three steps: Chennai metro news, AirPods Pro price on Amazon, and a reminder"><br>
<sub>One request, three steps: news headlines, an Amazon price check and a reminder that syncs to the iPhone.</sub></p>

> **Version:** 0.2.0 · **Codebase:** about 12,400 lines of Swift for the Mac and shared code, about 1,900 for iPhone, plus a 320-line Playwright worker.

---

## 🎯 Core Capabilities

| Capability | How it works | Scope |
|---|---|---|
| Request planning | Rule classifier, plus a local model for complex requests | Quick plans in 0 model calls; extended plans up to 10 steps |
| Parallel sub-agents | Independent lookups run concurrently | 1 at a time on 8 GB, 2 on 16 GB, 4 on 32 GB+ |
| Reviewer and lessons | One structured model call after multi-step work | Fills one missed part; saves reusable tips |
| Computer use | Accessibility tree, Vision OCR, CGEvent input | Any Mac app, with a visible agent cursor |
| Browser | Full Chromium through Playwright, ad and tracker blocking | 30+ ad networks blocked; store-price reader |
| Files and Terminal | Read, list, Spotlight search, write, edit, zsh | Writes and commands need approval; undo supported |
| MCP client | JSON-RPC over stdio, standard `mcpServers` config | Any MCP server; six one-click presets |
| Memory | `MEMORY.md` facts plus daily logs | Local only; secrets refused |
| User skills | Folders with a `SKILL.md` file | Matched to requests automatically |
| Schedules and alerts | Reminders, repeating requests, price and page watches | Checked every 15 seconds while Rova runs |
| Calendar and Reminders | EventKit | Reminders sync to iPhone through iCloud |
| Everyday helpers | Briefing, clipboard actions, screen help, documents, clean-up | See [section 7](#️-everyday-helpers) |
| Voice | whisper.cpp dictation, "Hey Rova" sessions, spoken replies | English and Tamil |
| Credentials | Secure popup, values never reach a model | Passwords, one-time codes, card numbers |
| Phone link | TLS 1.3, pinned certificate, 256-bit secret | Same Wi-Fi; one-hour sessions |

---

## 🏗 System Architecture

Rova is a single native macOS app (AppKit shell, SwiftUI views) that owns a private Ollama server and starts helper processes only when it needs them. The agent is split into a **planner**, a **runner** and a **tool layer**, so each piece can be tested on its own and swapped without touching the others.

```mermaid
graph TD
    subgraph UI [UI Layer: SwiftUI + AppKit]
        Chat[Chat window]
        Settings[Settings: Agent · Everyday · Pet · Models · About]
        Queue[Task queue]
        Pet[Desktop pet]
        Setup[First-run setup]
    end

    subgraph Core [Assistant core]
        Assistant[Assistant: state, routing, scheduler]
        Planner[TaskPlanner: quick / extended]
        Runner[TaskRunner: steps, sub-agents, reviewer, resume]
        Agent[LocalAgent: computer-use loop]
    end

    subgraph Tools [Tool layer]
        Input[Screen, OCR, Accessibility, input]
        Power[Files, Terminal, memory, skills, schedules, Mac controls]
        Everyday[Briefing, calendar, watches, clipboard, documents]
        MCP[MCP client]
        Web[Web research and news]
    end

    subgraph Runtime [Local runtimes]
        Ollama[(Ollama on 127.0.0.1:11435)]
        Apple[Apple Foundation Model]
        Chromium[Playwright Chromium worker]
        Whisper[whisper.cpp]
        Servers[MCP server processes]
    end

    Phone[iPhone app] <-->|RovaLink: TLS 1.3, pinned| Assistant
    Chat --> Assistant
    Settings --> Assistant
    Queue --> Assistant
    Assistant --> Planner --> Runner
    Runner --> Agent
    Runner --> Everyday
    Runner --> Web
    Agent --> Input
    Agent --> Power
    Agent --> MCP
    Runner --> Ollama
    Agent --> Ollama
    Assistant --> Apple
    Web --> Chromium
    Assistant --> Whisper
    MCP --> Servers
```

### 3.1 Layered Architecture

| Layer | Components and responsibilities |
|---|---|
| **UI** | `ChatView`, `SettingsView`, `EverydaySettingsView`, `FirstRunView`, `TaskQueueView`, `DesktopPet`, `AutomationView` |
| **Assistant core** | `Assistant` (state, model choice, voice, scheduler, phone jobs), `TaskQueue` |
| **Planning** | `TaskPlanner` (split, classify, model plans), `Credentials` (secret detection and redaction) |
| **Execution** | `TaskRunner` (step dispatch, parallel batches, reviewer, resume), `LocalAgent` (decision loop) |
| **Tools** | `RovaTools` (`Tools.swift`, `PowerTools.swift`), `ToolInput`, `Everyday`, `MCPClient`, `WebResearch`, `YouTubePlayback`, `GmailInbox` |
| **Models** | `ModelClient`, `ModelManager`, `MacHardware`, `AppleModel`, `LocalRuntime` |
| **Devices** | `MacCompanion` (RovaLink server), `Voice`, `WakeListener`, `Hotkey`, `AgentCursor` |
| **OS** | Accessibility, Vision, ScreenCaptureKit, EventKit, PDFKit, Metal, Network, Carbon hot keys |

### 3.2 Process Model

| Process | Started by | Lifetime | Purpose |
|---|---|---|---|
| `Rova` | You | Always | UI, agent, scheduler, RovaLink server |
| `ollama serve` (port 11435) | Rova | While Rova runs | Local models; Rova's own folder, separate from the Ollama app |
| `node worker.cjs` | Web steps | One request | Headless Chromium for search, reading, browsing and store prices |
| `whisper-cli` | Dictation, wake word | One clip | Speech to text on device |
| MCP servers | First MCP call | Until Rova quits | Third-party tools over stdio |
| `zsh -lc` | `shell` tool | One command, max 120 s | Terminal commands after approval |
| `osascript` | Approvals, Chrome, Reminders | One call | Native Allow/Deny dialogs and app scripting |

### 3.3 Request Lifecycle

```
You type or say a request
    │
    └── Assistant.runAgent
            │  secrets redacted · memory digest + recent chat attached
            ▼
        TaskPlanner.plan
            │  quick: rules only · extended: local model, up to 10 steps
            ▼
        TaskRunner.run ──────────────── progress saved to unfinished.json
            │
            ├── built-in skill (YouTube, prices, calendar, briefing, …)
            ├── parallel sub-agents for independent lookups
            ├── LocalAgent loop for app and file work ──► tools ──► approvals
            │
            ├── reviewer: complete? missing part? lesson?
            └── daily log, repeated-request counter, pet reaction, spoken reply
```

### 3.4 Concurrency Model

- **Main actor.** UI state, the planner, the runner and the agent loop run on the main actor, so state changes are ordered and safe.
- **Tool workers.** Every tool call runs in a detached task, so slow work (OCR, shell, AppleScript, MCP) never blocks the UI. Native dialogs are hopped back to the main thread.
- **Parallel batches.** Independent steps run in a task group, capped by installed memory.
- **Cancellation.** **Stop** cancels the task tree and writes a `STOP` marker that tool workers check between actions. A marker older than ten minutes is treated as stale and removed.
- **Scheduler.** A 15-second timer takes due jobs atomically from `schedules.json`, so a job never runs twice.

---

## 🧠 Agent Engine

### 4.1 Quick and Extended Planning

`TaskPlanner.detectMode` chooses the depth:

| Mode | Chosen when | What happens |
|---|---|---|
| **Quick** | Short, single-purpose requests | Rules classify each part. No model call, so the first action starts in milliseconds |
| **Extended** | 3 or more parts, more than 30 words, or words like research, compare, design, build, 3D | The local model plans up to 10 steps with research, comparison and build patterns |

Requests are split on joining phrases ("and then", "after that", "; ", or "and" followed by a new action verb), so *"play believer, then open notes. next search tamil calendar"* becomes three steps. Tamil-English phrasing such as *"youtube la believer song podu"* and *"amazon la boat airdopes rate sollu"* is understood by the rules.

### 4.2 Step Types

| Step | Examples | Runs on |
|---|---|---|
| `youtube` | "play believer on youtube" | Chrome, first real result |
| `shop` | "price of airpods pro on amazon", "compare iphone 16" | Playwright store reader |
| `webAnswer` | "look up the latest news about …" | News headlines or verified web sources |
| `google` · `openApp` · `openURL` | "search swiftui", "open notes", "open github.com/…" | Chrome or the app |
| `timer` · `reminder` · `schedule` | "remind me to stretch in 30 minutes", "every day at 8am, …" | Scheduler, Apple Reminders |
| `coding` · `chat` | "write a python function …", "what is …?" | Coding or chat model |
| `system` | "volume 40", "dark mode", "battery", "lock the screen", "what time is it" | macOS |
| `remember` | "remember that my editor is VS Code" | `MEMORY.md` |
| `briefing` · `calendar` · `calendarAdd` | "morning briefing", "add a meeting on friday at 3pm" | EventKit, Open-Meteo, news |
| `watch` | "tell me when … drops below 20k" | Scheduler with stored last value |
| `clipboard` · `screen` · `document` | "translate this to tamil", "what's on my screen?", "summarise ~/report.pdf" | Clipboard, Vision OCR, PDFKit |
| `cleanup` · `undoCleanup` · `weekly` | "clean up my downloads" | File moves with a manifest |
| `saveSkill` · `resume` | "save that as a skill", "resume" | Skills folder, saved run state |
| `computer` | anything else that needs apps, files or Terminal | `LocalAgent` loop |

When a request matches one of your own skills, the planner hands the skill's steps straight to the agent.

### 4.3 Runner: Sub-agents, Reviewer and Resume

- **Sub-agents.** Consecutive independent steps (web answers and store prices) run side by side, each with its own browser. On an 8 GB Mac they run one at a time, because two Chrome instances made store pages time out.
- **Reviewer.** After a multi-step request, one structured call returns `{complete, missing, lesson}`. If nothing failed and a part was missed, one extra step runs. Lessons go to `memory/lessons.md` and the newest few join later prompts.
- **Failure handling.** In multi-step plans a failed step is reported and the plan continues. Extended plans with failures end with a short summary of what worked.
- **Resume.** After each step the plan, finished steps and partial answer are written to `agent/unfinished.json`. If Rova quits or crashes, the next launch says so, and "resume" continues from the next unfinished step.
- **Learning from use.** Requests are normalised and counted. On the third similar success Rova suggests "save that as a skill", which writes a `SKILL.md` with the steps that worked.

### 4.4 The Computer Agent Loop

`LocalAgent` asks the model for exactly one JSON decision per turn, constrained by a JSON schema:

```json
{"tool": "read_file", "args": ["~/Projects/app/README.md"]}
{"tool": "reply", "args": [], "answer": "The project builds with swift build."}
```

| Mechanism | Detail |
|---|---|
| Action budget | 16 actions for models under 7B, 24 for 7–13B, 30 for larger |
| Repeat guard | Writes and messages may run once; reads up to three times. Repeated reads force a final answer from what was already seen |
| Large results | Results over 1,700 characters are saved to `agent/outputs/` and the model gets a short preview plus the path |
| Context | Saved facts, today's and yesterday's log, lessons, your skills, MCP tools and the project folder are added to the instructions |
| Images | Screenshots and `view_image` use any installed vision model, or fall back to OCR |
| Prompt injection | Page text, files and tool results are labelled untrusted data |

### 4.5 Declined-Reply Retry

If a chat or coding answer only declines an ordinary request ("I'm sorry, but I can't…", or "I understand… however, I must…"), Rova asks a second installed model with a direct-answer instruction and the request alone. *Settings → Agent → If a reply is declined* chooses the model; Automatic uses an installed Dolphin model (`dolphin-phi:2.7b` or `dolphin3:8b`).

---

## 🧰 Tool Layer

Every tool is also available from the command line: `Rova.app/Contents/MacOS/Rova tool <name> [args]` prints JSON.

| Group | Tools | Approval |
|---|---|---|
| Observe | `screenshot`, `screen`, `ocr`, `ui`, `apps`, `frontmost` | — |
| Input | `move`, `click`, `click_text`, `press`, `drag`, `scroll`, `type`, `key`, `paste` | Allow/Deny in the target app |
| Apps and web | `open_app`, `open_url`, `search`, `web_search`, `web_read`, `browse` | — |
| Chrome and Safari | `browser_tabs`, `browser_url`, `browser_text`, `browser_js`, `browser_click`, `browser_fill` | Allow/Deny for page actions |
| Messages | `mail_draft`, `mail_send`, `whatsapp_send`, `imessage_send`, `notify` | Sending always asks |
| Files and Terminal | `read_file`, `list_dir`, `find_files`, `view_image`, `write_file`, `edit_file`, `undo_edit`, `shell` | Writes, edits, undo and commands ask |
| Documents and project | `doc_search`, `project_info` | — |
| Memory and skills | `remember`, `recall`, `forget`, `skill` | — |
| Time | `schedule`, `remind`, `schedules`, `unschedule`, `reminder_add`, `calendar`, `calendar_add`, `now`, `weather` | — |
| Mac | `system` (volume, mute, dark/light, battery, Wi-Fi, disk, lock, display sleep), `say`, `ask` | Lock asks |
| MCP | `mcp_tools`, `mcp "server.tool" {json}` | Each call asks unless pre-approved |
| Safety | `confirm`, `applescript` | AppleScript always asks |

File tools refuse key, password and cookie stores (`~/.ssh`, Keychains, `~/.gnupg`, browser login data).

---

## ⚙️ Models, Hardware & Adaptivity

Rova reads the chip, GPU cores and **Metal's `recommendedMaxWorkingSetSize`**, which is the memory macOS lets the GPU use (about 5.3 GB on an 8 GB M2), rather than total RAM.

```
needed = model size × 1.15 + 550 MB        (weights + context + runtime)
needed / GPU budget  < 0.60  → Runs well
                     < 0.95  → Tight fit
                     ≥ 0.95  → Too large  (Download anyway: runs partly on the CPU)
```

| Adapts to | 8 GB | 16 GB | 32 GB+ |
|---|---|---|---|
| Context window | 2,048 tokens | 4,096 | 8,192 |
| Reply length | 512 tokens | 1,024 | 1,024 |
| Decision context | 4,096 | 8,192 | 16,384 |
| Parallel sub-agents | 1 | 2 | 4 |

**Suggested models** (Settings → Models, each marked for this Mac with size and a Download button):

| Job | Suggestions |
|---|---|
| Agent and everyday | `qwen3:4b-instruct`, `qwen2.5:3b`, `llama3.2:3b`, `phi4-mini`, `dolphin-phi:2.7b`, `qwen2.5:7b`, `dolphin3:8b`, `llama3.3:70b` |
| Coding | `qwen2.5-coder` 1.5B, 3B, 7B, 14B, 32B |
| Screen and images | `qwen2.5vl:3b`, `gemma3:4b`, `moondream:1.8b`, `llava:7b` |
| Reasoning | `deepseek-r1` 1.5B, 7B, 14B, `qwen3:4b` |
| Tamil | `gemma3:1b-it-qat`, `gemma3:4b-it-qat` |

**Automatic choice.** Planning uses the strongest installed agent model, coding uses the best coder (falling back to the planner), and short single questions use a small fast model such as `qwen2.5:3b`. Every picker lists all downloaded models, and models from the Ollama app's own folder can be added without extra space (APFS clones).

---

## ☀️ Everyday Helpers

*Settings → Everyday* holds the options.

| Feature | Say or do | Design notes |
|---|---|---|
| **Morning briefing** | "morning briefing", "good morning", or a daily time | Weather (Open-Meteo), today's events and reminders due, Rova's jobs today, three headlines per topic, optional Gmail |
| **Calendar** | "what's on my calendar tomorrow?", "add a meeting called design review on friday at 3pm" | EventKit; understands "in 2 hours", "at 6pm", "tomorrow at 9am", weekdays |
| **Reminders** | "remind me to call amma at 6:30 pm" | Saved to Apple Reminders, so it alerts on the Mac and the iPhone; iPhone reminders show in the briefing |
| **Watch and alert** | "tell me when airpods pro drop below 20k on flipkart", "tell me when example.com changes" | Prices: lowest non-sponsored result, stops after the alert. Pages: changes over 2% in text length, to ignore tiny churn |
| **Clipboard actions** | Copy, then "translate this to tamil", "summarise this", "fix this code", "reply to this" | History of 25 items kept in memory only; concealed and secret-looking text skipped; results copied back |
| **Screen help** | ⌥⇧Space, "what's on my screen?", "explain this error" | Captures only the front non-Rova window, reads it with Vision, uses the coding model for errors |
| **Documents** | Paperclip a PDF, Word or text file, or "summarise ~/Documents/report.pdf" | PDFKit and `textutil`; 1,500-character chunks with 300 overlap, ranked by term matches, answers cite the file |
| **Project mode** | Pick a folder, then "run the tests", "fix the failing test" | Commands run there; detects Swift, npm/pnpm/yarn/bun, Cargo, Go, pytest, Gradle, Make and `scripts/test*.sh` |
| **Downloads clean-up** | "clean up my downloads", "undo the clean-up" | Files older than 14 days (adjustable) sorted into nine type folders after one approval; manifest for undo; nothing deleted |
| **Weekly summary** | "weekly summary" | Requests by day and kind from the daily logs |
| **Services menu** | Select text or a file → Services → Ask Rova | Text is quoted into the chat; files become attachments |
| **Pet moods** | — | Celebrates finished tasks, worried for 8 s after an error, dozes after 5 idle minutes |

---

## 🗂 Memory, Skills & MCP

Everything Rova keeps lives in one folder, readable only by you:

```
~/Library/Application Support/Rova/
├── MEMORY.md                 facts you asked Rova to remember
├── memory/
│   ├── 2026-12-06.md         one line per finished request
│   ├── lessons.md            reviewer tips
│   └── patterns.json         repeated-request counts
├── skills/<name>/SKILL.md    your skills
├── schedules.json            reminders, repeating tasks, watches
├── mcp.json                  MCP servers (0600)
├── snapshots/                file copies for undo
├── agent/
│   ├── unfinished.json       plan in progress, for resume
│   └── outputs/              large tool results
└── history.json              chat history (results that read apps are not saved)
```

**SKILL.md format:**

```markdown
---
name: daily-standup
description: Write my daily standup from today's git commits
---
1. Ask which project folder to use if it is not known (use recall first).
2. Run: git -C <folder> log --since=yesterday --oneline
3. Write three short lines: Yesterday, Today, Blockers.
```

**mcp.json** uses the same `mcpServers` format as other MCP apps:

```json
{
  "mcpServers": {
    "github": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-github"],
      "env": { "GITHUB_PERSONAL_ACCESS_TOKEN": "…" },
      "autoApprove": ["search_repositories"]
    }
  }
}
```

One-click presets in *Settings → Agent*: GitHub, Notion, Documents folder, Web fetch, Brave Search and a local knowledge graph. The client speaks JSON-RPC 2.0 over stdio (`initialize`, `tools/list`, `tools/call`), adds Homebrew paths so `npx` and `uvx` are found, and tolerates loosely formatted calls from small models (`"server.tool" {json}`, `"server" "tool" {json}` or `a=1 b=2`).

---

## 🌐 Web, Browser & News

The Playwright worker (`Browser/worker.cjs`) uses an installed Chrome in headless mode with the sandbox on:

| Operation | Use |
|---|---|
| `search` | Public web results with snippets |
| `read` | Readable text of one page |
| `browse` | Full Chromium with JavaScript: page text, up to 40 links and form fields (password fields flagged) |
| `shop` | Product title, price, rating and sponsored flag from Amazon (.in, .com, .co.uk) and Flipkart |

Ad and tracker hosts (DoubleClick, Google Ads and Analytics, Facebook, Amazon Ads, Criteo, Taboola, Outbrain and more) are blocked at the network level. Reads during a store's re-render are retried. If a store limits visits, Rova opens the results in your own Chrome instead of failing.

**News** questions read dated headlines from Google News RSS for your region (only the search words are sent) and answer in short bullets with sources. Other web answers must quote a source before they are shown as verified.

---

## 🎙 Voice

- **Dictation.** whisper.cpp with a quantised base model, on device, in English or Tamil.
- **"Hey Rova" sessions.** A soft chime (a tap on iPhone) means Rova heard you. After that it keeps listening for follow-ups without the wake word, pauses while it works or speaks, and ends on "stop listening" or after two quiet minutes. The speech engine is steered towards the name, and the ways it tends to write it ("He Rova", "Hey Rover", "Herova", "Here over") all count. Silence is judged against the room's own background level, so a fan or traffic doesn't stop Rova hearing the end of a request.
- **Spoken replies.** Voice requests are answered aloud in English or Tamil.

---

## 📱 iPhone App & RovaLink

| Area | What it does |
|---|---|
| On-device chat | Apple's model, streaming replies, creativity setting and local memory |
| Actions | Alarms and timers (AlarmKit), reminders, calendar events, schedule check |
| Input and output | Dictation, text from photos, read-aloud with a choice of voice, "Hey Rova" |
| History | Kept for 1, 3, 7 or 30 days, forever, or not at all |
| Live Activity | Dynamic Island and Lock Screen status with a Stop button |
| Mac remote | Mac chat, web search, the Mac agent with live steps, live screen, tasks, model management |

**RovaLink** connects the phone to the Mac on the same Wi-Fi:

```mermaid
sequenceDiagram
    participant P as iPhone
    participant M as Mac Rova
    M->>M: Start Sharing: new certificate + 256-bit secret
    M-->>P: QR code (address, certificate fingerprint, secret)
    P->>M: TLS 1.3, trusting only the pinned certificate
    P->>M: Request {operation: submit, action: chat|search|openApp|automate}
    M-->>P: Job state: queued → running → complete
    Note over P,M: Remote control is off until enabled on the Mac, for one session
```

Operations: `status`, `submit`, `cancel`, `snapshot`, `models`, `pullModel`, `cancelModel`, `deleteModel`, `clearJobs`, `removeJob`. A session lasts one hour, and stopping sharing invalidates the code. The protocol is documented in [MyPet-Cross/Protocol](https://github.com/Gokulakrishnan610/MyPet-Cross/blob/main/Protocol/ROVALINK.md) for Android and Windows clients.

---

## 🔐 Security, Privacy & Approval Model

| Concern | Protection |
|---|---|
| Passwords and codes | Detected in requests and replaced with •••• before any model, log or history sees them. When a secure field needs one, a native popup takes it and Rova types it directly |
| Outward actions | Send, publish, delete, buy, run, write and AppleScript always show Allow/Deny with the exact content |
| Prompt injection | Page text, files, tool and MCP results are labelled untrusted; the planner and agent act only on your request |
| Sensitive files | Key, password and cookie stores are blocked for file tools and Spotlight results |
| Memory | Facts, schedules, lessons and skills refuse secrets; clipboard history is never written to disk |
| Network | Local by default. Weather sends only the city; news only the search words; store checks only the product name |
| Phone link | TLS 1.3, certificate pinned from the QR code, 256-bit secret, remote control off by default |
| Cloud | Claude, Groq and OpenRouter receive content only when you pick them; keys live in the Keychain |
| Undo | File writes and edits are snapshotted; clean-ups keep a manifest |

---

## 📈 Key Interaction Flows

### 13.1 A multi-step request

```mermaid
sequenceDiagram
    participant U as You
    participant A as Assistant
    participant P as Planner
    participant R as Runner
    participant W as Web worker
    participant V as Reviewer
    U->>A: "look up chennai metro news and check airpods pro price on amazon"
    A->>P: plan (secrets redacted)
    P-->>A: [webAnswer, shop]
    A->>R: run
    par on 16 GB+ Macs
        R->>W: news headlines
        R->>W: shop amazon.in
    end
    W-->>R: headlines · prices
    R->>V: complete? missing? lesson?
    V-->>R: complete, lesson saved
    R-->>U: answer with sources, pet celebrates
```

### 13.2 Signing in without Rova seeing the password

| Step | Rova | You |
|---|---|---|
| 1 | Agent focuses a password field and calls `type` | — |
| 2 | Detects a secure field and shows a native popup | — |
| 3 | — | Type the password, click **Fill it** |
| 4 | Types the value into the field and wipes it from memory | — |
| 5 | The model only learns "credential filled" and continues | — |

### 13.3 A price watch

`"tell me when airpods pro drop below 20k on flipkart"` → planner `watch` → first check now (stores the lowest price) → job every 6 hours → each check compares with the target → notification and chat message, then the job is removed.

---

## 🎨 UI/UX Design System

| Element | Specification |
|---|---|
| Window | Frosted glass (behind-window vibrancy), dark appearance, rounded composer |
| Accent | Mint for active states, orange for warnings, green for checks, red for Stop |
| Typography | SF Rounded for chat, SF Mono for status lines and model names |
| Agent steps | Live list with icons and states: running, done, failed |
| Pet | Canvas-drawn, 24 fps only while animating; honours Reduce Motion |
| Settings | Five tabs: Agent, Everyday, Pet, Models, About |

**Screens:** chat, settings, task queue (done-when checks, retries, repeat rounds), Automation Studio, Computer Connection, first-run setup (recommended models, permissions, test question).

**Shortcuts:** ⌥Space opens Rova · ⌥⇧Space explains the front window · ⌘Return sends · Services → Ask Rova from any app.

<table>
  <tr>
    <td align="center" width="50%"><img src="docs/images/mac-settings-everyday.png" alt="Everyday settings"><br><sub><b>Everyday:</b> briefing, weather city, news topics, reminders sync</sub></td>
    <td align="center" width="50%"><img src="docs/images/mac-settings-agent.png" alt="Agent settings"><br><sub><b>Agent:</b> planning, coding and retry models, schedules, MCP</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/mac-settings-models.png" alt="Models settings"><br><sub><b>Models:</b> this Mac's GPU budget and suggestions that fit</sub></td>
    <td align="center"><img src="docs/images/mac-setup.png" alt="First-run setup"><br><sub><b>First-run setup:</b> recommended models, permissions, a test</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/mac-settings-pet.png" alt="Pet settings"><br><sub><b>Pet:</b> Ember or Pip, plus local memory</sub></td>
    <td align="center"><img src="docs/images/mac-automation.png" alt="Automation Studio"><br><sub><b>Automation Studio:</b> reviewed workflows</sub></td>
  </tr>
</table>

<p align="center"><img src="docs/images/pet-moods.png" width="640" alt="Pet moods: happy, celebrating, working, worried and dozing"><br>
<sub><b>Pet moods:</b> happy on hover, celebrating a finished task, typing while working, worried after an error, dozing when idle.</sub></p>

<sub>Screenshots are rendered from the app's own views with a demo profile (demo chat, demo city and project folder). No personal data.</sub>

---

## 📊 Performance & Measurements

**Generation speed on an M2 with 8 GB** (tokens per second):

| Model | Ollama | llama.cpp (trial) | Memory |
|---|---:|---:|---:|
| Qwen 2.5 1.5B | 66.9 | 69.2 | about 1.0 GB |
| Qwen3 1.7B | 59.1 | 57.0 | about 1.3–1.4 GB |
| Gemma 3 1B | 69.4 | 61.8 | about 1.0–1.1 GB |

**End-to-end timings** with `qwen3:4b-instruct` on the same Mac (6 December 2026):

| Request | Time |
|---|---:|
| "set volume to 60", "what's my battery?", "what time is it?" | under 1 s |
| Amazon prices for one product | 9.6 s |
| A user skill (date + greeting card) | 13 s |
| Declined reply retried with `dolphin-phi:2.7b` | 14 s |
| MCP tool call through the agent | 17.5 s |
| News headlines + a price check | about 23 s |
| YouTube + question + timer (three steps) | 24 s |

More notes on answer quality and first-reply time: [Mac/BENCHMARK.md](Mac/BENCHMARK.md).

---

## 🛠 Setup & Development Guide

### 16.1 Prerequisites

| | Needs |
|---|---|
| Mac | macOS 13+ (Apple model needs macOS 26), Xcode command-line tools, Node.js 20+, Google Chrome, [Ollama](https://ollama.com) |
| iPhone | iOS 26+, Apple Intelligence for on-device chat, Xcode 27.2 to build |
| Optional | CMake (dictation), Claude Code (Claude agent), `npx`/`uvx` (MCP presets) |

### 16.2 Build and install

```bash
git clone https://github.com/Gokulakrishnan610/MyPet-Apple.git
cd MyPet-Apple/Mac
./scripts/build.sh                 # optimised build, signed
./scripts/make-dmg.sh              # build/Rova.dmg: drag Rova to Applications, nothing else to install
open build/Rova.app
```

`build.sh` puts everything Rova needs inside the app: the whisper.cpp speech engine and its model (built by `setup-voice.sh` the first time), the Ollama model server, and Node.js for the browser helper. So a copy installed from the DMG dictates, chats and browses with no setup; models are downloaded in the app on first launch. The build Mac needs Ollama, Node.js and CMake installed once.

`build.sh` signs with your Apple Development or Developer ID certificate when one is in the keychain (or `ROVA_SIGN_IDENTITY`). A stable identity matters: macOS ties Screen Recording and Accessibility to it, so permissions survive rebuilds. With ad-hoc signing they must be allowed again after every build.

On first launch the setup recommends models for your Mac, asks for permissions and runs a test question.

### 16.3 Tests

```bash
bash Mac/scripts/test-planner.sh     # planner rules, time parsing, watches, clean-up, undo, secrets, skills
bash Mac/scripts/test-companion.sh   # RovaLink pinning, tokens, queueing, cancellation, privacy, agent gating
```

### 16.4 Permissions reference

| Permission | Why | Notes |
|---|---|---|
| Accessibility | Clicks, typing, reading controls | Applies immediately |
| Screen Recording | Screenshots, OCR, screen help, phone live view | macOS applies it after Rova restarts; Settings has **Restart Rova** and **Reset Rova's entry** |
| Calendars, Reminders | Briefing, events, iPhone reminder sync | Asked on first use |
| Microphone | Dictation and "Hey Rova" | Asked on first use |
| Automation | Chrome, Mail, Messages, Reminders, System Events | Asked per app |
| Local Network | iPhone pairing | Asked when sharing starts |

### 16.5 Pairing a phone

1. Put the phone and the Mac on the same Wi-Fi.
2. On the Mac: **Rova → Computer Connection → Start Sharing**.
3. On the phone: **Computer Connection → Scan QR code**.
4. Optional: **Share Screen or Window**, and **Allow my iPhone to control this Mac** for one session.

---

## 🧩 File-by-File Reference

### Mac (`Mac/Sources`)

| File | Lines | Responsibility |
|---|---:|---|
| `App.swift` | 448 | App delegate, menu bar, windows, hot keys, Services provider |
| `Assistant.swift` | 815 | Central state, model resolution, agent runs, scheduler, documents, voice, phone jobs |
| `ChatView.swift` | 1,060 | Chat window and Settings (Agent, Pet, Models, About) |
| `EverydayViews.swift` | 387 | Everyday settings, MCP presets, first-run setup, permission helpers |
| `TaskPlanner.swift` | 547 | Splitting, rule classification, model plans, secret redaction |
| `TaskRunner.swift` | 523 | Step execution, parallel batches, reviewer, resume, declined-reply retry |
| `LocalAgent.swift` | 322 | JSON-decision computer agent with guards and result offloading |
| `Tools.swift` | 635 | Core tools, browser control, messaging, credential popups, approvals |
| `PowerTools.swift` | 738 | Files, Terminal, memory, skills, schedules, Mac controls, undo |
| `Everyday.swift` | 737 | Calendar, weather, briefing, watches, weekly summary, clean-up, clipboard, screen reader, documents, project mode, resume state, MCP presets |
| `MCPClient.swift` | 225 | MCP config, stdio JSON-RPC client, tool catalog |
| `WebResearch.swift` | 309 | Verified web answers and news headlines |
| `ModelClient.swift` · `ModelManager.swift` · `MacHardware.swift` | 702 | Model calls, downloads, fit checks, suggestions, adaptive context |
| `ToolInput.swift` · `AgentCursor.swift` | 484 | Screen capture, OCR, Accessibility, input events, visible cursor |
| `Voice.swift` · `WakeListener.swift` | 321 | Dictation, speech, wake-word sessions |
| `MacCompanion.swift` · `CompanionWindowPicker.swift` | 543 | RovaLink server, pairing, live screen |
| `TaskQueue.swift` | 221 | Queue with done-when checks and repeat rounds |
| `Automation*.swift` · `BrowserCheck.swift` · `CodingView.swift` · `BrowserView.swift` | 902 | Automation Studio |
| `DesktopPet.swift` · `Hotkey.swift` · `QuickAction.swift` · `YouTubePlayback.swift` · `GmailInbox.swift` | 599 | Pet panel, shortcuts, instant commands, YouTube, Gmail |
| `Browser/worker.cjs` | 318 | Playwright worker with ad blocking |

### Shared (`Shared`) and iPhone (`iOS`)

| File | Lines | Responsibility |
|---|---:|---|
| `Shared/Pet.swift` | 266 | Pet drawing and moods for both apps |
| `Shared/RovaLink.swift` | 209 | Protocol types and pairing |
| `Shared/AppleModel.swift` · `WakePhrase.swift` · `RovaActivity.swift` | 148 | Apple model wrapper, wake phrases, Live Activity types |
| `iOS/App/RovaPhone.swift` | 698 | iPhone chat, settings, history |
| `iOS/App/ComputerConnection.swift` | 606 | Mac remote over RovaLink |
| `iOS/App/PhoneVoice.swift` · `PhoneTools.swift` · `PhoneLive.swift` | 579 | Voice, alarms and reminders, Live Activity control |

---

## ⚠️ Known Limitations

- Scheduled jobs and watches run only while Rova is open.
- Small models (3–4B) sometimes need a second try on long app-control tasks; bigger models plan better.
- Stores can limit automated price checks; Rova then opens the results in your Chrome.
- Apple's model does not support Tamil, so Tamil uses a separate Gemma model.
- Not yet verified on real use: Calendar and Reminders in the running app, screen help, the Services menu, price-watch alerts, the first-run model download.
- iOS limits: the pet cannot float over other apps, other apps cannot be controlled, and Clock alarms cannot be listed.
- No Developer ID notarisation yet; builds are for your own Mac.

---

## 🗺 Roadmap

- **Windows and Android:** bring the planner, everyday helpers and tool layer to [MyPet-Cross](https://github.com/Gokulakrishnan610/MyPet-Cross).
- **iPhone:** downloadable models, better "Hey Rova", shortcuts and widgets, and the everyday helpers that fit iOS.
- **Mac:** approval list for paired devices, pairing that survives restarts, background jobs without the app open, a built-in model engine, notarised releases.

---

## 📚 Built With

| Area | Technology |
|---|---|
| Apple frameworks | SwiftUI, AppKit, Foundation Models, Vision, ScreenCaptureKit, EventKit, PDFKit, Metal, Network, ActivityKit, AlarmKit, Carbon hot keys |
| Local AI | [Ollama](https://ollama.com), [whisper.cpp](https://github.com/ggml-org/whisper.cpp) |
| Browser | [Playwright](https://playwright.dev) with the installed Chrome |
| Services | [Open-Meteo](https://open-meteo.com) weather, Google News RSS, Model Context Protocol servers |

Downloaded models keep their own licences.

---

## 📄 License

This repository does not have a licence file yet.

<div align="center">

Made by **Gokulakrishnan**

</div>
