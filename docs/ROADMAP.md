# Roadmap to 1.0

Agreed plan (December 2026). 0.6.0 is the next feature release; 1.0.0 follows once everything below is done and has held up in daily use.

## 0.5.10 (shipping now)
- Lighter idle work: cached calendar reads, faster Now Playing decoding, full-screen check off the main thread, cheaper pointer tracking, smaller artwork.
- Clearer notification setting: its own "Notifications and Calls" section, a short "Apps" field ("All apps" when empty), and the explanation underneath.
- Removed the leftover demo activity from the menu.

## 0.6.0
1. **Settings rework.** Group the many switches into clear sections (for example: General, Island & Layout, Pop-ups, Notifications, Media, Clipboard & Shelf, Screenshots, Privacy, Advanced), with a sidebar instead of one long scroll. Every switch gets a plain one-line description; permission-dependent switches say what they need right where they are.
2. **Notification polish.**
   - Option to hide the macOS banner when the island shows it (so it doesn't appear twice).
   - Grouping: several messages from the same app or person collapse into one row with a count; expanding shows the latest few.
   - Confirm the call Accept/Decline buttons with a real FaceTime call.
3. **Battery levels on hover.** Hovering the island shows AirPods (left, right, case), iPhone and Apple Watch battery where macOS exposes it. Nothing new asked at launch.
4. **AirDrop drop target.** Drag a file onto the island and drop it on an AirDrop target to open the AirDrop share sheet for it.
5. **More customization, same design language.**
   - Drag to rearrange tabs and the Simple layout's widgets.
   - Accent colors (a small curated palette plus "match wallpaper"), applied to highlights and progress, never to the black island itself.
   - Keep the professional look: system fonts, existing spacing and motion, no themes that break the iPhone-like feel.
6. **Guided first-run tour.** After download and "Open Anyway", a short tour (a few pages, skippable, re-openable from the menu): what the island does, then each permission with what it is used for and a single Allow button, then a quick tour of tabs and gestures.

## 1.0.0
After all of 0.6.0 is in:
- Verified on a brand-new Mac (setup, every permission, first update).
- A real FaceTime call works end to end.
- Smooth on an 8 GB MacBook Air (idle CPU under 1%, memory under ~120 MB).
- A "Copy diagnostics" button in Settings → About for friend bug reports.
- Decide on Apple notarization (removes the "Open Anyway" step; Developer Program, $99/yr).
- A quiet week of daily use with no regressions, then tag 1.0.0.
