# NotchIsland — handoff (end of Milestone 3, 2026-11-27)

A native macOS app (Swift 6, SwiftUI + AppKit, macOS 27) that turns the 14" MacBook Pro camera notch into an iPhone-style Dynamic Island. Repo: `garywu000/notch-island` (private). `main` is green: **203 tests pass** (`swift test`), CI runs `swift test` + `swift build` on every PR.

Read this file first, then `README.md`, then the task folder of the milestone you're touching under `.multimodel/tasks/`.

---

## Milestone 4 update

The M4 branch implements the file shelf, live Settings, onboarding, ⌥⌘N and an optional floating pill on each external display. The MacBook keeps the Menu Bar tab and its divider. Every display shares the same timer and file shelf. Full-screen Spaces hide their panel and release its input handling. Live activities resume on return to the desktop.

The idle hardware notch now draws zero overlay pixels. Flush compact wings omit the rim. On the 14-inch MacBook at 2× backing scale, the compact fill ends at the 64-pixel boundary reported by AppKit. The live checks covered native full-screen entry and exit, focus during pinning, shortcut registration and callback delivery, virtual external-display connection and removal, and Quick Look and file-URL transfer with a sample file. All 217 automated tests passed. Fifty open/close cycles preserved focus.

The motion check uses Instruments’ Hitches and Points of Interest instruments. The benchmark alternates the compact and expanded Now Playing views 50 times and reverses ten opens in flight. It verifies the presentation after each close and counts app-attributed display swaps inside the marked interval. The release build uses compositor-driven waveform bars and settles them to their paused height over 320 ms. The debug sample and idle checks preserve live media updates underneath and restore the active track when the check ends.

On the 14-inch MacBook Pro, the original release renderer recorded 359 app-attributed hitches over 50 cycles. The final build recorded 145 over the same 50-cycle workload, including 19 at or above 16 ms. Total hitch time dropped from 3,163 ms to 1,421 ms, and the longest hitch dropped from 83 to 67 ms. The zero-hitch target remains open.

On pause, window captures showed the waveform move through intermediate heights before all four bars settled. On collapse to bare hardware, the silhouette stayed opaque within seven pixels of the bezel boundary and cleared at rest. The ten-minute idle run before the collapse adjustment averaged 1.02% CPU with a final memory footprint of 30 MB. The memory target was met and the CPU target remains open. Live playback returned when the idle check ended.

With Xcode selected and `DebugCommands` enabled in the running app, record a fresh trace or analyze an existing trace directory:

```bash
swift build --product SpikeLab
python3 scripts/check-motion.py --spike .build/debug/SpikeLab
python3 scripts/check-motion.py --analyze /path/to/trace-directory
```

The follow-up profile found Core Graphics shading and backing-store draws on the main thread during transitions. The menu-bar and artwork masks now reuse alpha textures, the rim uses a flat stroke below the bezel, and ordinary pointer samples skip SwiftUI animation transactions. A comparable 50-cycle run recorded 138 hitches and a 50 ms maximum. The zero-hitch target remains open.

The Shelf keeps drag routing on a native AppKit panel in the ordinary desktop Space. The panel appears only during a press that moves into the drop area. The active drag session supplies file URLs, and the Shelf adds only unique references while Quick Look thumbnails load.

The handoff below records the earlier M3 baseline and M4 plan.

## 1. Status

