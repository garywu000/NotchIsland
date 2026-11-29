# M1 — the invisible island

## Scope
Notch geometry and wing clearance, the interaction state machine with the priority arbiter and pointer-intent engine, the `NSPanel` host with shape-only hit-testing, full-screen policy, Spaces, and the silhouette with ears, springs, hover/click/swipe and haptics.

## Who built what
- Claude: design, contract, panel, silhouette, views, motion, debug bridge, menu bar scanner.
- Codex: `IslandCore` state machine (rules R1–R14), layout, wing clearance, menu bar classification, unit tests.
- Gemini: design review (16 points, 13 accepted), 55 acceptance tests written from the contract alone, two rounds of visual QA.

## Decisions
- Interaction follows amendment A2 in [m0-plan.md](m0-plan.md): hover dwell opens and leaving closes; a click pins open until a click elsewhere.
- Motion matched to the iPhone: per-axis springs, target-aware collapse, an untinted neighbour blur sweeping outward, press squish, content motion blur.
- The panel lives in a private window-server space above all desktops so it doesn't slide away during a three-finger desktop swipe.
- A backwards clock is treated as a first sample (found by an acceptance test).
- Default wing padding raised from 6 to 12 pt after visual QA.
- Private APIs (sticky space, backdrop blur) are looked up dynamically and have fallbacks.

## Accepted when
- `swift test` 87/87.
- Visual QA round 2 findings all fixed.
- Codex review round 2 addressed: conservative hit shape during transitions, verified sticky space, safe clearance on app switch.

Left for manual checking: a real three-finger swipe, real trackpad hover/swipe, haptics, live Accessibility clearance.
