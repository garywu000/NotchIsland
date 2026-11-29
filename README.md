<p align="center">
  <img src="docs/assets/hero.svg" alt="The MacBook notch grows into a music player, then a timer, then disappears" width="100%">
</p>

<p align="center">
  <img src="docs/assets/logo.svg" alt="Notch Island logo" width="112">
</p>

<h1 align="center">Notch Island</h1>

<p align="center">
  <b>Your MacBook Pro's notch, turned into a living, iPhone-style island.</b><br>
  Invisible when nothing is happening. Right there when something is.
</p>

<p align="center">
  <a href="https://github.com/garywu000/NotchIsland/actions/workflows/ci.yml"><img src="https://github.com/garywu000/NotchIsland/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-27%2B-111?style=flat" alt="macOS 27+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat&logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-2563eb?style=flat" alt="GPL-3.0"></a>
  <img src="https://img.shields.io/badge/network%20requests-0-16a34a?style=flat" alt="Zero network requests">
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#features">Features</a> · <a href="#for-developers">For developers</a> · <a href="#privacy">Privacy</a>
</p>

---

Notch Island grows out of the notch with springy, interruptible motion, shows what matters, and gets out of the way. Native Swift, no dependencies, and nothing ever leaves your Mac.

## Features

**Live in the notch**
- **Now Playing** for any browser or music app, with artwork, a live waveform and a full player with scrubbing and AirPlay.
- **Timers**, started from the island or by voice: *"Hey Siri, set a 5 minute Notch Island timer."*
- **Next meeting**, with a one-click Join for Zoom, Meet, Teams, Webex and Slack huddles.
- **Coding agents**: Claude Code and Codex show *working*, *waiting for approval* or *done*.
- **Privacy indicator** that names the app using your mic, camera or screen recording.
- **Keep Awake**, with the time left.

**Pop-ups** for volume, brightness, charging, low battery, AirPods and input sources, replacing the system HUD.

**One hover away**
- **Menu bar tray**: every icon the notch hides, back within reach.
- **Shelf**: drop files, text or links on the notch and drag them out later.
- **Clipboard history**: your last 30 copies, with pins. Password-manager items are skipped.
- **Screenshot inbox**: new screenshots, ready to drag.
- **Camera mirror** and **Notes**, a teleprompter under the lens that stays out of screen recordings.
- **Per-app volume**, **quick controls** (Focus, Dark Mode, Mute Mic) and **system stats**.

**⌥⌘N** toggles the island from anywhere. **⌥⌘M** opens the mirror.

## Install

Requires a notched MacBook Pro on **macOS 27** or later, and **Xcode 27** to build.

```bash
git clone https://github.com/garywu000/NotchIsland.git
cd NotchIsland
make install
```

Each permission is requested only when you turn on the feature that needs it.

<details>
<summary>Signing and release builds</summary>

`scripts/bundle.sh` signs ad-hoc unless it finds an Apple Development identity, and macOS forgets permission grants for ad-hoc apps on every rebuild. To keep them, add a free Apple ID in Xcode → Settings → Accounts, or set `SIGN_IDENTITY="Apple Development: …"`.

There are no notarized builds yet. `make run` builds and opens the app without installing it; `make test` runs the tests.
</details>

## For developers

Anything that runs a shell command can put a live activity in the notch:

```bash
notchisland run --id tests --title "Tests" -- swift test
notchisland notify --id deploy --title "Deploying" --progress 0.4
```

Install the CLI and the Claude Code and Codex hooks from Settings. It all stays local. See the [Activity API](docs/ACTIVITY-API.md).

## Privacy

Notch Island has no networking code. Nothing you play, copy, drop or say leaves your Mac.

<details>
<summary>Permissions</summary>

| Permission | Used for |
|---|---|
| Accessibility | Menu bar items, the volume and brightness keys, pasting from clipboard history |
| Calendars | Next meeting and Join links |
| Camera | Camera mirror (never recorded) |
| Audio capture | Per-app volume (processed in place, never stored) |
| Bluetooth | AirPods and headphone pop-ups |
| Automation | Now Playing for Spotify, Music and QuickTime, and the Dark Mode toggle |
| Focus status | Showing whether a Focus is on |
</details>

<details>
<summary>Private APIs</summary>

Notch Island isn't sandboxed or meant for the Mac App Store. These features use private macOS interfaces, each with a fallback, and a macOS update can break them:

- **MediaRemote**: system-wide Now Playing, through a small helper. Spotify, Music and QuickTime fall back to AppleScript.
- **CGS spaces**: keeps the island in place across desktops.
- **CABackdropLayer / CAFilter**: the blur beside the island.
- **DisplayServices**: built-in display brightness.
</details>

## How it's built

Swift 6, SwiftUI and AppKit. `IslandCore` holds the unit-tested logic, `IslandPlatform` the macOS integrations, and `NotchIslandApp` the interface. [docs/HANDOFF.md](docs/HANDOFF.md) covers the architecture.

Every milestone was planned, built and reviewed by three AI models (Claude, Gemini and Codex), with a human setting direction and testing on real hardware. The decisions are recorded in [docs/history](docs/history/README.md).

## License

[GPL-3.0](LICENSE). Contributions welcome.

<sub>Not affiliated with or endorsed by Apple. "Dynamic Island" and "MacBook Pro" are trademarks of Apple Inc.</sub>
