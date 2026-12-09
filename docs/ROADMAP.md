# Roadmap to 1.0

Agreed plan (December 2026). 0.6.0 is the next feature release; 1.0.0 follows once everything below is done and has held up in daily use.

## 0.5.10 (shipping now)
- Lighter idle work: cached calendar reads, faster Now Playing decoding, full-screen check off the main thread, cheaper pointer tracking, smaller artwork.
- Clearer notification setting: its own "Notifications and Calls" section, a short "Apps" field ("All apps" when empty), and the explanation underneath.
- Removed the leftover demo activity from the menu.

## 0.6.0: Settings and first run
1. **Settings rework.** A sidebar with clear categories instead of one long scroll. Every switch gets a plain one-line description, and switches that need a permission say so right where they are.
2. **Guided first-run tour.** After download and "Open Anyway": what the island does, then each permission with what it is used for and a single Allow button, then a quick tour of tabs and gestures. Skippable, and can be opened again from the menu.

## 0.6.1: A live tour, Simple or Standard, lighter scans
1. **Live tour.** A callout under the real island points at each part and shows it working: it opens the island, goes through each tab, plays the swipe moves and a sample pop-up, and says what each one is for. Start it from the setup window's last page, the island's right-click menu, the app menu or Settings → About.
2. **Simple or Standard** is the first choice in Settings → General, with what each one means; Layout keeps the details.
3. **Performance.** The menu bar re-scan, which asks every app for its icons, backs off from every 10 seconds to once a minute while nothing changes (launches, quits, app switches and camera/mic indicators still rescan at once). The screen-recording check no longer lists every app every 2 seconds.

## 0.7.0: Notifications and devices
1. **Notification polish.**
   - Option to hide the macOS banner when the island shows it, so it doesn't appear twice.
   - Grouping: several messages from the same app or person collapse into one row with a count.
   - Confirm the call Accept/Decline buttons with a real FaceTime call.
2. **Battery levels on hover:** AirPods (left, right, case), iPhone and Apple Watch where macOS exposes them. Nothing new asked at launch.
3. **AirDrop drop target:** drop a file on the island to open the AirDrop share sheet for it.

## 0.8.0: Customization, same design language
- Drag to rearrange tabs and the Simple layout's widgets.
- Accent colors (a small curated palette plus "match wallpaper") for highlights and progress, never the black island itself.
- System fonts, existing spacing and motion; nothing that breaks the iPhone-like feel.

## 0.9.x: Release candidates
Feature freeze. Only fixes, performance and polish, shipped to friends as 0.9.x until a full week passes with nothing new found.

## 1.0.0
Once 0.6.0, 0.7.0 and 0.8.0 are in and 0.9.x has been quiet:
- Verified on a brand-new Mac (setup, every permission, first update).
- A real FaceTime call works end to end.
- Smooth on an 8 GB MacBook Air (idle CPU under 1%, memory under ~120 MB).
- A "Copy diagnostics" button in Settings → About for friend bug reports.
- Decide on Apple notarization (removes the "Open Anyway" step; Developer Program, $99/yr).
- A quiet week of daily use with no regressions, then tag 1.0.0.
