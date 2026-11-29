# M0 — plan and spikes

## Request
Turn the MacBook Pro camera notch into an iPhone-style Dynamic Island: fluid, natural motion, Live Activity–style content, and a way to reach the menu bar status items that macOS hides behind the notch. New, private repository, prepared to go public later.

## How the plan was made
Claude and Gemini each wrote a plan independently; Claude merged them into one plan with a decision table, Codex reviewed it twice, and the owner answered the open questions before building started.

## Key decisions
| Decision | Rejected alternative | Why |
|---|---|---|
| Three layers: `IslandCore` (pure, tested), `IslandPlatform` (macOS integrations behind protocols), the app | One app target | The state machine, geometry and intent logic stay testable with `swift test`. |
| One fixed-size, borderless, non-activating `NSPanel`; never animate the window frame; hit-test the shape only | Resizing the window per state | Window resizes are where other notch apps get janky. |
| Pure event → effects state machine with an injected clock and a priority arbiter | Separate arbiter plus view state | Models pop-up preemption and restore explicitly; fully testable. |
| Activity data as a closed enum in Core; views mapped in the app layer | A protocol returning `AnyView` | Keeps Core free of SwiftUI. |
| SwiftUI's native springs and an `Animatable` silhouette; a custom display-link engine only if profiling demands it | Custom spring engine from day one | Less code; SwiftUI springs keep velocity when retargeted. |
| Silhouette with concave "ears" flowing out of the bezel | Plain rounded rectangle | Reads as hardware, not a black box. |
| Wing clearance: compact wings never cover visible menu bar items; on a crowded bar they become a "chin" under the notch | Fixed-width wings | A crowded menu bar reaches right up to the notch. |
| Pointer intent: velocity gate, dwell, exit hysteresis | Raw hover rectangle | Avoids accidental pop-outs. |
| Menu bar discovery through Accessibility (`AXExtrasMenuBar`), click with `AXPress` | `CGWindowList` discovery | On macOS 27 status items are not listed as windows to an unprivileged process. |
| System items (battery, Wi-Fi, volume…) drawn natively in SwiftUI | Capturing every icon | Crisp, animatable, no Screen Recording permission. |
| Spikes first for every unproven macOS 27 integration | Spiking each feature when reached | Dead ends found in week one. |
| SwiftPM only, plus `scripts/bundle.sh` to assemble and sign the app | XcodeGen | Text-only, merge-friendly, builds in a sandbox. |
| Stable code signing for local builds | Ad-hoc signing | Permission grants survive rebuilds. |
| macOS 27, built-in notched display first | Supporting older systems | Testing many OS versions isn't worth it yet. |
| No code from GPL notch projects; ideas only | Forking one | Keeps the license choice open. |

## Owner's answers (amendments)
- **A1** Tucking chosen menu bar icons into the island is in v1, opt-in per icon, with guaranteed teardown.
- **A2** Two open modes. *Hover-open*: dwell ≥ 300 ms opens; leaving (outside a 12 pt margin) closes after 150 ms; fast transit never opens. *Click-open*: a click opens and stays open; a click anywhere else closes.
- **A3** System Now Playing is required (some players have no scripting dictionary and browser media has no per-app API); AppleScript is the fallback for apps that have one.
- **A5** Ready for public from day one: GitHub no-reply commit address, no secrets, license chosen before publishing (`docs/PUBLISHING.md`).

## Spike outcomes
| Area | Result | Decision |
|---|---|---|
| Now Playing | Direct MediaRemote blocked; a perl-hosted MediaRemote helper works | Ship the helper, AppleScript fallback |
| Menu bar | Accessibility lists every item; macOS 27 has its own overflow; `AXPress` opens a hidden item's menu | Tray reaches system-hidden items; pure `MenuBarLayout.classify` with tests |
| Volume/brightness HUD | An active event tap swallows the keys with no system pop-up | Full HUD replacement, with a setting to hand keys back; the tap dies with the process |
| Focus | Reading Focus state needs Full Disk Access | Opt-in only |

## How we'd know it works (plan-level acceptance)
1. `swift test` covers geometry, state transitions (preemption/restore, rapid reversal), pointer intent (transit > 500 pt/s doesn't open; dwell does) and settings round-trip.
2. Idle island is invisible (screenshot with the app running vs. quit differs by < 1 % of pixels) and doesn't block clicks next to the notch.
3. 0 hitches over 50 expand/collapse cycles at 120 Hz; idle < 0.5 % CPU and < 60 MB.
4. Now Playing updates within 250 ms; our HUD within 50 ms of a volume key.
5. The tray lists every hidden status item and opens its real menu.
6. Quitting or force-killing restores every menu bar item.
