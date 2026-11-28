# File Shelf — assessment and redesign plan (2026-11-28)

## What Codex built (M4)
- `FileShelf` (core): an in-memory list of file URLs, de-duplicated.
- `ShelfService`: Quick Look thumbnails (96 pt @2x) and AirDrop for a single file.
- `FileDragWatcher` + `ShelfDropPanel`: the island lives on a private sticky Space that can't receive drags, so while a file drag is near the notch an ordinary nearly transparent panel is ordered in above it to receive the drop.
- `ShelfView`: one horizontal row of 52×48 tiles with a ✕ button, drag-out of one file, and a context menu (AirDrop, Remove).

## Problems found
| # | Problem | Effect | Status |
|---|---|---|---|
| 1 | Every click or text selection anywhere started a 60 Hz poll until mouse-up, and ordered the drop panel in near the notch | Wasted CPU on every press (part of the 1% idle CPU); the panel appeared for drags that weren't file drags | **Fixed** (191b559): polls at 10 Hz, switches to 60 Hz only once the drag pasteboard changes and carries files |
| 2 | Shelf is lost on quit, and a moved or renamed file leaves a dead tile | Feels unreliable | Plan S1 |
| 3 | Only Finder-style file URLs are accepted | Mail attachments, Photos, Safari or Chrome images, and text or link drags are refused | Plan S2 |
| 4 | Drag-out moves one file at a time; there's no selection | Dropping five files on a Mail message takes five drags | Plan S3 |
| 5 | Drop feedback is a generic bloom, with no "drop here", file count or hover-accepted state | Not iPhone-like; the user can't tell a drop will land | Plan S4 (design) |
| 6 | AirDrop and share act on one file only; no Open, Reveal in Finder, Quick Look or Copy | Basic actions are missing | Plan S3 |
| 7 | Thumbnails are requested all at once and kept forever; the icon fallback is computed on every redraw | Memory and redraw cost with many files | Plan S1 |
| 8 | The drop panel is a black window at 8% opacity, slightly visible over the menu bar outside the rounded silhouette | Small visual artefact | Plan S4 |

## Redesign (proposed)
**S1 — Reliable storage (Codex, core and platform)**
- Store items as bookmark data in Application Support, so the shelf survives quit and follows renamed or moved files.
- Give each item a stable id, a kind (file, promised file, image, text, link), a display name and a date added.
- Generate thumbnails lazily in an LRU cache, with the icon fallback computed once.
- Optional auto-expiry after N hours (a Setting, off by default).

**S2 — Accept more drops (Codex, platform)**
- `NSFilePromiseReceiver` for Mail, Photos and browser images, written into `~/Library/Caches/<app>/Shelf/` and removed when the item is removed.
- Plain text and links become `.txt` / `.webloc`-style items.
- Register the panel for all accepted types, and match the watcher's type list to them.

**S3 — Act on items (Codex model, Gemini view)**
- Select one or more tiles (click, ⌘-click, ⇧-click); drag out all selected items.
- Actions: Quick Look (Space key while pinned, or the context menu), Open, Reveal in Finder, Copy, Share… (`NSSharingServicePicker`), AirDrop all selected.
- An option to remove an item from the shelf once it has been dragged out.

**S4 — iPhone-like drop design (Gemini design + views, Claude review)**
- While a file drag approaches: the island swells slightly and shows a "Drop to add" glyph plus a count badge ("3 files").
- Over the target: a brighter rim and a haptic tick (`NSHapticFeedbackManager`).
- After the drop: thumbnails fly into the tiles, and the compact island briefly shows "+3" next to a shelf glyph.
- When the shelf isn't empty, a small compact activity (shelf glyph + count), lowest priority so it never displaces Now Playing or a timer.
- Replace the 8% black drop panel with a panel shaped to the silhouette.

**Acceptance**
- Shelf survives relaunch; renamed files still open.
- Mail attachment, Safari image and selected text can be dropped.
- Three selected files drag into a Mail message in one drag.
- Idle CPU while clicking around is unchanged with the shelf empty.
- All tests green; Gemini visual QA passes.

## Other open M4 issues
- **Motion:** 138 hitches per 50 cycles (max 50 ms); the target is zero. Next step: move the silhouette to a `CAShapeLayer` path animation driven by Core Animation instead of per-frame SwiftUI layout.
- **Idle CPU:** 1.0% against a 0.5% target. Next step: profile with Time Profiler after fix #1. Suspects: waveform timers when paused, ActivityHub tick, menu-bar scan cadence.
- **Not verified live by Claude:** the drag-to-notch flow after fix #1. Codex verified the earlier version with a sample file.
