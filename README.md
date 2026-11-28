# NotchIsland (working name)

Turns the MacBook Pro camera notch into a fluid, iPhone-style Dynamic Island: Live Activities (Now Playing, timers, calls), transient HUDs (volume, brightness, charging, AirPods), a **menu bar tray** that rescues status items hidden behind the notch (and can tuck away ones you choose), and a drag-to-notch file shelf.

Native Swift 6 / SwiftUI + AppKit. macOS 27, notched MacBook Pro.

> Status: **Milestones 0–3 done** (island, motion, live activities, pop-ups, menu bar tray). **Start with [`docs/HANDOFF.md`](docs/HANDOFF.md)** for the current state, architecture and the Milestone 4 plan.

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
| `.multimodel/tasks/` | Planning trail: request, both independent plans, merged plan. |

## Plan

The approved plan is [`.multimodel/tasks/20261127-notch-island-plan/03-synthesis.md`](.multimodel/tasks/20261127-notch-island-plan/03-synthesis.md).

## License

Not chosen yet — see `docs/PUBLISHING.md` before making this repository public.
