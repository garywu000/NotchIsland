# Milestone 0 spikes — verdicts (macOS 27.0.1, MacBook Pro Mac17,2)

Each verdict says what was actually observed, not what we hope generalises.

| Spike | Tested | Observed | Not yet shown | Status |
|---|---|---|---|---|
| Geometry | `SpikeLab geometry` | Notch 185 × 32 pt at x 663.5–848.5 on 1512 × 982 pt; 120 fps | Other models / scaled resolutions | **Done** |
| A. Now Playing | Direct vs perl-hosted MediaRemote, Chrome playing YouTube Music (paused) | Direct: 0 keys. Perl-hosted: title, artist, duration, rate, app = Chrome | QQMusic, Spotify, Safari, QuickTime; artwork; live notifications; sending commands | **Route chosen; per-app checks at the start of M2.** See [now-playing.md](now-playing.md) |
| B. Menu bar items | `make spike-menubar`, `make spike-press ITEM="Google Drive"` (2026-11-27, Accessibility granted) | AX lists all **25** status items with frames in **1.9 s**. macOS 27 has its **own overflow**: a system "Show Hidden Menu Bar Items" button (owner `MenuBarAgent`, x 893) right of the notch; the **11 hidden items are stacked at x 869–879 behind it**, not under the notch (0 overlap the notch). Many items have no AX title (owner name only). `AXPress` on hidden Google Drive returned success. | Whether the pressed hidden item's menu visibly opened, and where (user to confirm); icon images (ScreenCaptureKit); a visible third-party item | **Mostly done.** See [menu-bar.md](menu-bar.md) |
| C. Volume/brightness HUD | Event tap creation without permission | Listen-only tap can be created | Whether keys arrive; whether swallowing them stops the system HUD | **Waiting for your grant + key presses:** `make spike-keys`, `make spike-keys-swallow` |
| D. Focus | Read `~/Library/DoNotDisturb/DB/*.json` | Not readable without Full Disk Access | Other routes (e.g. Focus status APIs) | **Open:** Focus becomes opt-in in v1; retest in M2 |

Acceptance for closing Milestone 0: B and C each have a run recorded here, and v1 promises are updated in the plan.
