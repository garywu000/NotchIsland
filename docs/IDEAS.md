# Daily-use ideas for the notch (draft, 2026-11-28)

The question for each idea: does it save a step you take many times a day, at the place your eyes already go (top centre)?
- **Value:** daily frequency × steps saved.
- **Cost:** S (days), M (a milestone), L (risky or needs private APIs).

## Tier 1: strongest daily value (proposed M5)
| # | Idea | Today's workflow | With the island | Cost |
|---|---|---|---|---|
| 1 | **Clipboard history** (⌥⌘V or the Shelf's second row) | Copy, switch, paste, and the earlier copy is lost | Last 30 copies (text, images, files), pin favourites, click to paste back into the frontmost app; passwords skipped via `org.nspasteboard.ConcealedType` | M |
| 2 | **Script/agent activity API**: `notchisland notify` CLI + URL scheme | Watching a terminal for Codex, Claude Code, builds, downloads | Any script posts a live activity (title, progress, done/failed, click to open). A Claude Code `Stop` hook shows "Claude finished" in the notch | S–M |
| 3 | **Camera mirror** (click the notch's left ear, or ⌥⌘M) | Open Photo Booth before a call to check yourself | Live preview drops out of the notch, right below the camera; closes when you move away | S |
| 4 | **Meeting join** (extends the calendar activity) | Find the event, find the link, click | 2 min before a meeting the island shows a countdown + **Join** (Zoom, Meet, Teams, Webex links detected) | S |
| 5 | **Mic/camera/screen-recording indicator** | macOS's orange dot, without saying which app | Compact shows which app is using the mic, camera or screen; a recording timer + Stop for screen recordings | M |
| 6 | **Keep Awake** (caffeinate) as a live activity | Terminal `caffeinate`, or a third-party app | Toggle from the island; compact ☕ + remaining time; ends automatically | S |

## Tier 2: useful, but less often or costlier
| # | Idea | Notes | Cost |
|---|---|---|---|
| 7 | **Downloads live activity** | Watch ~/Downloads for in-progress files; when one finishes, it lands on the Shelf ready to drag | S–M |
| 8 | **Quick capture** (type into the island → Reminders/Notes/a scratch note) | Needs a separate key window (the island panel must never be key); EventKit for Reminders | M |
| 9 | **Focus & quick toggles** (DND, Wi-Fi, Bluetooth, Dark Mode, Low Power) | Shortcuts-based where no public API exists | M |
| 10 | **Today glance** in the Now tab: next 3 events, weather, reminders due | EventKit + WeatherKit (WeatherKit needs a paid developer membership) | M |
| 11 | **Space / desktop switch pop-up** ("Desktop 2 · Coding") and **Caps Lock** pop-up | Small pop-ups like the input-source one | S |
| 12 | **System pressure alert** (thermal, memory, an app stuck at 100% CPU) | Only appears when something is wrong; click → quit or show | M |
| 13 | **AirDrop / Handoff arrivals** land on the Shelf | Watch ~/Downloads for AirDrop quarantine attributes | S |

## Tier 3: possible, but risky or low payoff
- Notification mirroring and replies (no public API to read other apps' notifications).
- Lyrics.
- A system-wide translation pop-up.
- Phone calls (macOS already shows Continuity call banners).

## Recommendation
M5 = **#2 activity API**, **#1 clipboard history**, **#3 camera mirror**, **#4 meeting join**, **#6 Keep Awake**.
- They reuse existing systems: live activities, the Shelf, pop-ups.
- They touch no new private APIs.
- Each saves steps many times a day.
- #2 also makes the island the place where Codex, Claude Code and build results show up, which fits how this project is built.

## Decided (user, 2026-11-28)
**M5** = clipboard history (#1), activity API (#2), camera mirror (#3), and meeting join polish (#4):
- #4 already exists since M2. The calendar activity reads every calendar the macOS Calendar app has, through EventKit, and finds Zoom, Meet, Teams and Webex links.
- Google and Outlook/Exchange/Microsoft 365 calendars appear once their account is added in System Settings → Internet Accounts. That is the only supported route: the new Outlook app's own local calendars aren't exposed to other apps.
- The M5 polish adds:
  - a "Starts in 2 min · Join" pop-up;
  - more link types: Teams `meetup-join`, Meet links in descriptions, Zoom `zoommtg://`, Slack huddles, Webex personal rooms;
  - opening the native app when it is installed;
  - a Settings list of which calendars to watch.

**M6** = mic/camera/screen-in-use indicator (#5) + quick toggles starting with Do Not Disturb/Focus (#9).

## Screenshot Inbox (user request 2026-11-28, proposed for M5)
**Problem:**
- On this Mac, screenshots go to the Desktop (the default; there is no `location` set).
- The floating thumbnail is on, so the file only appears after the thumbnail times out (about 5 s).
- Today's choice: drag the thumbnail before it disappears, or dig it off the Desktop later and delete the ones you don't want.

**How we observe screenshots (no private API):**
- `NSMetadataQuery` live query for `kMDItemIsScreenCapture == 1`, scoped to the screenshot folder. Spotlight tags every screenshot regardless of file name or language, and the query fires as soon as the file is written.
- A `DispatchSource` file watcher on the same folder is the fallback if Spotlight indexing is off.
- The folder is `defaults read com.apple.screencapture location`, falling back to the Desktop.
- ⌃⇧⌘3/4 (copy to clipboard) creates no file. Those captures are picked up by M5's clipboard history as image entries.

**The experience:**
1. **Capture pop-up.** The moment a screenshot is saved, the island shows its thumbnail. It is draggable right away (into Mail, Messages, Slack…), and you can click it to open Markup. Nothing to race.
2. **Screenshots strip.** All recent screenshots live in the island: a row on the Shelf tab, newest first, with multi-select, drag-out, Copy, Share, Markup, Reveal and Delete. ⌥⌘S opens it directly.
3. **Inbox with automatic tidy-up.** A screenshot you didn't keep moves to the **Trash** (recoverable, never a hard delete) after N days (default 7). "Keep" (or ⌘S on a selected one) moves it into a Kept folder.
4. **Optional clean Desktop (one-time consent card in Settings, reversible):**
   - Set the system screenshot location to `~/Screenshots`, which macOS doesn't protect as a privacy folder, so no extra permission prompt.
   - Turn off macOS's floating thumbnail, since the island replaces it, so the file lands instantly.
   - "Restore macOS defaults" puts both settings back exactly as they were.
5. Without that opt-in, watching the Desktop needs the "Desktop folder" permission. Onboarding explains it first.

**Building blocks it reuses:** the Shelf's thumbnail cache and drag source, the pop-up system, Settings and onboarding.
