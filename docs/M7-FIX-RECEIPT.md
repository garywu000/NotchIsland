# M7 review fix receipt — 2026-11-28

Reviewed Gemini's twelve findings against the implementation at `2ae17c7` and the merged M7 contract. All three previously failing Gemini acceptance tests pass with their original assertions. The production gate remains enabled and the intentionally supported 48 kHz tap / 44.1 kHz aggregate resampling path from `b03baa2` remains intact.

| # | Disposition | Change and regression evidence |
| --- | --- | --- |
| 1 | Fixed | Strip Meet, Teams and Zoom boilerplate and divider variants while preserving ISO-dated agenda entries. `agendaCleanerStripsGoogleMeetAndTeamsBoilerplate`, `datedAgendaAndZoomInvitation`. |
| 2 | Fixed | Active calls promote immediately even with zero cooldown; hysteresis applies after the call signal disappears. `meetingDetectorHysteresisHoldsThroughMicFlickerAndExpiresAfterCooldown`. |
| 3 | Fixed | Swift and C clamp negative infinity to zero, positive infinity to unity and NaN to unity. `perAppVolumeCurveClampsOutOfRangeAndHandlesNaNSafely`, `nonfiniteGainAndInactiveContext`. |
| 4 | Fixed | Guard nullable input/output buffer lists and preserve input-only metering. C registers the callback directly to preserve SDK callback compatibility. `nullableBuffersAndInputOnlyMeter`. |
| 5 | Fixed | Case-insensitive bundle namespace matching, validated ancestor ownership, and optional runtime-resolved responsible PID lookup for shared WebKit XPC helpers. Shared bundle IDs are excluded from restoration; owned objects are tapped by object ID. `helperOwnershipAndRestoreScope`, `groupingExcludesOwnProcessAndAudioDaemons`. Live read-only probe found launchd-parented WebKit helpers belonging to multiple distinct host apps; responsible PID lookup returned those hosts. Missing or invalid lookup results fall back to verified ancestry and unresolved helpers remain excluded. Safari audio and multi-app isolation still need signed-app playback verification. |
| 6 | Fixed | Disable all physical input streams in a duplex aggregate before starting the IOProc, leaving the tap stream enabled. If stream configuration fails, tear down instead of starting. `onlyTapInputStreamIsEnabled`. Actual duplex hardware behavior remains a live check. |
| 7 | Fixed | Retry transient errors after three seconds, retry sooner on output change, release taps when playback pauses, and retain requested levels for resumption. Permission denial stays blocked pending consent; watchdog failures remain blocked until a new playback/output or user retry. `transientFailureRetryAndPause`, `lifecycle`. |
| 8 | Fixed | Interactive popups bypass the collapsed click monitor; meeting popup widened to 360 pt and the Notes chip has a fixed compact size. Agenda selection clears the saved-note selection. `interactiveTransientsAndScrollTarget`, `scratchSourceAndBlankTitle`, updated M5 layout assertion. |
| 9 | Fixed | Ramp mute and unmute over approximately 8 ms, retain exact silence once the ramp finishes, and deactivate the C context before stopping. `unityRampMuteHeartbeat`, `nonfiniteGainAndInactiveContext`. |
| 10 | Fixed | Four primary tabs remain centered with symmetric reserved utility space; Notes and Speaker use 30×26 pt hit targets, selected styling, and a highlighted Notes pill. `tabRowReservesSymmetricUtilitySpace`. Visual fit and actual pointer interaction remain signed-app checks. |
| 11 | Fixed | Accumulate fractional scroll position, identify scratch/agenda sources, clear scratch on save, normalize blank titles, apply sharing policy to the separate editor and label controls for accessibility. `interactiveTransientsAndScrollTarget`, `scratchSourceAndBlankTitle`. Actual scrolling and recording exclusion remain live checks. |
| 12 | Fixed | Suspend idle mixer polling/monitoring, preserve real persisted levels on sample reset, resume polling when returning from a visible sample, offer System Settings for denied permission, and round displayed percentages. `hiddenMixerSuspendsAndSampleResetPreservesRealLevels`, `curveAndSettings`. |

## Final automated verification

Run from the M7 Codex worktree:

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache" \
SWIFT_MODULE_CACHE_PATH="$PWD/.build/module-cache" \
swift test --disable-sandbox
```

The final run completed with exit code 0 using normal host access for the existing preferences and loopback tests. Workspace-local module caches avoid the restricted default cache path. The earlier sandboxed run failed existing M6 preferences recovery tests and skipped the loopback test; the final run included them successfully.

| Suite | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: |
| IslandCore Swift Testing | 271 | 0 | 0 |
| IslandPlatform Swift Testing | 114 | 0 | 0 |
| CalendarLinkServer loopback XCTest | 1 | 0 | 0 |
| **Total** | **386** | **0** | **0** |

All 22 Gemini M7 acceptance tests passed. Ten regression tests were added across core and platform suites. The original immediate-mute assertion was updated to require a smooth ramp followed by exact silence, consistent with the merged contract. The previous 305 pt meeting-width assertion was updated to the new 360 pt layout. `git diff --check` passed. Test log: `.build/m7-fix-tests.log` (ignored).

## Decisions and live acceptance still outstanding

- The three-second transient retry interval, 360 pt meeting width and reserved utility dimensions are implementation choices. The responsible-PID function is a private macOS symbol resolved optionally at runtime, consistent with the existing outside-App-Store integrations. Unavailable attribution must leave shared helpers excluded rather than risk adjusting unrelated audio.
- The original Gate 0 failure in `HANDOFF.md` is historical. Claude's `b03baa2` subsequently passed the live gain measurement (−29.03 to −41.08 dBFS, −12.04 dB), mic check and kill/recovery check on the recorded output configuration. This round preserves that implementation and does not repeat that live measurement.
- Signed-app validation remains pending for Safari/Chrome/Slack simultaneous audio and relaunch restoration, duplex headset mic attribution, mute audibility, output-device switching and sleep/wake, Camera Notes screen sharing and editor exclusion, low-speed scroll behavior, popup and tab-row appearance, and the DebugBridge animation/idle CPU benchmark. Unit tests and the read-only ownership probe do not establish those hardware or UI outcomes.
