<p align="center">
  <a href="https://garywu000.github.io/NotchIsland/"><img src="docs/assets/hero.svg" alt="The MacBook notch grows into a music player, then a timer, then disappears" width="100%"></a>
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
  <a href="https://github.com/garywu000/NotchIsland/releases/latest/download/NotchIsland.dmg"><b>Download for Mac</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;<a href="https://garywu000.github.io/NotchIsland/"><b>Website</b></a>&nbsp;&nbsp;·&nbsp;&nbsp;<a href="https://garywu000.github.io/NotchIsland/#simulator"><b>Try it in your browser →</b></a>
</p>

<p align="center">
  <a href="https://github.com/garywu000/NotchIsland/actions/workflows/ci.yml"><img src="https://github.com/garywu000/NotchIsland/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-111?style=flat" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat&logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-2563eb?style=flat" alt="GPL-3.0"></a>
  <img src="https://img.shields.io/badge/data%20collected-none-16a34a?style=flat" alt="No data collected">
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#features">Features</a> · <a href="#for-developers">For developers</a> · <a href="#privacy">Privacy</a>
</p>

---

Notch Island grows out of the notch with springy, interruptible motion, shows what matters, and gets out of the way. Native Swift, no dependencies, and nothing ever leaves your Mac.

<p align="center">
  <a href="https://garywu000.github.io/NotchIsland/#simulator"><img src="docs/assets/simulator.jpg" alt="The Notch Island simulator: a simulated Mac desktop with the island open under the notch, showing a playing song, quick controls and system stats" width="100%"></a>
  <br>
  <sub><b><a href="https://garywu000.github.io/NotchIsland/#simulator">Try the simulator</a></b>: a full Mac desktop in your browser, running the island's real logic. Hover the notch, play music, start a timer, drop a file. No install.</sub>
</p>

## Features

**Live in the notch**
- **Now Playing** for any browser or music app, with artwork, an animated waveform (it can follow the real sound, if you turn that on) and a full player with scrubbing and AirPlay.
- **Timers**, started in the island or with the Notch Island timer actions in Shortcuts.
- **Next meeting**, with a one-click Join for Zoom, Meet, Teams, Webex and Slack huddles.
- **Coding agents**: Claude Code and Codex show *working*, *waiting for approval* or *done*.
- **Privacy indicator** for microphone, camera, and system screen recording, with app names where macOS provides enough information.
- **Keep Awake**, with the time left.

**Pop-ups** for volume, brightness, charging, low battery, AirPods and input sources, replacing the system HUD, and a small check every time <kbd>⌘</kbd><kbd>C</kbd> copies something.

**Drop Actions**: drag files toward the notch and drop them on an action: AirDrop, move or copy to a folder, zip, resize or compress images, pull text out of images and PDFs, combine PDFs, rename in bulk, or move to the Trash (with Undo). Folders can be watched so new files are handled automatically.

**One hover away**
- **Menu bar tray**: every icon the notch hides, back within reach.
- **Shelf**: drop files, text or links on the notch and drag them out later.
- **Clipboard history**: your last 30 copies, with pins. Password-manager items are skipped.
- **Screenshot inbox**: new screenshots, ready to drag.
- **Camera mirror** and **Notes**, a teleprompter under the lens that stays out of screen recordings.
- **Per-app volume**, **quick controls** (Focus, Dark Mode, Mute Mic) and **system stats**.

<kbd>⌥</kbd><kbd>⌘</kbd><kbd>N</kbd> toggles the island from anywhere, <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> opens the mirror, and <kbd>⌥</kbd><kbd>⌘</kbd><kbd>D</kbd> runs an action on what's on the Shelf.

## Install

<p>
  <a href="https://github.com/garywu000/NotchIsland/releases/latest/download/NotchIsland.dmg"><b>Download Notch Island for Mac</b></a> · 3 MB · Mac with a notch, macOS 26 Tahoe or later
</p>

1. Open **NotchIsland.dmg** and drag **Notch Island** into **Applications**.
2. Open Notch Island from Applications. macOS says it can't verify the app: click **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to *"Notch Island" was blocked*, click **Open Anyway** and confirm.

You only do step 3 once. It's needed because the app isn't notarized by Apple yet; the download is built from this repository's `main` and each [release](https://github.com/garywu000/NotchIsland/releases) lists the commit it came from. Each permission is requested only when you turn on the feature that needs it.

**Updating or uninstalling:** open Notch Island again from Applications or Spotlight to get Settings. **About** has updates, Quit and Uninstall. From 0.3.0, Notch Island tells you when a new version is out, and **Update Now** downloads, checks and installs it in one click. Permissions stay on across updates from 0.3.0 onward (releases are signed by one stable certificate); moving from 0.2.x to 0.3.0 needs them allowed once more. On 0.2.x, quit, then drag the new version into Applications and choose Replace.

Not on a notched Mac, or just curious? [Try it in your browser](https://garywu000.github.io/NotchIsland/#simulator) first.

<details>
<summary>Build from source</summary>

Needs **Xcode 27**.

```bash
git clone https://github.com/garywu000/NotchIsland.git
cd NotchIsland
make install
```

That builds the app, copies it to `/Applications` and opens it. `make run` builds and opens it without installing; `make test` runs the tests; `make dmg VERSION=0.1.0` builds the disk image.

`scripts/bundle.sh` signs ad-hoc unless it finds an Apple Development identity, and macOS forgets permission grants for ad-hoc apps on every rebuild. To keep them, add a free Apple ID in Xcode → Settings → Accounts, or set `SIGN_IDENTITY="Apple Development: …"`.
</details>

## For developers

Anything that runs a shell command can put a live activity in the notch:

```bash
notchisland run --id tests --title "Tests" -- swift test
notchisland notify --id deploy --title "Deploying" --progress 0.4
```

Install the CLI and the Claude Code and Codex hooks from Settings. It all stays local. See the [Activity API](docs/ACTIVITY-API.md).

## Privacy

Nothing you play, copy, drop or say leaves your Mac. The only network request is a once-a-day check of this repository's latest GitHub release, which you can turn off in Settings → About.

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
