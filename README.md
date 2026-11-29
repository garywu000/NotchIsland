# NotchIsland (working name)

Turns the MacBook Pro camera notch into a fluid, iPhone-style Dynamic Island: Live Activities (Now Playing, timers, calls), transient HUDs (volume, brightness, charging, AirPods), a **menu bar tray** that rescues status items hidden behind the notch (and can tuck away ones you choose), and a drag-to-notch file shelf.

Native Swift 6 / SwiftUI + AppKit. macOS 27, notched MacBook Pro.

Press **⌥⌘N** to open or close the island while typing in another app. The shortcut targets the display under the pointer when it has an island. Enable **Show floating pill on external displays** in Settings to use the Now and Shelf tabs on a second screen or in clamshell mode. The overlay hides on a display in full screen and returns when you leave it.

Drag files onto the island to collect them in Shelf. Drag a file out to attach it elsewhere, or choose AirDrop from its context menu. Open Settings or the permission guide from the menu bar icon.

## Build

```bash
make test        # unit tests (IslandCore)
make run         # build dist/NotchIsland.app and open it
make spike-nowplaying
make spike-menubar   # needs Accessibility for "NotchIslandSpikeLab"
make spike-keys
make spike-focus
```

Requires Xcode 27 / Swift 6.2+ tools. The app is not sandboxed (it needs Accessibility to read other apps' menu bar items), so it is distributed outside the Mac App Store.

**Signing.** `scripts/bundle.sh` signs ad-hoc by default; macOS then forgets Accessibility/Screen Recording grants on every rebuild. Set `SIGN_IDENTITY="Apple Development: …"` (free Apple ID added in Xcode → Settings → Accounts) to keep grants across rebuilds.

## Layout

| Path | What |
|---|---|
| `Sources/IslandCore` | Pure logic: geometry, state machine, pointer intent, settings. Unit tested. |
| `Sources/IslandPlatform` | macOS integrations behind protocols (screens, media, menu bar, telemetry). |
| `Sources/NotchIslandApp` | The agent app. |
| `Sources/SpikeLab`, `spikes/` | Milestone 0 probes. Throwaway. |
| `docs/spikes/` | Spike verdicts. |
| `docs/history/` | Design history: decisions and acceptance criteria per milestone. |

## Plan

The approved plan and its decisions are summarized in [`docs/history/m0-plan.md`](docs/history/m0-plan.md); later milestones are in [`docs/history/`](docs/history/README.md).

## License

Not chosen yet — see `docs/PUBLISHING.md` before making this repository public.
