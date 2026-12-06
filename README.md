<p align="center"><img src="docs/images/icon.png" width="128" alt="NOVA icon"></p>

<h1 align="center">NOVA for Mac and iPhone</h1>

<p align="center">A personal assistant with a desktop pet. Local models on your Mac, Apple's on-device model on your iPhone,<br>
and a private link between the two over your own Wi-Fi.</p>

<p align="center"><img src="docs/images/pets.png" width="640" alt="Ember the sunset cat and Pip the cloud dragon, resting, jumping and typing"></p>

<p align="center">
  <b>Mac:</b> working beta &nbsp;·&nbsp; <b>iPhone:</b> beta &nbsp;·&nbsp;
  <a href="docs/STATUS.md">Full status</a> &nbsp;·&nbsp;
  <a href="https://github.com/Gokulakrishnan610/MyPet-Cross">Android and Windows</a>
</p>

## Contents

- [Overview](#overview)
- [Screenshots](#screenshots)
- [Features](#features)
- [How it fits together](#how-it-fits-together)
- [Getting started](#getting-started)
- [Pairing a phone](#pairing-a-phone)
- [Privacy and safety](#privacy-and-safety)
- [Testing and measurements](#testing-and-measurements)
- [Project structure](#project-structure)
- [Status, limits and roadmap](#status-limits-and-roadmap)
- [Built with](#built-with)

## Overview

NOVA lives in the Mac menu bar with an animated companion. It chats with models that run on your own computer,
can operate apps and the browser with your approval, listens for “Hey Nova”, and lets your phone send it work.
The iPhone app works on its own with Apple's on-device model and can also act as a remote for the Mac.

Nothing needs a cloud account. Claude, Groq and OpenRouter are optional and off unless you choose them.

## Screenshots

<table>
  <tr>
    <td align="center" width="50%"><img src="docs/images/mac-settings-models.png" alt="Models settings"><br><sub><b>Models:</b> server address, runtime status, download and delete</sub></td>
    <td align="center" width="50%"><img src="docs/images/mac-settings-pet.png" alt="Pet settings"><br><sub><b>Pet:</b> Ember or Pip, plus local memory</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/mac-settings-agent.png" alt="Agent settings"><br><sub><b>Agent:</b> local or Claude, with permission checks</sub></td>
    <td align="center"><img src="docs/images/mac-automation.png" alt="Automation Studio"><br><sub><b>Automation Studio:</b> review exact steps before they run</sub></td>
  </tr>
</table>

<sub>The Mac screenshots are rendered from the app's own views with an empty demo profile. iPhone screenshots have not been added yet.</sub>

## Features

### Mac

| Area | What it does |
|---|---|
| **Local chat** | Ollama models, or Apple's built-in Foundation Model (text and images, no Tamil) |
| **Model manager** | Download, delete, add any model from Ollama's library by name, see size, details and a memory-fit badge |
| **Your own server** | Point NOVA at another Ollama server, for example one your team hosts |
| **Agent** | Quick or extended planning, built-in skills (YouTube, prices, web, coding), ad-blocked Chromium `browse` tool, or step-by-step app control. Local by default, Claude Code optional |
| **Several agents** | Runs independent lookups side by side, reviews multi-step results and learns short lessons, connects to MCP servers, and retries a declined reply with another installed model |
| **Everyday helpers** | Morning briefing, Calendar and Reminders (synced to iPhone), price and page alerts, clipboard actions, screen help (⌥⇧Space), PDF and Word questions, project mode, Downloads clean-up, weekly summary, resume, and Services → Ask NOVA |
| **Files, memory and schedules** | Reads and edits files and runs Terminal commands after you approve, remembers what you ask it to, follows your own skills, sets reminders and repeating tasks, and controls volume, appearance and more |
| **Credential popup** | When a password or code is needed, a native macOS dialog lets you type it — NOVA fills it without ever seeing or saving it |
| **Task queue** | Runs prompts one after another with optional “done when” checks, retries, and repeat rounds until stopped |
| **Suggested models** | Reads this Mac's chip and GPU memory, suggests models by job (agent, coding, vision, reasoning, Tamil), scales from 8 GB to 64+ GB |
| **Automation Studio** | Small reviewed workflows: JSON and Swift checks, accessibility button actions, browser checks |
| **Voice** | Local Whisper dictation in English or Tamil, spoken replies, “Hey Nova” |
| **Quick actions** | Open apps and sites, searches, timers, email drafts. `⌥ Space` opens NOVA |
| **Desktop pet** | Draggable, animated, types on a laptop while working, celebrates, worries and dozes, honours Reduce Motion |
| **Phone link** | QR pairing, chat and search jobs, live screen view, optional remote agent control |

### iPhone

| Area | What it does |
|---|---|
| **On-device chat** | Apple's model, streaming replies, creativity setting and local memory |
| **Actions** | Alarms and timers (AlarmKit), reminders, calendar events, schedule check |
| **Input and output** | Dictation, text from photos, read-aloud with a choice of voice, “Hey Nova” |
| **History** | Saved on the phone for 1, 3, 7 or 30 days, forever, or not at all |
| **Live Activity** | Dynamic Island and Lock Screen status with a Stop button |
| **Pet** | Ember or Pip; tap to jump, double-tap to wander, drag anywhere |
| **Mac remote** | Mac chat, web search, Mac Agent with live steps, live screen, tasks, model management |

## How it fits together

```mermaid
flowchart LR
  subgraph iPhone
    A[NOVA app] --> B[Apple on-device model]
    A --> C[Alarms, reminders, calendar]
  end
  subgraph Mac
    D[NOVA menu bar app] --> E[Ollama on 127.0.0.1:11435]
    D --> F[Apple Foundation Model]
    D --> G[Agent: apps, browser, screen]
  end
  A <-->|"NovaLink: TLS 1.3, pinned certificate, same Wi-Fi"| D
```

The connection protocol, **NovaLink**, is documented in
[MyPet-Cross/Protocol](https://github.com/Gokulakrishnan610/MyPet-Cross/blob/main/Protocol/NOVALINK.md),
so Android and Windows apps can speak it too.

## Getting started

### Requirements

| | Needs |
|---|---|
| Mac | macOS 13 or later (Apple model needs macOS 26 or later), Xcode, Node.js 20 or later, [Ollama](https://ollama.com) |
| iPhone | iOS 26 or later, Apple Intelligence for on-device chat, Xcode 27.2 to build |
| Optional | CMake for local dictation, Claude Code for the Claude agent |

Developed and tested on a MacBook Pro (M2, 8 GB) and an iPhone 18 Pro Max.

### Mac

```bash
git clone https://github.com/Gokulakrishnan610/MyPet-Apple.git
cd MyPet-Apple/Mac
./scripts/build.sh
open build/NOVA.app
```

1. Open **Settings → Models** and download a model. `qwen2.5:1.5b` is a good first choice on 8 GB.
2. For dictation and “Hey Nova”, run `./scripts/setup-voice.sh` (see [Mac/README.md](Mac/README.md)).
3. For the agent, grant Accessibility and Screen Recording under **Settings → Agent**.

### iPhone

1. Open `iOS/NOVA-iOS.xcodeproj` in Xcode.
2. Under **Signing & Capabilities** choose your team for **both** targets, and use your own bundle identifiers.
3. Turn on Developer Mode on the iPhone, select it as the destination, and press Run.
4. The first time, trust your developer profile under **Settings → General → VPN & Device Management**.

## Pairing a phone

1. Put the phone and the Mac on the same Wi-Fi.
2. On the Mac choose **NOVA → Computer Connection → Start Sharing**. A QR code appears.
3. On the phone open **Computer Connection → Scan QR code**.
4. To let the phone see the screen, choose **Share Screen or Window** on the Mac.
5. To let the phone run the agent, switch on **Allow my iPhone to control this Mac**.

A session lasts one hour. Stopping sharing makes the code invalid and switches control off.

## Privacy and safety

- Local chat, dictation and on-device actions stay on your devices.
- The phone link uses TLS 1.3, trusts only the certificate named in the pairing code, and needs a 256-bit secret.
- Remote control is **off** until the Mac's owner enables it, for that session only.
- Sending mail or messages and running AppleScript always show Allow or Deny.
- The agent never types passwords, payment details or solves CAPTCHAs. When a credential is needed, a native macOS popup lets the user type it — NOVA fills it without ever seeing or saving it.
- Cloud providers receive content only when you choose them. A custom Ollama server receives your prompts, so use one you trust.
- Anyone who has a live QR code can use that session. Share it with no one else.

## Testing and measurements

```bash
bash Mac/scripts/test-companion.sh
bash Mac/scripts/test-planner.sh
```

This checks certificate pinning, secret checks, job queueing, duplicate requests, cancellation, app approval,
screen-view privacy, model-name safety, agent permission and task clearing. The second checks how requests are split into steps and that passwords are never used. Both pass.

**On real devices:** pairing between the iPhone and the Mac and the Live Activity were confirmed in use.
Many individual screens have not been fully checked; [STATUS](docs/STATUS.md) says which.

**Model speed on an M2 with 8 GB**, generation in tokens per second:

| Model | Ollama | llama.cpp (trial) | Memory |
|---|---:|---:|---:|
| Qwen 2.5 1.5B | 66.9 | 69.2 | about 1.0 GB |
| Qwen3 1.7B | 59.1 | 57.0 | about 1.3 to 1.4 GB |
| Gemma 3 1B | 69.4 | 61.8 | about 1.0 to 1.1 GB |

The llama.cpp column is a trial of running the same model files without Ollama. It is not part of the app.
Longer notes on answer quality and first-reply time: [Mac/BENCHMARK.md](Mac/BENCHMARK.md).

## Project structure

```
Mac/        Mac app: Sources, Tests, Assets, Browser worker, scripts
iOS/        NOVA-iOS.xcodeproj, App/, Live/ (Live Activity extension)
Shared/     Code used by both: protocol, pet drawing, Apple model, wake phrase
docs/       Status, images and planning documents
```

## Status, limits and roadmap

The details are in **[docs/STATUS.md](docs/STATUS.md)**. The main items ahead:

- Approval prompt and list for paired devices, and pairing that survives a restart
- Better “Hey Nova” accuracy on iPhone, and downloadable models on the phone
- A built-in model engine as an alternative to Ollama
- Developer ID signing, notarisation and release builds

Limits set by iOS: apps cannot float a pet over other apps, control other apps, or list their alarms in the Clock app.

## Built with

SwiftUI, AppKit, Foundation Models, ScreenCaptureKit, ActivityKit, AlarmKit, Network and Vision from Apple;
[Ollama](https://ollama.com); [whisper.cpp](https://github.com/ggml-org/whisper.cpp);
[Playwright](https://playwright.dev) for isolated browser research. Downloaded models keep their own licences.

**Licence:** this repository does not have a licence file yet.

Made by Gokulakrishnan.
