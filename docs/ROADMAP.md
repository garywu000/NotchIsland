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
   - Done: "Hide the macOS banner" (Settings → Notifications) closes the banner once the island shows it, so it doesn't appear twice. It stays in Notification Center; calls keep their banner.
   - Done: several notifications from the same app share one row with a count; for chat apps (Messages, WeChat, Mail, Slack…) the row says how many people wrote.
   - Still to do by hand: confirm the call Accept/Decline buttons with a real FaceTime call.
2. **Done: battery levels on hover.** The open island shows connected AirPods (left, right, case), headphones, Magic Keyboard, Mouse and Trackpad under the system stats, and the Simple layout's Battery widget lists them too. Read only while the island is open; nothing new asked. macOS doesn't expose iPhone or Apple Watch charge to apps, so those aren't shown.
3. **AirDrop drop target:** already there: drag a file onto the island and drop it on the AirDrop tile.

## 0.8.0: Customization, same design language (shipped)
- Done: drag to rearrange tabs and the Simple layout's widgets. Settings → Layout draws the island's tab row; drag a tab and its neighbours slide aside on the island's spring (Now stays first). In Simple, the five widgets sit in a column and the top two are shown. Every move also works from a context menu and VoiceOver actions. Swipes follow the new order.
- Done: accent colors for highlights and progress, never the black island itself. White (the original look), Blue, Purple, Pink, Orange, Yellow, Green and Teal, plus four that follow something: Match Wallpaper, Match Music (album art), macOS Accent and Custom. Used for the selected tab, volume and brightness bars, CPU/memory/battery rings, selection outlines and the music progress bar. Camera and microphone dots, low battery and the timer keep their own colors. Match Wallpaper reads a 48 px thumbnail off the main thread, only while chosen, and again only when the file or Space changes.
- Done: performance pass. A Settings click no longer touches the disk (about 100× less work), quick controls are read once after the island finishes opening, and background polls are slower and coalesced.
- System fonts, existing spacing and motion; nothing that breaks the iPhone-like feel.
- 0.8.1 (user request): the external display pill always sits centred inside the menu bar, sized to the bar (1 pt in from its edges), and opens downward like the notch, so it never covers windows. When the bar's icons reach under it, the idle pill fades out and lets clicks through to them; it comes back for activities, pop-ups and ⌥⌘N. (Tucking can't clear an external bar on macOS 26: a widened divider no longer pushes the other icons aside there.) The pill also has the Menu Bar tab, and content in its two sides sits at the same inset from each end.

## 0.9.x: Release candidates
Feature freeze. Only fixes, performance and polish, shipped to friends as 0.9.x until a full week passes with nothing new found.

- 0.9.0 (RC1): Settings → About → Copy Diagnostics (versions, displays, permissions and settings; never personal content). From a full bug sweep: Screenshot Inbox tidying never trashes screenshots that were there before it started; automatic updates wait while a timer or file action runs and recheck right before relaunching; no clipboard reads while history is off; any protected screenshot folder (Documents, Downloads, iCloud Drive, other volumes) waits for a click like the Desktop; audio access is offered only while music plays, so macOS asks right then; a turned-off folder watch never acts on a file already queued; Keep in the screenshot pop-up follows the file into Kept/; Camera Mirror works on two displays at once; leftover temporary drop files are removed; the external pill reappears if Accessibility is turned off. Lighter: folder watches wait for file-system events instead of walking folders every 2 s, the Screenshot Inbox scans once per burst and remembers which files are screenshots, large copied images convert off the main thread, Dark Mode no longer waits on System Events, and the waveform's display link runs only for live audio.
- 0.9.1 (RC2): the last two sweep findings. Notification mirroring reads Notification Center on a background queue with a 0.4 s budget per scan (and the safety check before closing a banner), so a slow Notification Center can't stall the island. The Shelf lists saved files at once on launch and resolves them in the background, so a stalled network share can't hold up launch or opening the Shelf. Copy Diagnostics shows plain names instead of internal type names.

## 0.10.0: Make it yours (user request, December 2026)
The feature freeze opened once more for customization; 0.10.x release candidates and a new quiet week follow before 1.0.0.
- Idle wings (Settings → Layout): the closed island can show the time, date or battery beside the notch when nothing else is on. Music, timers, meetings, agents and Keep Awake still take the wings. Always inside the menu bar: narrow wings use short forms (day number, battery icon), and the wings stay hidden rather than drop below the menu bar.
- Motion (Settings → Layout): Snappy, Natural (the original) or Playful springs, and a switch for trackpad haptics.
- Shortcuts tiles (Settings → Quick Controls): up to six Apple Shortcuts as one-click buttons in the Now tab. Shortcuts actions: "Show on Notch Island" (a short message) and "Set Notch Island Profile".
- Profiles (new Settings page): named looks — layout, tabs, accent, idle wings, motion and pop-ups — switched from Settings, the right-click and menu bar menus, Shortcuts, Siri, or a macOS Focus filter (System Settings → Focus → Focus Filters → Notch Island). Edits made while a profile is on stay in it.
- The purple dot (a user's question): macOS's own system-audio indicator, shown while the live waveform listens or an app plays at a changed volume. Settings → Camera & Privacy explains it and has the switch. Live waveform is now off by default, also for people updating (the bars use the built-in animation until it is turned on); turning it off stops listening at once.
- Keep Awake and mic mute were already quick controls, and Keep Awake already shows its cup and time left in the wings, so nothing new was needed there.

## 1.0.0
Once 0.6.0, 0.7.0 and 0.8.0 are in and 0.9.x has been quiet:
- Verified on a brand-new Mac (setup, every permission, first update).
- A real FaceTime call works end to end.
- Smooth on an 8 GB MacBook Air (idle CPU under 1%, memory under ~120 MB).
- A "Copy diagnostics" button in Settings → About for friend bug reports.
- Decide on Apple notarization (removes the "Open Anyway" step; Developer Program, $99/yr).
- A quiet week of daily use with no regressions, then tag 1.0.0.

## After 1.0.0: Ask the island
A search box where you type what you want in your own words ("turn off system status", "stop showing my calendar", "make it smaller") and the island takes you to the right setting, highlights it, and offers to change it for you.
- Runs entirely on the Mac: a small model trained on the app's own settings (names, descriptions, and many ways of asking for each), so nothing you type leaves your computer.
- Starts as a smarter Settings search, then learns phrasing like "less", "hide", "only when" so one sentence can lead straight to the toggle.
- Shows what it will change and asks before flipping anything; Undo is always one click away.
- Must stay light: small enough to load on demand and fast on an 8 GB MacBook Air.
