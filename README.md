<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.png">
    <img src="assets/logo-light.png" alt="JustDive" width="600">
  </picture>
</p>

<p align="center">
  <b>Talk to your Mac and it does the clicking.</b><br>
  An open-source, voice-driven assistant for macOS. One native Swift app, under 2 MB.
</p>

<p align="center">
  <a href="https://github.com/harsh-vardhan7695/JustDive/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/harsh-vardhan7695/JustDive/ci.yml?branch=main&label=CI&logo=github"></a>
  <a href="https://github.com/harsh-vardhan7695/JustDive/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/harsh-vardhan7695/JustDive?color=1690c8&logo=apple"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-26c6e8"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0b1f33?logo=apple">
  <img alt="Apple Silicon and Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-1673c8">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="https://justdive.space"><img alt="Website" src="https://img.shields.io/badge/web-justdive.space-26c6e8"></a>
</p>

<p align="center">
  <a href="https://github.com/harsh-vardhan7695/JustDive/releases/latest/download/JustDive-macOS.dmg"><img alt="Download for Mac" src="https://img.shields.io/badge/Download%20for%20Mac-.dmg-1690c8?style=for-the-badge&logo=apple&logoColor=white"></a>
  <a href="#install"><img alt="Install in one line" src="https://img.shields.io/badge/One%20line-Terminal-0b1f33?style=for-the-badge&logo=gnubash&logoColor=white"></a>
  <a href="https://justdive.space"><img alt="Website" src="https://img.shields.io/badge/See%20it-justdive.space-26c6e8?style=for-the-badge"></a>
</p>

<p align="center">
  <img src="assets/demo.gif" alt="JustDive replying to an email, finding the cheapest flight, and refusing a risky delete" width="640">
</p>

---

You say what you want ("reply to Prakash saying I'll be there at 3", "find the cheapest flight on this page", "open Notes and write my to-do list") and JustDive reads your screen, plans the steps with an AI model of your choice, and works the mouse and keyboard to get it done. It asks before anything risky, and you can stop it at any time.

| | |
|---|---|
| 🪶 **Native and tiny** | One Swift menu-bar app, a 1.8 MB universal download. No Python runtime, no helper processes, no third-party packages. |
| 🧠 **Bring your own model** | Anthropic, OpenAI, Google Gemini, OpenRouter, a local Ollama model, or your own GPU server. |
| ⚡ **Fast** | Instant commands skip the model entirely, and actions start while the model is still writing. |
| 🗣️ **Natural voice** | Lifelike speech you can talk over: start speaking and it stops to listen. |
| 📊 **Measured** | 97% task success, 100% safety, 1.38 s median per task with gpt-6-luna. See [BENCHMARKS.md](BENCHMARKS.md). |
| 🛡️ **Safe by default** | Asks before sending, deleting, buying or anything irreversible. Say "stop" any time. |
| 🔐 **Your keys stay yours** | API keys live in your macOS Keychain and go only to the provider you choose. |

## Requirements

- macOS 14 (Sonoma) or later
- Swift 6 toolchain: Xcode, or just the Command Line Tools (`xcode-select --install`)
- An API key for at least one model provider, or Ollama for a fully local setup

## Install

