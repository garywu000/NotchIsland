# M9.0 — signed-app audit (2026-11-29)

This is the first PR of M9. It runs the live checks left open by M7 on the signed app before any new features land.
- Machine: Mac17,2, macOS 27.
- App: `/Applications/NotchIsland.app`, built from this branch and signed with the Apple Development identity.
- Output: a Bluetooth headset (Beoplay HX).
- Data: sample data and a generated test tone only.

## Results

| Check | How | Result |
|---|---|---|
| Camera Notes hidden from capture | `notes-sample`, then `screencapture` of the notch region, compared with the Now tab | **Pass.** Notes open: the island is absent from the capture. Now tab: the island is captured. (`kCGWindowSharingState` from the window list lagged and is not a reliable check; use a capture.) |
| Notes never takes keyboard focus | Frontmost app before and after `notes-sample` | **Pass.** Chrome stayed frontmost. |
| Per-app gain | 440 Hz tone at −30 dBFS in QuickTime; `SpikeLab audio-meter` on the source and on NotchIsland's output; `app-volume:<id>:<v>` | **Pass.** Source −33.3 dBFS. Slider 0.99 gives −33.2, 0.5 gives −45.1 (−11.8 dB), 0.25 gives −57.1 (−23.8 dB). This matches the squared slider curve `PerAppVolumeCurve.linearGain` (0.5 → −12.04 dB, 0.25 → −24.08 dB). |
| Unity teardown | Slider 1.0 | **Pass.** The tap is removed and NotchIsland's output is silent. |
| Mute | `app-volume:<id>:mute` | **Pass.** Exact silence (RMS 0) with the tap kept. |
| Reset All | `app-volume:reset-all` | **Pass.** `taps=0`. |
| No false microphone use during an active tap | `SpikeLab audio-privacy` while muted | **Pass.** `MIC false` throughout. CoreAudio does list NotchIsland as running input (the tap is the aggregate's input); the privacy monitor already excludes the app itself. |
| Helper grouping | `audio-diagnostics` app list | **Fail, fixed in this PR.** See below. |
| Idle CPU, 10 min, `idle-check:on`, no taps | `ps` CPU time | **1.30%** average, 66 MB footprint (M4 baseline: 1.02%, 30 MB). A 1-min run with Now Playing live: 0.55%. See below. |
| Animation benchmark | `scripts/check-motion.py --cycles 50` (xctrace) | 6,319 swaps; **125** app hitches (48 ≥ 16 ms), worst **58.3 ms**, 2.75 s total over 53.9 s. M4 baseline: 138 hitches, worst 50 ms. Fewer hitches, but the worst one is 8 ms longer; M9c to investigate. |

## Defect fixed: helpers listed as separate apps
Chrome, Claude, Wispr Flow, Antigravity and the WebKit services run helper processes that register with NSWorkspace as background (*accessory*) apps.
- **Cause:** the owner search matched each helper against *itself* (the same bundle ID). Chrome's helper therefore showed as its own mixer row, and Chrome's slider missed the audio the helper played. WebKit services matched other instances of themselves.
- **Fix:** `HALAudioProcessBackend.bundleOwner(bundle:among:)`. A background app counts as an owner only as the parent of a *nested* bundle, never as another instance of the same bundle; regular apps always count. Helpers with no host in the bundle namespace now also try the ancestor or responsible-PID lookup.
- **WebKit services:** a WebKit service whose host can't be found is left out, as M7 intended. Adjusting a shared helper could change unrelated apps.
- **After the fix:** 18 rows, one per app. Test: `backgroundHelperIsNotItsOwnHost`.

## Idle cost: a lead for M9c
- **Where the time goes:** a 20 s `sample` shows the main cost while something is live is `MenuBarScanner.scan`. It reads every status item via Accessibility and re-runs every 10 s while the wings show an activity (`IslandController` periodic re-measure).
- **Caveat:** much of that is blocking IPC, so wall-clock samples overstate CPU.
- **Memory:** it doubled since M4. Clipboard image history and Camera Notes are the likely contributors, but this is unmeasured.
- **Plan:** M9c owns the 1.0 performance work and benchmarks the finished feature set.

## Debug command added
`SpikeLab island app-volume:<app id>:<0…1>|mute|unmute|reset` and `app-volume:reset-all`. `audio-diagnostics` now also lists each app's id, status, volume and mute, so these checks can be repeated.

## Not verified here (needs a person)
These depend on hearing, on hardware that has to be handled, or on a real call:
1. **Pops:** no audible clicks when moving a slider, muting or unmuting.
2. **Output switching:** headphones → speakers while an app is turned down; the level should stay and the audio follow.
3. **Device death:** turn the headphones off mid-playback; no stuck silence.
4. **Sleep/wake** with an app turned down.
5. **Restore after a crash:** with an app at 25%, quit NotchIsland from Activity Monitor (Force Quit); the app's audio comes back at full volume.
6. **Two apps at once** (e.g. Spotify and Chrome), each turned down independently.
7. **A real screen share** (Zoom or Meet) with Camera Notes open: the other side must not see the notes.
8. **Typing in another app** while Notes is pinned, plus the Escape, unpin and full-screen behaviour.

Not attempted: a `coreaudiod` restart (needs admin rights and interrupts all audio) and the 8-tap cap (needs 9 audio apps).
