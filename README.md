# NotchIsland

Turns the MacBook Pro camera notch into a fluid, iPhone-style island. When nothing is happening it's invisible. When something is, it grows out of the notch with springy, interruptible motion and shows what matters: music, timers, meetings, pop-ups, and the menu bar icons macOS hides behind the notch.

Native Swift 6 / SwiftUI + AppKit. Built for macOS 27 on notched MacBook Pros, with an optional floating pill on external displays.

## Features

**Live activities** (stay in the island while they run)
- **Now Playing** from browsers and music apps: artwork, a live waveform, and an Apple-style expanded player with scrubbing and AirPlay.
- **Timers** with pause and resume.
- **Next meeting** from Calendar, with a "Starts in 2 min · Join" button for Zoom, Meet, Teams, Webex and Slack huddle links.
- **Coding agents and scripts**: Claude Code and Codex hooks, plus a `notchisland` CLI and URL scheme, show "working 12m", "waiting for approval" or "Tests passed ✓". See [docs/ACTIVITY-API.md](docs/ACTIVITY-API.md).
- **Mic, camera and screen-recording indicator** that names the app using them.
- **Keep Awake** with the time left.

**Pop-ups** (bloom, then settle back)
- Volume and brightness, replacing the system HUD (you can hand the keys back to macOS).
- Charging, fully charged, low battery, AirPods connected with battery level, input-source switch.

**Tools in the expanded island**
- **Menu bar tray**: reach every status item hidden behind the notch, and optionally tuck away icons you choose. They all come back on quit or crash.
- **Shelf**: drop files, images, text or links onto the notch, then drag them out again (several at once), AirDrop or share them. Survives relaunch.
- **Clipboard history**: the last 30 copies, with pins. Password-manager items are skipped.
- **Screenshot inbox**: new screenshots are draggable right away, and unkept ones go to the Trash after a week (never deleted outright).
- **Camera mirror** and **Camera Notes**: a teleprompter right under the lens during calls, hidden from screen recordings.
- **Per-app volume**: turn down one app without touching the others.
- **Quick controls**: Focus, Dark Mode, Mute Mic.
- **System stats**: CPU, memory, network and battery time on hover.

Press **⌥⌘N** to open or close the island without leaving the app you're typing in. Hover to peek, click to pin it open, click anywhere else to close.

## Requirements

- A MacBook Pro with a notch, running **macOS 27** or later.
- **Xcode 27** (Swift 6.2+) to build.

## Build and run

```bash
make test      # unit tests
make run       # build dist/NotchIsland.app and open it
make install   # copy the app to /Applications
```

**Signing.** `scripts/bundle.sh` signs ad-hoc unless it finds an Apple Development identity. With ad-hoc signing, macOS forgets permission grants on every rebuild. Add a free Apple ID in Xcode → Settings → Accounts, or set `SIGN_IDENTITY="Apple Development: …"`, to keep them.

There are no notarized release builds yet. Build from source, or right-click the app and choose **Open** the first time.

## Permissions

NotchIsland asks for each permission only when you turn on the feature that needs it, and explains it first.

| Permission | Used for |
|---|---|
| Accessibility | Reading and clicking menu bar items, the volume/brightness keys, pasting from clipboard history |
| Calendars | Next meeting and Join links |
| Camera | Camera mirror (video is never recorded) |
| Audio capture | Per-app volume (audio is processed in place, never stored) |
| Bluetooth | AirPods and headphone pop-ups |
| Automation | Now Playing for Spotify, Music and QuickTime, and the Dark Mode toggle |
| Focus status | Showing whether a Focus is on |

Everything runs on your Mac. NotchIsland makes no network requests.

## Private APIs

NotchIsland isn't sandboxed and isn't meant for the Mac App Store. A few features rely on private macOS interfaces, each with a fallback:

- **MediaRemote** (system Now Playing), read through a small helper. Browsers and some players have no public API. Spotify, Music and QuickTime fall back to AppleScript.
- **CGS spaces**, to keep the island in place while you swipe between desktops.
- **CABackdropLayer / CAFilter**, for the blur next to the island.
- **DisplayServices**, to set built-in display brightness.

These can break with any macOS update.

## Project layout

| Path | What |
|---|---|
| `Sources/IslandCore` | Pure logic: geometry, state machine, pointer intent, activities, settings. Unit tested. |
| `Sources/IslandPlatform` | macOS integrations behind protocols (media, menu bar, audio, calendar, telemetry). |
| `Sources/NotchIslandApp` | The app: panel, silhouette, views, motion. |
| `Sources/MediaRemoteHelper` | The Now Playing helper. |
| `Sources/SpikeLab`, `spikes/` | Early feasibility probes. |
| `docs/HANDOFF.md` | Architecture, debugging and live-check notes for contributors. |
| `docs/history/` | Design history: decisions and acceptance criteria per milestone. |

## How it was built

Each milestone was planned, built and reviewed by three AI models working together, with a human setting direction and testing on real hardware. Claude planned, designed, integrated and tested. Gemini wrote independent plans, acceptance tests and visual QA. Codex built backend pieces and reviewed every pull request. The decisions are summarized in [docs/history/](docs/history/README.md).

## License

[GPL-3.0](LICENSE).

NotchIsland is not affiliated with or endorsed by Apple. "Dynamic Island" and "MacBook Pro" are trademarks of Apple Inc.
