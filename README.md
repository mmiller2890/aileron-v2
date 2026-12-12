<p align="center">
  <img src="assets/aileron-banner.svg" alt="Aileron — Native macOS Local-First AI Copilot" width="100%" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-6.0-CF4636?style=for-the-badge&labelColor=121417" alt="Swift 6" />
  <img src="https://img.shields.io/badge/macOS-14.2%2B-263B63?style=for-the-badge&labelColor=121417" alt="macOS 14.2+" />
  <img src="https://img.shields.io/badge/Apple_Silicon-CoreML-D9A74A?style=for-the-badge&labelColor=121417" alt="Apple Silicon CoreML" />
  <img src="https://img.shields.io/badge/Privacy-Local--First-72B2D4?style=for-the-badge&labelColor=121417" alt="Local-First" />
</p>

<h3 align="center">Built like a precision flight instrument.</h3>

<p align="center">
  <strong>Aileron</strong> is a native macOS AI copilot for technical interviews, architecture reviews, and live conversations.<br/>
  Pure <strong>Swift 6 + SwiftUI + FluidAudio CoreML</strong> on Apple Silicon — zero Electron, zero WebView, zero virtual audio drivers, zero forced cloud accounts.
</p>

<p align="center">
  <img src="assets/aileron-studio.png" alt="Aileron Live Studio — Real-Time Transcript, Stealth Mode, and Structured AI Coaching" width="100%" />
</p>

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Why Aileron?

An *aileron* keeps an aircraft level and responsive in real time without getting in the pilot's way. Aileron brings that same quiet discipline to your Mac:

- **Zero Browser Overhead:** One lightweight native macOS process linking `FluidAudio` directly — no Electron, no WKWebView, no Rust↔Swift FFI marshaling, and no base64 audio round-trips.
- **On-Device Ears:** System audio is tapped straight from macOS CoreAudio (no BlackHole or virtual cables), segmented locally every **32 ms** on unboosted audio with embedded NEON **Silero VAD** (zero CoreML download or RAM overhead), streamed live via **Parakeet Realtime EOU**, refined with **Parakeet TDT v3**, and speaker-labeled with **Sortformer**.
- **Quietly Invisible:** Native `NSWindow.SharingType.none` hides both the floating bar and main workspace from Zoom, Google Meet, Microsoft Teams, and screen recordings.
- **Yours to Style:** Calm collapsible sidebars paired with a theme studio, vintage French poster palettes, and an unmistakable Art Deco emblem.

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Key Capabilities

### Real-Time `Listen → Transcribe → AI Answer` Pipeline
- **System Audio (`⌘⇧A`):** CoreAudio Process Tap captures the far end directly, tracks default-output switches automatically (plug in AirPods mid-call without dropping a beat), auto-opens the live transcript drawer, lights up the **`Listen → Transcribe → AI Answer`** status strip, filters out backchannels (`"Yeah."`, `"Mm-hmm."`) and false-positive imperatives, tags detected questions, and queues follow-ups so rapid speech never cuts off an in-flight AI stream.
- **Direct First-Person Coaching:** Captured speech is framed to extract and answer the core question directly in your own voice—suppressing passive filler replies—while manual asks always interrupt immediately when you want to steer the model yourself.
- **Live Streaming Microphone (`⌘⇧M`) & Input Picker:** Words stream into the bar as you speak—click **Send** when finished to polish with Parakeet TDT v3 and ask immediately, or **Cancel** to discard. Pick any specific Mac microphone, headset, or USB audio interface in **Settings → Audio → Microphone Input** with direct CoreAudio device routing.
- **Live Speaker Aliasing:** Click any speaker tag (`Speaker 1`) in the transcript drawer to rename them (`Interviewer`, `Sarah`) across the session and Markdown export.

