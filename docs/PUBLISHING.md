# Publishing checklist

- [x] Name: **NotchIsland** (`APP_NAME` in `scripts/bundle.sh`; bundle ID `dev.notchisland.app`).
- [x] License: GPL-3.0 (`LICENSE`).
- [x] Stop tracking the multi-model working folders (`.multimodel/`: prompts, logs, screenshots, local paths). Summaries are in `docs/history/`.
- [x] Public history is a filtered copy of the private repository: `.multimodel/tasks/` removed from every commit, commit emails mapped to the GitHub no-reply address, then scanned for home/temp paths, tokens, private keys, emails and images.
- [x] `docs/spikes/out/` (raw spike output, lists running apps) stays ignored.
- [x] The README states which private frameworks are used.
- [ ] GitHub account: turn on "Keep my email addresses private" and "Block command line pushes that expose my email" so merges made on GitHub use the no-reply address.
- [ ] Run a real secret scanner on the public copy before the first push, e.g. `gitleaks detect --log-opts="--all"`.
- [ ] Release builds: sign with Developer ID and notarize, or keep documenting "right-click → Open".
