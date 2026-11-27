# Milestone 0 spikes — verdicts (macOS 27.0.1, MacBook Pro Mac17,2)

Each verdict says what was actually observed, not what we hope generalises.

| Spike | Tested | Observed | Not yet shown | Status |
|---|---|---|---|---|
| Geometry | `SpikeLab geometry` | Notch 185 × 32 pt at x 663.5–848.5 on 1512 × 982 pt; 120 fps | Other models / scaled resolutions | **Done** |
| A. Now Playing | Direct vs perl-hosted MediaRemote, Chrome playing YouTube Music (paused) | Direct: 0 keys. Perl-hosted: title, artist, duration, rate, app = Chrome | QQMusic, Spotify, Safari, QuickTime; artwork; live notifications; sending commands | **Route chosen; per-app checks at the start of M2.** See [now-playing.md](now-playing.md) |
| B. Menu bar items | — | `CGWindowList` lists no status-item windows on macOS 27 (checked without permissions) | AX listing, notch-hidden detection, `AXPress` opening a hidden item's menu | **Waiting for your Accessibility grant:** `make spike-menubar`, then `make spike-press ITEM=<app>` |
| C. Volume/brightness HUD | Event tap creation without permission | Listen-only tap can be created | Whether keys arrive; whether swallowing them stops the system HUD | **Waiting for your grant + key presses:** `make spike-keys`, `make spike-keys-swallow` |
| D. Focus | Read `~/Library/DoNotDisturb/DB/*.json` | Not readable without Full Disk Access | Other routes (e.g. Focus status APIs) | **Open:** Focus becomes opt-in in v1; retest in M2 |

Acceptance for closing Milestone 0: B and C each have a run recorded here, and v1 promises are updated in the plan.