### Floating Bar ↔ Main Studio Flow
- **Stealth Floating Bar (`⌘\`):** A sleek translucent pill that stays above full-screen apps and never steals focus until you type.
- **Return to App (`pip.exit`):** Dock the floating bar straight back into the main window with a single click — or pop it back out anytime (`pip.enter`) without losing your live session.
- **Collapsible Everything:** Hide the navigation sidebar (`⌘⌥S`), transcript drawer (`⌘⌥T`), session list, or profile list whenever you want a clean, single-column focus view.

<p align="center">
  <img src="assets/aileron-hud.png" alt="Aileron Stealth Floating Bar — Compact Live Overlay" width="620" />
</p>

### Prep Profiles, Vision Q&A & Searchable Memory
- **Prep Profiles:** Keep tailored profiles (System Design, Behavioral STAR, Executive Call) holding your resume metrics, key projects, and job description notes so answers sound like *you* — never generic AI boilerplate or `[X]` placeholders.
- **Screen Vision Q&A (`⌘⇧S`):** Captures your active display via `ScreenCaptureKit` (automatically excluding Aileron's own windows) and streams visual analysis for code, diagrams, or slides.
- **SQLite WAL + FTS5 Archive:** Every transcript, coaching answer, and generated Executive Brief is full-text searchable in milliseconds and exports cleanly to Markdown.

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Make It Yours — Themes & Vintage Print Palettes

Open **Settings → Appearance** to tune the workspace live across both windows:

<p align="center">
  <img src="assets/aileron-themes.svg" alt="Aileron Theme Presets" width="100%" />
</p>

- **Color Modes:** `System`, `Light`, or `Dark` with automatic WCAG contrast adaptation.
- **Curated Presets:** Vintage graphic print palettes (**Pierre Péron**, **Mostra Noir**, **Villa Amore**) alongside classic studio favorites (**Graphite**, **Aubergine**, **Midnight**, **Forest**, **Espresso**, **Rosewood**, **Monochrome**).
- **Custom Theme Studio:** Pick any **Sidebar**, **Accent**, and **Live Indicator** color with native macOS color pickers, toggle **Window Gradient**, adjust spacing density & text size, or **paste a theme string straight from Slack Preferences**.

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Quick Start

### Requirements

- **Apple Silicon Mac** (M1 / M2 / M3 / M4) running **macOS 14.2 Sonoma or newer**
- AI backend: [Ollama](https://ollama.com) / [LM Studio](https://lmstudio.ai) for 100% local AI, **or** any OpenAI / Anthropic / Gemini / Groq API key (stored in macOS Keychain)

### Option 1: One-Line Install (Recommended — No Xcode Needed)

```bash
curl -fsSL https://raw.githubusercontent.com/mmiller2890/aileron-v2/main/install.sh | bash
```

Downloads the latest Apple Silicon release, verifies its SHA-256 checksum, installs `/Applications/Aileron.app`, clears browser quarantine, and opens Aileron in ~10 seconds.

### Option 2: Direct Download (`.dmg` or `.zip`)

Download `Aileron-v2.0.3-arm64.dmg` from the **[Latest GitHub Release](https://github.com/mmiller2890/aileron-v2/releases/latest)** and drag **Aileron** into **Applications**.

> **First-open macOS note:** Aileron is currently ad-hoc signed (not Apple-notarized). If macOS warns when opening a browser-downloaded `.dmg`, run `xattr -cr /Applications/Aileron.app` once in Terminal — or use the one-line installer above.

### 30-Second First Run

1. **Permissions:** Complete the guided setup sheet (System Audio Recording & Microphone).
2. **Pick an AI Model:** Open **Models & Speech** to use **Ollama (Local)** or switch to **OpenAI**, **Anthropic**, **Google Gemini**, or **Groq** and paste your API key.
3. **Click Listen (`⌘⇧A`):** Embedded 32 ms Silero VAD is ready instantly; Parakeet speech models (~1.2 GB) download once on first use, then run 100% on-device.

### Option 3: Build from Source

Requires **Xcode 16+** or **Swift 6** Command Line Tools:

```bash
git clone https://github.com/mmiller2890/aileron-v2.git
cd aileron-v2
./scripts/bundle-app.sh release
open build/Aileron.app
```

> **Tip:** Use `./scripts/bundle-app.sh debug` for fast incremental builds, or `./scripts/package-release.sh` to create a `.zip` + `.dmg` with SHA-256 checksums.

### First-Run Setup & Permissions

On first launch, Aileron opens a guided **Setup & Permissions** sheet (re-openable anytime from **Settings**) with live permission status indicators and one-click deep links to macOS System Settings:

| Feature | macOS Permission | Where to Enable |
|---|---|---|
| System Audio (`⌘⇧A`) | **System Audio Recording** | System Settings → Privacy & Security → Screen & System Audio Recording |
| Voice Ask (`⌘⇧M`) | **Microphone** | System Settings → Privacy & Security → Microphone |
| Screen Q&A (`⌘⇧S`) | **Screen Recording** | System Settings → Privacy & Security → Screen & System Audio Recording |

If a permission is missing or revoked mid-session, Aileron surfaces an actionable banner with a direct **Open Settings** button.

*Global shortcuts use native Carbon hotkeys — no Accessibility permission required. If another app already claims a shortcut, **Settings → Keyboard Shortcuts** flags the conflict and lets you re-register without restarting.*

### Privacy-Safe Diagnostics

Need to troubleshoot audio routing, model loading, or shortcut registration? Open **Settings → Permissions & Diagnostics** to copy or export a **Diagnostic Report** containing app version, macOS build, audio devices, hotkey status, and timestamped engine events — **strictly excluding transcripts, prompts, AI replies, and API keys**.

The report logs `requestToFirstTextMs` from request start to the first non-whitespace token (and `speechToFirstTextMs` from the last detected voice frame for live auto-answers), while the latency badge on completed cards measures full end-to-end request time.

### Connect Your AI Provider

**100% Local with Ollama:**

```bash
brew install ollama
ollama serve
ollama pull llama3.2
```

Open **Models → AI Model**, select **Ollama (Local)**, and click **Refresh** to auto-discover your local models. Prefer cloud models? Switch to **OpenAI**, **Anthropic**, **Google Gemini**, **Groq**, **LM Studio**, or **Custom OpenAI-Compatible** — API keys are stored strictly in **macOS Keychain** (`Security.framework`), never in plain-text config files.

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Streaming Latency Guide

Configure live caption responsiveness in **Settings → Audio → Streaming Chunk Latency**:

| Chunk Latency | Step Size (16 kHz) | Accuracy (LibriSpeech) | Best For |
|---|---|---|---|
| **160 ms** | 2,560 samples | ~8–9% WER | Fastest word-by-word visual feedback |
| **320 ms (Default)** | 5,120 samples | **~5.7% WER (~14× RTFx)** | **Sweet spot** — crisp speed with ~35% fewer errors than 160 ms |
| **1280 ms** | 20,480 samples | Lowest compute | Ultra-low CPU wakeups for long calls |

*Every finished utterance is still refined by **Parakeet TDT v3** for final accuracy and punctuation.*

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Keyboard Shortcuts

| Shortcut | Scope | Action |
|---|---|---|
| `⌘\` | Global | Show / Hide Floating Bar |
| `⌘⇧D` | Global | Open / Focus Main Window |
| `⌘⇧A` | Global | Start / Stop System Audio Listening |
| `⌘⇧L` | Global | Answer Last Utterance |
| `⌘⇧S` | Global | Capture Screen & Analyze |
| `⌘⇧M` | Global | Start / Send Streaming Voice Ask |
| `⌘⌥S` | Window | Collapse / Expand Navigation Sidebar |
| `⌘⌥T` | Window | Collapse / Expand Live Transcript Panel |

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Architecture & Testing

```text
aileron-v2/
├── Sources/
│   ├── CSileroVad/     # MIT-licensed embedded 32 ms NEON Silero VAD C engine (zero runtime download)
│   ├── AileronCore/
│   │   ├── Audio/      # CoreAudio Process Tap, MicCapture, AudioDeviceManager, Lock-Free SPSC RingBuffer, Sinc Resampler, VAD Segmenter
│   │   ├── Speech/     # Direct FluidAudio SpeechEngine (Parakeet v3, EOU Streaming, Sortformer), 32 ms Silero VAD & QuestionGate
│   │   ├── AI/         # Typed URLSession.bytes SSE/NDJSON AIClient & direct-answer PromptComposer
│   │   ├── Capture/    # Native ScreenCaptureKit display capture
│   │   ├── Storage/    # macOS KeychainStore, incremental WAL SQLite3 + FTS5 DatabaseStore, SettingsStore
│   │   ├── System/     # Live PermissionsService & privacy-safe DiagnosticsLog
│   │   ├── Models/     # Domain, Settings, and Theme models
│   │   └── Engine/     # Modular @MainActor @Observable AileronEngine (+Capture, +AI, +Sessions)
│   └── AileronApp/
│       ├── Theme/      # Dynamic ResolvedTheme, AileronBranding (Art Deco Emblem & Wordmark), SwiftUI controls
│       ├── Windows/    # Non-activating Stealth NSPanel, Dashboard NSWindow, conflict-aware Carbon HotKeyManager
│       └── Views/      # HUD, Live Studio, Onboarding, Sessions, Prep Profiles, Models, Appearance & Settings
├── Tests/
│   └── AileronCoreTests/
├── entitlements/       # Minimal Hardened Runtime entitlements
├── assets/             # App screenshots, Art Deco SVG banner, emblem, dividers & theme swatches
├── install.sh          # One-line SHA-256 verified Apple Silicon installer
└── scripts/            # AppIcon.icns generator, Hardened Runtime bundler & .dmg/.zip release packager
```

Run the core unit test suite (`51` tests covering audio processing, 32 ms VAD segmentation, hard-split coalescing, short-question lead-in stitching, bounded queueing & transient/non-transient error handling, cross-session task isolation, `QuestionGate` precision, speaker-to-mic echo stripping, transcript budget limits, TTFT telemetry, manual-only Elaborate gating & output ceilings, Keychain caching, incremental SQLite + FTS5/WAL checkpoints, security validation, and malformed streams):

```bash
swift test
```

For a fast offline reliability check, `swift test --filter LiveReliabilityTests` replays synthetic multi-turn conversations and simulated streams to verify queue bounds, provider error recovery, session isolation, transcript size budgets, and first-text timing without touching saved sessions or external APIs.

<p align="center">
  <img src="assets/deco-divider.svg" alt="" width="760" />
</p>

## Design Ethos & Colophon

<p align="center">
  <img src="assets/aileron-emblem.svg" alt="Aileron Graphic Art Deco Emblem" width="88" />
</p>

<p align="center">
  Visual identity inspired by interwar French lithographic posters and geometric modernist typography — <em>Pierre Péron</em>, <em>Mostra Nuova</em>, <em>Villa Amore</em>, and <em>Kornog</em>.<br/>
  Design reference archive: <a href="https://fontsinuse.com/tags/2431/art-deco">Fonts In Use — Art Deco</a>
</p>