| Milestone | What | State |
|---|---|---|
| M0 | Package, bundling, spikes (Now Playing, menu bar AX, key takeover, Focus) | ✅ merged (PR #1) |
| M1 | Island panel, silhouette with ears, hover/click/swipe interaction, iPhone-matched motion, neighbour blur, sticky across Spaces | ✅ merged (PR #2) |
| M2 | Live activities (Now Playing, timer, meetings), pop-ups (volume/brightness takeover, charging, low battery, AirPods bloom, input source, Timer Done) | ✅ merged (PR #3) |
| M2.1 | Now Playing two-wing layout fix, AirPods ⇄ Now Playing morph | ✅ merged (PR #4) |
| M3 | Menu bar tray (hidden icons), tucking via a divider, timer pause/resume, charger states, Pinyin pop-up fix | ✅ merged (PR #5) |
| **M4** | **File shelf, Settings, onboarding, global shortcut, external-display pill, follow-ups** | **⏭ next — see §5** |

## 2. Architecture (where things live)

```
Sources/IslandCore/        Pure logic, no AppKit/SwiftUI. Fully unit tested.
  NotchGeometry.swift      notch rect from NSScreen aux areas; wing clearance (compactStyle)
  Interaction.swift        IslandStateMachine: inputs → presentation + effects (timers, haptics).
                           Rules R1–R14 (M1 contract), T1–T7 + amendments A3–A5 (M2 contract)
  IslandLayout.swift       target shape per presentation (idle/anticipation/compact/expanded/transient)
  ActivityCenter.swift     which live activity owns the compact slot (priority rules)
  Activities.swift         SHARED value types: NowPlayingInfo, TimerInfo, CalendarEventInfo, LiveActivity,
                           TransientEvent/Kind (+ islandWidth/tier/acceptsClicks/extraHeight)
  MenuBarLayout.swift      status-item classification (hidden behind «, under notch, tucked)
  Tray.swift               SHARED: TrayItem, TrayPlacement
Sources/IslandPlatform/    macOS services behind small APIs, each degrades silently without permission
  NowPlayingService        runs the MediaRemote helper inside /usr/bin/perl, streams NowPlayingInfo
  HUDKeyService            event tap that takes over volume/brightness keys (needs Accessibility)
  OutputVolume, DisplayBrightness, PowerWatcher, BluetoothWatcher, InputSourceWatcher, CalendarService
  MenuBarScanner/Service   AX scan of status items, open an item (AXPress/AXShowMenu)
  TuckDivider              the "│" NSStatusItem that widens to tuck icons
  StickySpace              PRIVATE CGS space so the island stays put during 3-finger Space swipes
Sources/MediaRemoteHelper/ ObjC dylib loaded into /usr/bin/perl (MediaRemote is blocked for normal apps
                           since macOS 15.4; see docs/spikes/now-playing.md). JSON lines on stdout.
Sources/NotchIslandApp/
  main.swift               AppDelegate: status menu, creates/destroys the island per notched display
  IslandController         owns the state machine, the NSPanel, event monitors, timers, hit-testing,
                           motion (per-axis springs), menu-bar scans → compact style
  ActivityHub              owns the services, ActivityCenter, timer, calendar access; app-lifetime
  TrayController           Menu Bar tab model: scan, open, divider, tucking (remembered tucked set)
  IslandRootView           all drawing: silhouette, neighbour blur, compact/expanded/transient content
  ConnectionMorphView      AirPods ⇄ Now Playing morph;  DeviceConnectedView  AirPods bloom
  Activities/*             views written by Gemini (Now tab, compact views, pop-ups, Menu Bar tab)
  DebugBridge              opt-in debug commands (see §4)
Sources/SpikeLab/          probes + `SpikeLab island <cmd>` to drive a running app
```

**Rules the code relies on (don't break them):**
- The panel never becomes key (never steals typing) and only takes clicks inside the drawn silhouette (`IslandController.isOnIsland`). Passive pop-ups are click-through.
- The island never covers menu bar icons in compact: no measured clearance → **chin** layout. On this Mac background apps never answer AX, so the « overflow button bounds the right side.
- Shape sizes come only from `IslandLayout`; views never resize the window.
- Private APIs (CGS spaces, CABackdropLayer, MediaRemote) are resolved at runtime with fallbacks.
- Screenshots for review use the debug backdrop + `sample-track`: never send the user's real screen or media to another model.

## 3. Build, run, test

```bash
make test          # swift test (IslandCoreTests + IslandPlatformTests)
make app           # dist/NotchIsland.app, signed automatically with the valid "Apple Development" identity
make install       # copy it to /Applications and restart it there (Launch at login uses this copy)
open dist/NotchIsland.app
```
- Signing: `scripts/bundle.sh` picks the first **valid** Apple Development identity, so Accessibility grants survive rebuilds. (The WWDR G3 intermediate is installed on this Mac.)
- Permissions the app uses: Accessibility (keys, menu bar), Calendar (opt-in in the Now tab), Bluetooth, Automation (fallbacks).
- Signed builds keep Accessibility across rebuilds; if it ever stops working, remove and re-add NotchIsland in System Settings → Privacy & Security → Accessibility.
- M6 Focus status uses `INFocusStatusCenter` and the bundle's `NSFocusStatusUsageDescription`; authorization is requested on the Focus control's first configured tap. The macOS 27.2 SDK headers do not specify an entitlement requirement. Verify authorization with the signed app before adding any capability (including `com.apple.developer.usernotifications.communication`). Dark Mode uses the existing Apple Events permission, with its usage description updated for the control.
- M6 capture monitoring uses CoreAudio and CoreMediaIO property listeners. The mirror's device UID is excluded when idle before mirror activation. Existing external capture on that device remains indicated with its original likely attribution and a possible shared-mirror label until the mirror stops. CoreMediaIO reports device-wide activity and cannot detect external clients joining or leaving the shared camera during the mirror session. System screen recording is reported only when AX exposes the exact `Stop Recording` status-item title. That title and the idle CPU budget still need a live signed-app check.

## 4. Debugging a running app

`defaults write dev.notchisland.app DebugCommands -bool YES` once, then:
```bash
swift run SpikeLab island <command>
```
`pin` · `close` · `hover` · `anticipate` · `tab:now|menuBar|shelf` · `backdrop-on|backdrop-dark|backdrop-off` · `sample-track[:paused]` · `sample-off` · `timer:300` · `timer-pause` · `timer-cancel` · `transient:volume|brightness|charging|battery|low|bluetooth|input|done|full|hold` · `wings:L:R` · `chin-on|chin-off` · `diagnostics` (→ `defaults read dev.notchisland.app LastDiagnostics`) · `tray-scan` (→ `LastTrayScan`).

M6 preview commands: `wings:<l>[:<r>]` / `wings-auto` preview or clear a forced compact layout; `privacy-sample:mic|camera|both|anon|off` (anon = unattributed mic), `controls-sample`, and `sample-off` to return to live state. Controls in sample mode do not execute system actions.
Screenshots: `screencapture -x -R 416,0,680,360 out.png` (pt region around the notch).

## 5. Milestone 4 — what's left

From the approved plan (`.multimodel/tasks/20261127-notch-island-plan/03-synthesis.md`, Milestone 4) plus follow-ups:

1. **File shelf** (Shelf tab, currently a placeholder): drag files onto the notch → the island blooms into a drop zone (state machine has room for a `dropTarget` presentation; add it with tests); holds file references with Quick Look thumbnails (`QLThumbnailGenerator`); drag out to any app (`NSItemProvider`/file promises); AirDrop (`NSSharingService(named: .sendViaAirDrop)`); clear/remove items. Drag-approach detection: watch `NSPasteboard(name: .drag)` only while a mouse button is down.
2. **Settings window** (SwiftUI, opened from the status menu): hover-open delay, which pop-ups to show, hand volume/brightness keys back to macOS, Now Playing on/off, launch at login (`SMAppService.mainApp`), tuck controls, reset divider.
3. **Onboarding**: first launch explains each permission before asking; live permission status.
4. **Global shortcut** to toggle the island (e.g. ⌥⌘N) — must not need the panel to become key.
5. **External displays**: optional floating pill on non-notched screens (today the island only exists on the notched display).
6. **Follow-ups from reviews**: PowerWatcher `isCharged` telemetry gaps (M3 r2 #7); TrayController integration tests via a service seam (M3 r2 #8); re-validate in-flight tray scans on display changes (M3 r2 #4); helper-crash / permission-revocation lifecycle tests (M2 #14).
7. Before going public: `docs/PUBLISHING.md` (license, name, history scrub of `.multimodel/` logs).

Acceptance for M4: drop a Finder file on the notch → it appears in Shelf with a thumbnail, drags out into Mail; Settings changes apply live; first launch shows onboarding once; shortcut toggles the island without stealing focus; all tests green.

## 6. How work was run (optional to keep)

The `.multimodel/` folder records every milestone: request, two independent plans, design + review decisions, contract, tickets/receipts, visual QA, review rounds with responses. The local Codex wrapper `.multimodel/bin/codex` (not committed) pinned: `chatgpt-web/gpt-6.2-sol`, `model_reasoning_effort="high"`, the "Codex Native2" plugin, `--approve-for-me`. If you're Codex working directly, you don't need the wrapper.

Conventions: Swift 6 strict concurrency; tests with Swift Testing; one feature branch + PR per milestone; commits authored with the GitHub no-reply address (already set in this repo's git config); don't commit screenshots of the user's real screen.
