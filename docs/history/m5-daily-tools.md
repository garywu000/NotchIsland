# M5 — clipboard history, activity API, camera mirror, screenshots

## How it was chosen
Ideas were ranked by daily frequency × steps saved against cost. M5 took the ones that reuse existing systems and need no new private API: clipboard history, a script/agent activity API, a camera mirror, meeting-join polish, Keep Awake, and a Screenshot Inbox.

## Scope
- **Clipboard history** (⌥⌘V): last 30 copies, pins, paste back into the frontmost app; concealed (password) items skipped.
- **Activity API**: a `notchisland` CLI and URL scheme so any script can post a live activity (`docs/ACTIVITY-API.md`).
- **Camera mirror**: live preview below the camera before a call.
- **Meeting join**: "Starts in 2 min · Join", more link types, opens the native app when installed, a Settings list of calendars.
- **Screenshot Inbox**: a capture pop-up that is draggable at once, a screenshots strip, automatic tidy-up to the Trash (never a hard delete), and an optional, reversible "clean Desktop" mode.

## Decisions from two review rounds
- One safe URL opener for every click: http/https open in the browser, file URLs are only revealed (never launched), native meeting schemes only from the calendar's own conversion.
- Clipboard capture discards a change if any app frontmost since the last change is excluded, or if the source can't be confirmed; contents are re-checked around the read.
- Unpinned clipboard items stay in memory unless history persistence is on; turning it off deletes them, and an entry whose pinned state is unknown is never deleted.
- Size limits: 20 MB per representation, 40 MB total, images decoded to at most 8192 px.
- Direct paste re-checks permission, setting, collapsed island, pasteboard and frontmost app right before posting ⌘V.
- The camera only runs while the mirror is meant to be visible; a late permission grant after collapse doesn't start it.
- Managed screenshot settings roll back on failure and verify the rollback; if that fails, Settings offers "Restore Screenshot Settings".
- Kept screenshots are identified by volume and inode (plus the Finder tag), so renames don't lose them.

## Accepted when
Both review rounds addressed, visual QA fixes merged, `swift test` green.
