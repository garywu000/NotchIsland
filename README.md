<p align="center">
  <img src="docs/assets/hero.svg" alt="NotchIsland: the MacBook notch grows into a music player, then a timer, then disappears" width="100%">
</p>

<p align="center">
  <b>The notch on your MacBook Pro is a black bar that does nothing.<br>NotchIsland turns it into a living, iPhone-style island.</b>
</p>

<p align="center">
  <a href="https://github.com/garywu000/NotchIsland/actions/workflows/ci.yml"><img src="https://github.com/garywu000/NotchIsland/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-27%2B-111?style=flat" alt="macOS 27+">
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat&logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-2563eb?style=flat" alt="GPL-3.0"></a>
  <img src="https://img.shields.io/badge/network%20requests-0-16a34a?style=flat" alt="Zero network requests">
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-it-does">What it does</a> ·
  <a href="#make-it-yours">For developers</a> ·
  <a href="#privacy">Privacy</a>
</p>

---

When nothing is happening, NotchIsland is invisible. When something is, it grows out of the notch with springy, interruptible motion, shows you exactly what matters, and gets out of the way.

- **It's alive.** Music, timers, meetings, coding agents and builds live in the notch while they run.
- **It's useful.** Drop files on it, grab your last copy, reach the menu bar icons the notch was hiding.
- **It's yours.** Everything runs on your Mac. No account, no telemetry, no network requests at all.

## What it does

### Live in the notch

| | |
|---|---|
| 🎵 **Now Playing** | Artwork and a live waveform for any browser or music app. Expand it for an Apple-style player with scrubbing and AirPlay. |
| ⏱️ **Timers** | Start one from the island or by voice: *"Hey Siri, set a 5 minute Notch Island timer."* The notch glows while Siri listens. |
| 📅 **Next meeting** | *"Starts in 2 min · Join"*, one click into Zoom, Meet, Teams, Webex or a Slack huddle. |
| 🤖 **Coding agents** | Claude Code and Codex show *working 12m*, *waiting for approval* or *Tests passed ✓*, so you can look away. |
| 🎙️ **Privacy indicator** | Names the app using your mic, camera or screen recording. |
| ☕ **Keep Awake** | Stops your Mac from sleeping, with the time left in view. |

### Pop-ups that bloom and settle back

Volume and brightness (replacing the system HUD) · charging and low battery · AirPods connected, with battery level · input-source switches.

### Tools, one hover away

| | |
|---|---|
| 🗂️ **Menu bar tray** | Every status icon hidden behind the notch, back within reach. Tuck away the ones you don't need; they all return on quit. |
| 📥 **Shelf** | Drop files, images, text or links on the notch. Drag them out later, several at once, or AirDrop them. |
| 📋 **Clipboard history** | Your last 30 copies, with pins. Password-manager items are never saved. |
| 📸 **Screenshot inbox** | New screenshots are ready to drag. The ones you don't keep go to the Trash after a week. |
| 🪞 **Camera mirror + Notes** | Check how you look, or read a teleprompter right under the lens. Hidden from screen recordings. |
| 🔊 **Per-app volume** | Turn down one app without touching the rest. |
| 🌗 **Quick controls** | Focus, Dark Mode, Mute Mic. Plus CPU, memory, network and battery stats on hover. |

Press **⌥⌘N** to toggle the island from anywhere and **⌥⌘M** for the mirror. Hover to peek, click to pin it open.

## Install

You need a **MacBook Pro with a notch** on **macOS 27** or later, and **Xcode 27** to build. External displays can get an optional floating pill.

```bash
git clone https://github.com/garywu000/NotchIsland.git
cd NotchIsland
make install        # builds the app and copies it to /Applications
```

A short onboarding asks for each permission only when you turn on the feature that needs it.

<details>
<summary><b>Signing, and why permissions reset on rebuild</b></summary>

`scripts/bundle.sh` signs ad-hoc unless it finds an Apple Development identity, and macOS forgets permission grants for ad-hoc apps on every rebuild. Add a free Apple ID in Xcode → Settings → Accounts, or set `SIGN_IDENTITY="Apple Development: …"`, to keep them.

There are no notarized release builds yet. `make run` builds and opens the app without installing it; `make test` runs the unit tests.
</details>

## Make it yours

Anything that can run a shell command can put a live activity in the notch:

```bash
notchisland run --id tests --title "Tests" -- swift test       # live while it runs, then passed or failed
notchisland notify --id deploy --title "Deploying" --progress 0.4
```

Turn on the Claude Code and Codex hooks in Settings and your agents report in on their own. There's also a `notchisland://` URL scheme. Everything stays local: the CLI talks to the app with `open -g`, never over a network. See the [Activity API](docs/ACTIVITY-API.md).

## Privacy

NotchIsland makes **no network requests**: there is no networking code in it. Nothing you play, copy, drop or say leaves your Mac.

<details>
<summary><b>Every permission, and what it's for</b></summary>

| Permission | Used for |
|---|---|
| Accessibility | Reading and clicking menu bar items, the volume and brightness keys, pasting from clipboard history |
| Calendars | Next meeting and Join links |
| Camera | Camera mirror (video is never recorded) |
| Audio capture | Per-app volume (audio is processed in place, never stored) |
| Bluetooth | AirPods and headphone pop-ups |
| Automation | Now Playing for Spotify, Music and QuickTime, and the Dark Mode toggle |
| Focus status | Showing whether a Focus is on |
</details>

<details>
<summary><b>Private APIs</b></summary>

NotchIsland isn't sandboxed and isn't meant for the Mac App Store. A few features use private macOS interfaces, each with a fallback, and any macOS update can break them:

- **MediaRemote** for system-wide Now Playing, read through a small helper (Spotify, Music and QuickTime fall back to AppleScript).
- **CGS spaces**, to keep the island in place while you swipe between desktops.
- **CABackdropLayer / CAFilter**, for the blur beside the island.
- **DisplayServices**, to set the built-in display's brightness.
</details>

## Under the hood

Native **Swift 6**, **SwiftUI** and **AppKit**. No Electron, no web views, no dependencies.

| Path | What |
|---|---|
| `Sources/IslandCore` | Pure logic: notch geometry, the state machine, pointer intent, activities, settings. Unit tested. |
| `Sources/IslandPlatform` | macOS integrations behind protocols: media, menu bar, audio, calendar, Siri. |
| `Sources/NotchIslandApp` | The app: the panel, the silhouette, views and motion. |
| `Sources/MediaRemoteHelper` | The Now Playing helper. |
| `docs/HANDOFF.md` | Architecture, debugging and live-check notes for contributors. |

**How it was built.** Each milestone was planned, built and reviewed by three AI models working as a team, with a human setting direction and testing on real hardware: Claude planned, designed and integrated, Gemini wrote independent plans, acceptance tests and visual QA, and Codex built backend pieces and reviewed every pull request. The decisions behind each milestone are in [docs/history](docs/history/README.md).

## License

[GPL-3.0](LICENSE). Contributions welcome.

<sub>NotchIsland is not affiliated with or endorsed by Apple. "Dynamic Island" and "MacBook Pro" are trademarks of Apple Inc.</sub>