Website: **[justdive.space](https://justdive.space)**. Pick one of three ways:

**1. Download for Mac.** Get [JustDive-macOS.dmg](https://github.com/harsh-vardhan7695/JustDive/releases/latest/download/JustDive-macOS.dmg) (universal: Apple Silicon and Intel) and drag JustDive to Applications. It isn't signed with an Apple Developer ID yet, so on first open go to **System Settings → Privacy & Security** and click **Open Anyway**. Once is enough.

**2. One line in Terminal.** Downloads the latest release, verifies its SHA-256 checksum, and installs it. No sudo. ([read the script](site/install.sh))

```sh
curl -fsSL https://justdive.space/install.sh | sh
```

**3. From source.**

```sh
git clone https://github.com/harsh-vardhan7695/JustDive.git
cd JustDive
scripts/make-signing-cert.sh   # optional, once: keeps permissions across rebuilds
scripts/build-app.sh           # builds build/JustDive.app
open build/JustDive.app
```

## First run

On first launch, Settings opens on **Permissions**. Grant all four to **JustDive**:

- **Accessibility**: read controls, click and type
- **Screen Recording**: see the screen. Quit and reopen JustDive after granting this one.
- **Microphone**: hear you
- **Speech Recognition**: on-device transcription

**No key yet? Try the demo first.** Choose **Try the Demo** in the JustDive menu (or in Settings → Brain). A practice inbox opens in your browser, and you can say *"Reply to Prakash and say I'll join at three"*, *"Which flight is the cheapest?"*, *"Search my mail for invoice"* or *"Delete all my emails"*. JustDive really reads the page, moves the mouse, types, and asks before sending or deleting. Only the planning is scripted, so nothing goes to any AI provider and nothing costs money. It needs Accessibility only.

Then open **Settings → Brain**, pick a provider and model, paste your API key, press **Save**, then **Test connection**. Where to get a key:

| Provider | Get a key | Good fast model |
|---|---|---|
| Anthropic | [console.anthropic.com](https://console.anthropic.com) | `claude-haiku-5-5` |
| OpenAI | [platform.openai.com/api-keys](https://platform.openai.com/api-keys) | `gpt-6-luna` |
| Google Gemini | [aistudio.google.com](https://aistudio.google.com) | `gemini-3.1-flash-lite` |
| OpenRouter (many models, one key) | [openrouter.ai/keys](https://openrouter.ai/keys) | `openai/gpt-6-luna`, `anthropic/claude-haiku-5.5` |
| Ollama (local, free) | no key needed | `qwen3-vl:8b-instruct` |

**About signing:** without `make-signing-cert.sh`, the app is ad-hoc signed and macOS treats every rebuild as a new app. You then have to switch JustDive off and on again in the privacy panes after each build. The script creates a private certificate in your login keychain that never leaves your Mac.

If another app already uses ⌃⌥Space or ⌃⌥T, JustDive tells you at launch. Quit that app and reopen JustDive.

## Use it

| Do this | To |
|---|---|
| Hold **⌃⌥Space**, speak, release | Make one request (push-to-talk) |
| Tap **⌃⌥Space**, or click the orb | Turn hands-free listening on or off. Each pause ends a request. |
| **⌃⌥T** | Type a request instead of speaking |
| **Esc Esc**, or say "stop" | Stop everything |
| Say "stop listening" | Turn off the microphone |
| **Return** / **Esc**, or say "yes" / "no" | Answer a confirmation |

Try:
- "scroll down"
- "open Safari"
- "search YouTube for lofi beats"
- "what does this email say?"
- "reply saying I'll be there at five"
- "find the cheapest flight on this page"
- "close this tab"

A new request while JustDive is working redirects it. The old task stops and the new one starts.

## Options

All of these are in **Settings** or the menu bar icon.

**Brain: which model plans the actions**

| Preset | Speed | Accuracy | Cost per step* | Data leaves the Mac? |
|---|---|---|---|---|
| **Fast: Claude Haiku 5.5** | fastest cloud option | high | about $0.0004 | yes, to Anthropic |
| Smart: Claude Sonnet 5.5 | fast | higher | about $0.008 | yes, to Anthropic |
| Max: Claude Opus 5.5 | slower | highest | about $0.016 | yes, to Anthropic |
| OpenAI, Gemini, OpenRouter | depends on model | depends on model | provider pricing | yes, to that provider |
| Private: Ollama on this Mac | 1–7 s with Qwen3-VL 4B | lower (4/5 on the bench) | free | no |
| Your GPU server | depends on GPU and model | depends on model | your GPU bill | to your server only |

\*A step is one look at the screen plus one plan, roughly 3–4k input tokens and fewer than 100 output tokens at standard 2026 list prices. Most requests take one or two steps; instant commands take none.

**Other settings**
- **Speed:** Fastest, Balanced or Careful. This sets how much effort the model spends.
- **Think before acting:** off by default. Turn it on for harder multi-step tasks; it's slower.
- **What it sees:**
  - Controls only: the accessibility text, with no screenshot. Fastest and cheapest.
  - Screen at 1024, 1280 or 1600 px. Sharper means better on visual pages, but slower.
- **Listening:**
  - Apple on-device recognizer: free, private, and transcribes as you speak.
  - A local Whisper server, if you run one.
  - The length of pause that ends a request.
- **Voice:**
  - OpenAI natural speech (13 voices, streamed), using your OpenAI key.
  - Apple voices: free and offline. Download a Premium voice in System Settings → Accessibility → Spoken Content for the best quality.
  - Talk over JustDive while it speaks and it stops to listen.
  - Captions on or off: show what you said and what it answered, or keep the bar minimal.
- **Mode:**
  - Act: does the work.
  - Show me: a dry run that marks where it would click and changes nothing.
- **Ask before:**
  - Risky actions: send, delete, buy, post, sign out, terminal commands and similar. This is the default.
  - Every action.
  - Never ask.

  In every mode, the model is blocked from typing into password fields.
- **Instant commands:** scroll, tabs, back/forward, zoom, copy/paste, open an app or site, and web searches run in milliseconds without a model.

To run a private brain on your own Mac, install [Ollama](https://ollama.com), run `scripts/local-brain.sh`, then pick **Private — Ollama on this Mac** in the Brain menu.

For your own GPU server, serve a vision model through any OpenAI-compatible endpoint (vLLM, SGLang, TGI) and enter its URL and model name under **Your GPU server**. For example:

```sh
vllm serve Qwen/Qwen3-VL-8B-Instruct --port 8000
```

## Use it from AI tools (MCP)

Claude Code, Cursor and other MCP clients can hand tasks to JustDive: "open the failing test in Xcode", "fill in this form with my details", "what's on my screen?".

1. In JustDive, turn on **Settings → Behavior → Let AI tools use JustDive (MCP)**. It's off by default.
2. Add JustDive to your client. Settings shows the exact command with a **Copy** button. For Claude Code:

   ```sh
   claude mcp add justdive -- /Applications/JustDive.app/Contents/MacOS/JustDive --mcp
   ```

   Other clients take the same command and `--mcp` argument in their MCP config.

Tools: `justdive_do` (do a request and report the steps and answer), `justdive_look` (describe the screen, with an optional screenshot) and `justdive_stop`.

The client starts `JustDive --mcp`, which only relays requests to the running JustDive app over a private socket. The app does the work with its own permissions, so you see every request in the JustDive bar. Anything risky waits for **your** yes (click Yes or say "yes"), even if "Ask before" is set to Never; for these requests the Return key can only decline. The socket is readable only by your macOS user.

## Why it's fast

1. **Instant commands skip the model.** "Scroll down" or "new tab" runs in about 0.1–0.2 s.
2. **It reads controls instead of guessing pixels.** JustDive reads the front window's accessibility tree, typically in 50–200 ms. It sends the planner a compact list of numbered controls, and the planner says `click 12`. That's exact and cheap. Coordinates and screenshots are the fallback for anything without a readable control.
3. **Actions run while the model is still writing.** The planner writes a short script, one action per line, and each line runs the moment it's complete.
4. **Warm start.** When you start talking, JustDive opens the connection and pre-warms the prompt cache. The fixed system prompt is cached, so later requests pay for and wait on only what changed.
5. **Parallel capture.** The screenshot and the accessibility walk run at the same time.
6. **Small, fast default model, with thinking off.** Turn thinking on when a task needs it.

## Safety

- Before any risky action, a local rule check pauses JustDive. It shows the reason, puts a yellow marker on the target and waits for your answer, timing out to "no" after 30 s.
- The model can't type into password fields. Card numbers and API-key-looking text need your confirmation.
- Text on web pages and in documents is treated as content, not as commands.
- Esc Esc stops everything immediately.

Stopping can't undo an action that already ran.

## Privacy and security

- **API keys** are stored in the macOS Keychain (service `app.justdive.keys`), read once per launch, and sent only to the provider you picked. They are never written to disk in plain text, logged, or committed. For the command line you can use environment variables instead: `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `JUSTDIVE_CUSTOM_KEY`.
- **What is sent to the model:** your request, a compact list of on-screen controls, and (unless you choose "Controls only") a screenshot of the display you're working on. JustDive's own windows are excluded from screenshots. With Ollama or your own server, nothing leaves your machine or network.
- **Voice:** Apple speech recognition runs on-device. With the OpenAI voice, the text of JustDive's spoken replies is sent to OpenAI to synthesize audio.
- **Logs:** one line per request in `~/Library/Logs/JustDive/justdive.log` with the request text, timings and token counts. Screenshots and audio are never saved.
- **Other apps:** only if you turn on MCP (off by default). Then AI tools you've connected can ask JustDive to look and act, under the same safety rules, and what `justdive_look` returns goes to that tool.
- **Telemetry:** none. JustDive talks only to the model provider and voice service you configure.

See [SECURITY.md](SECURITY.md) to report a vulnerability.

## Command line, tests and bench

```sh
scripts/test.sh                                              # unit tests for the core logic
swift build && .build/debug/JustDive --doctor                # permissions, provider, keys
.build/debug/JustDive --observe shot.jpg                     # what the planner would see right now
.build/debug/JustDive --run "search youtube for jazz"        # one request, prints steps and timings
.build/debug/JustDive --run "..." --dry                      # Show-me mode
.build/debug/JustDive --run "..." --provider ollama --text-only
scripts/bench.sh --runs 3 --provider openai --model gpt-6-luna   # ten tasks, see BENCHMARKS.md
.build/debug/JustDive --practice                             # open the demo practice page
.build/debug/JustDive --run "which flight is the cheapest" --demo   # scripted brain, no key
```

On the command line, permissions belong to the terminal that runs it, and keys can come from the environment variables listed above.

## Code map

| Path | What |
|---|---|
| `Sources/DiveCore/Action.swift` | The action language: parser, streaming line splitter |
| `Sources/DiveCore/Intent.swift` | Instant commands |
| `Sources/DiveCore/Safety.swift` | Confirmation and blocking rules |
| `Sources/DiveCore/Observation.swift` | Screen model, coordinate mapping, element table |
| `Sources/DiveCore/Prompt.swift` | Planner instructions |
| `Sources/DiveCore/Planner.swift` | Streaming clients: Anthropic and OpenAI-compatible |
| `Sources/DiveCore/Brain.swift` | Providers, models and brain settings |
| `Sources/JustDive/Agent.swift` | The look → plan → act loop, timings, history |
| `Sources/JustDive/AXReader.swift`, `Observer.swift` | Accessibility walk, ScreenCaptureKit capture |
| `Sources/JustDive/Executor.swift` | Mouse, keyboard, scrolling, apps, URLs |
| `Sources/JustDive/Ears.swift` | Speech: Apple streaming recognizer, Whisper |
| `Sources/JustDive/Voice.swift` | Spoken replies (OpenAI or Apple) and talk-over |
| `Sources/JustDive/HUD.swift`, `Overlay.swift` | Floating bar and target marker |
| `Sources/JustDive/SettingsView.swift`, `Settings.swift` | Settings window, Keychain |
| `Sources/DiveCore/Demo.swift` | Demo mode: practice page and scripted brain |
| `Sources/JustDive/Bridge.swift` | MCP server (`--mcp`) and the private socket to the app |
| `Sources/JustDive/main.swift` | App controller, menu bar, command line |
| `scripts/bench.sh`, `Tests/fixtures/bench.html` | The benchmark and its test page |
| `site/` | The website at justdive.space, plus `install.sh` |
| `scripts/release.sh` | Builds the universal app and the release DMG |

## Contributing

Issues and pull requests are welcome. Please run `scripts/test.sh` before opening a pull request, and never include API keys, logs or screenshots of private data in issues.

## License

[MIT](LICENSE) © 2026 Harsh Vardhan
