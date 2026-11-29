# Before making the repository public

- [ ] Pick a name (and rename the repo; GitHub redirects the old URL). Update `APP_NAME`/bundle ID defaults in `scripts/bundle.sh` and the Makefile.
- [ ] Choose a license (MIT or Apache-2.0 keeps options open; do **not** copy code from GPL projects such as boring.notch or DynamicNotch unless choosing GPL-3.0). Add `LICENSE`.
- [ ] Scan the **whole history** for secrets with a real scanner, e.g. `gitleaks detect --log-opts="--all"` (a grep misses most token formats).
- [x] Stop tracking `.multimodel/tasks/` (prompts, logs, screenshots, local paths); sanitized summaries are in `docs/history/`.
- [ ] Decide on rewriting history: `.multimodel/tasks/` is still in older commits (local paths, prompts, screenshots). Options and impact: the history-cleanup pull request description.
- [ ] `docs/spikes/out/` (raw spike output, lists your running apps) stays ignored.
- [ ] Commits use the GitHub no-reply address (set in this repo's git config).
- [ ] The MediaRemote/perl route uses a private framework; say so in the README.
- [ ] Release builds signed with Developer ID and notarized, or document "right-click → Open" for unsigned builds.
