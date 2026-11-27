# Milestone 0 spikes — verdicts (macOS 27.0.1, MacBook Pro Mac17,2)

Each verdict says what was actually observed, not what we hope generalises.

| Spike | Tested | Observed | Not yet shown | Status |
|---|---|---|---|---|
| Geometry | `SpikeLab geometry` | Notch 185 × 32 pt at x 663.5–848.5 on 1512 × 982 pt; 120 fps | Other models / scaled resolutions | **Done** |
| A. Now Playing | Direct vs perl-hosted MediaRemote, Chrome playing YouTube Music (paused) | Direct: 0 keys. Perl-hosted: title, artist, duration, rate, app = Chrome | QQMusic, Spotify, Safari, QuickTime; artwork; live notifications; sending commands | **Route chosen; per-app checks at the start of M2.** See [now-playing.md](now-playing.md) |
| B. Menu bar items | `make spike-menubar`, `make spike-press ITEM="Google Drive"` (2026-11-27, Accessibility granted) | AX lists all **25** status items with frames in **1.9 s**. macOS 27 has its **own overflow**: a system "Show Hidden Menu Bar Items" button (owner `MenuBarAgent`, x 893) right of the notch; the **11 hidden items are stacked at x 869–879 behind it**, not under the notch (0 overlap the notch). Many items have no AX title (owner name only). `AXPress` on hidden Google Drive returned success **and its menu opened** (user confirmed). | Icon images (ScreenCaptureKit); a visible third-party item | **Mostly done.** See [menu-bar.md](menu-bar.md) |
| C. Volume/brightness HUD | 2026-11-27: 60 s listen-only tap, then 60 s active (swallowing) tap, Accessibility granted | Active tap: **105 volume/brightness presses received and swallowed**; user confirmed **no system pop-up appeared and levels did not change**. Listen-only tap: 0 keys (inconclusive: the user's presses fell in the second minute). | Setting volume (CoreAudio) and brightness (DisplayServices) ourselves after swallowing; keyboard-backlight keys | **Done: full HUD replacement is possible** |
| D. Focus | Read `~/Library/DoNotDisturb/DB/*.json` | Not readable without Full Disk Access | Other routes (e.g. Focus status APIs) | **Open:** Focus becomes opt-in in v1; retest in M2 |

Milestone 0 acceptance (B and C recorded, v1 promises updated in the plan): **met 2026-11-27.**
