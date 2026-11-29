# M6 — privacy indicator and quick controls

## Scope
- **Privacy indicator**: which app is using the microphone, camera or screen recording, shown in compact and as a pop-up.
- **Quick controls**: Do Not Disturb/Focus, Dark Mode, Keep Awake, Mute Mic and related toggles from the island.

## Who built what
Codex: `PrivacyMonitor`, `QuickControlsService`, wiring. Gemini: views. Claude: design, contract, integration, polish.

## Decisions from two review rounds
- Microphone use only counts when a process is running input on a physical device; aggregate devices are inspected through their sub-devices, and unknown cases are reported as "unattributed" rather than dropped.
- Microphone and camera attribution are shown separately ("Zoom · Microphone", "Camera on (likely …)"); the camera app is only ever "likely".
- Mute state is tri-state (muted / unmuted / unknown); the button is disabled when unknown, and "Muted" is only shown after a confirmed readback.
- Muting by zeroing the volume writes a recovery record only after a confirmed change, and restores at launch only if the volume is still zero.
- Failed device registrations are retried and surface "Some devices can't be monitored".
- Keep Awake keeps ownership if releasing the power assertion fails and retries with backoff.
- Permission states are re-checked when the Now tab appears and before acting on a tap.
- Follow-ups (#13): system sounds no longer trigger the microphone pop-up.

## Accepted when
Both review rounds addressed, visual QA passed, `swift test` green.
