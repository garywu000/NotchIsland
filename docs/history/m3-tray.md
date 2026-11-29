# M3 — menu bar tray and tucked icons

## Scope
A Menu Bar tab that lists the status items hidden behind the notch, opt-in tucking of chosen icons, timer pause/resume, "Fully Charged" / "Not Charging" pop-ups, and lifecycle/permission test seams.

## Who built what
- Codex: menu bar scanner, menu bar service, power watcher, tests.
- Gemini: design review, Menu Bar tab views, 17 acceptance tests, visual QA.
- Claude: tray controller (scan, open, divider, remembered tucked set), integration, review fixes on the controller side.

## Decisions
- Tucking uses a divider status item the user ⌘-drags; turning Tuck off, quitting or crashing returns every icon.
- Scanner ids stay stable across scans; ambiguous identities invalidate remembered membership instead of guessing (an id must never point at another app's icon).
- Scans report completeness; partial scans keep last-known rows and offer retry. Tucking is still allowed on partial scans because macOS 27 reports partial scans in normal use.
- Without Accessibility, tucked icons are untucked automatically and a status-menu recovery item exists.
- Charger state survives missing telemetry readings so pop-ups aren't repeated; follow-up #7: "Not Charging" is only believed after a 30 s grace, because macOS briefly reports it while a charger negotiates.
- Input-source pop-up only for a real, user-initiated keyboard switch (not on every app switch).

## Acceptance
1. The Menu Bar tab lists the hidden items with icons; clicking one opens its real menu.
2. Tuck on → chosen icons leave the bar and appear under Tucked; off or quit → they return.
3. Timer pause/resume works; a paused timer leaves compact after 30 s.
4. `swift test` green.
