# M7 — Camera Notes and per-app volume

## Request
Camera Notes (a teleprompter right under the camera) shouldn't take an obvious spot day to day, but should move forward when a meeting is detected. Per-app volume must "not cause extra problems": audio may never be left broken, muted or rerouted after a crash, device change or quit.

## Decisions
- A `MeetingDetector` promotes Notes into the tab bar shortly before and during a calendar meeting, or when a call app uses the microphone, or camera and mic are both active; short mic flickers are held through.
- Camera Notes stays pinned open while you type in another app, never takes keyboard focus (editing happens in a separate window), and is hidden from screen recordings and screen sharing while open.
- Agenda text is cleaned of meeting-provider join blocks.
- Per-app volume uses CoreAudio process taps behind an `AudioProcessBackend` seam: no tap at 100 %, a tap only below 100 % or when muted, torn down immediately on return to 100 %. Never changes the system default output device; never creates a tap at launch; no boost, EQ or rerouting.
- A perceptual volume curve (0 → 0, 1 → 1, midpoint below linear).
- The tap is gated by a live probe on the target Mac before the feature was built on it.
- "Reset App Volumes" in the status menu restores everything in one click.

## Acceptance
- Unit tests for the detector, agenda cleaner, state machine stay-open rule, volume curve, settings migration, the audio IO proc (ramp, mute, pass-through, channel mapping) and the volume service lifecycle.
- Live: lowering one app leaves others untouched with no pops; switching output device keeps the level; `kill -9` while an app is muted returns its audio to 100 % at once; sleep/wake leaves no silent output; no false microphone indicator.
- All existing tests green; no idle CPU regression.
