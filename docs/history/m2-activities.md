# M2 — live activities and transient pop-ups

## Scope
Now Playing, a replacement volume/brightness HUD, charging / low battery / AirPods / input-source pop-ups, a timer, the next calendar meeting, and the single-wing compact layout.

## Who built what
- Claude: design, shared types, contract and amendments, the Now Playing helper (Codex declined that part as an entitlement workaround), integration.
- Codex: `ActivityCenter` and the transient rules in the state machine; HUD key takeover, volume/brightness control, power/Bluetooth/input-source watchers, calendar.
- Gemini: design review (17 points), every activity view, visual QA (12 findings).

## Decisions
- Contract amendments: per-kind widths and priority tiers (A3); the AirPods bloom grows sideways (A4); clicking "Timer done" dismisses it (A5).
- Card height is measured from the content (176–330 pt) rather than fixed.
- No double HUD: macOS's own pop-up stays until our key takeover is active.
- The key tap only runs while an island is visible; `isActive` is true only while the tap exists, is enabled and Accessibility is trusted. Volume-up while muted unmutes; if a write fails the key passes through.
- Join links only for https hosts that are, or are subdomains of, known meeting providers (look-alike hosts rejected by tests).
- Calendar ignores all-day, cancelled and declined events.
- Low-battery alerts at the 20, 10 and 5 % crossings.
- Follow-up (#4): the AirPods ⇄ Now Playing change is a true morph with springs, not a cross-fade.

## Acceptance
1. Browser and music-app playback → artwork and moving waveform within 1 s; controls and scrubbing work.
2. Volume/brightness keys → our HUD within 50 ms, no system pop-up.
3. Charger, input-source and AirPods pop-ups appear.
4. A running timer wins over Now Playing; finishing shows "Timer done".
5. A meeting 10 min ahead shows "in 10m" and a Join button.
6. All three compact layouts render every activity with nothing under the camera.
7. `swift test` green (136 core + 9 platform at merge).
