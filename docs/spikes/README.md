# Milestone 0 spikes — verdicts (macOS 27.0.1, MacBook Pro Mac17,2)

| Spike | Question | Verdict | What v1 promises |
|---|---|---|---|
| Geometry | Can we get the notch rect? | **Works.** Notch = 185 × 32 pt at x 663.5–848.5 on 1512 × 982 pt; 120 fps. | Exact idle match. |
| A. Now Playing | Can we read system Now Playing (browsers, QQMusic, Spotify, QuickTime) on macOS 27? | **Works via the perl-hosted route; direct call blocked.** See [now-playing.md](now-playing.md). | Universal Now Playing incl. browsers and QQMusic. |
| B. Menu bar items | Can we list status items, detect notch-hidden ones, open them? | **Pending your permission grant** (`make spike-menubar`). Window-list route already ruled out. | Decided after the run. |
| C. Volume/brightness HUD | Can we see media keys and stop the system HUD? | **Partly:** a listen-only event tap can be created without prompting; whether keys arrive and can be swallowed needs Accessibility (`make spike-keys`). | Decided after the run. |
| D. Focus | Can we read the current Focus? | **Blocked without Full Disk Access** (`~/Library/DoNotDisturb/DB` not readable). | Focus activity becomes opt-in and asks for Full Disk Access; alternatives to try in M2. |
