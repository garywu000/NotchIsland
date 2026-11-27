# Before making the repository public

- [ ] Pick a name (and rename the repo; GitHub redirects the old URL). Update `APP_NAME`/bundle ID defaults in `scripts/bundle.sh` and the Makefile.
- [ ] Choose a license (MIT or Apache-2.0 keeps options open; do **not** copy code from GPL projects such as boring.notch or DynamicNotch unless choosing GPL-3.0). Add `LICENSE`.
- [ ] Check no secrets or personal data are tracked: `git log -p | grep -iE "token|password|secret|BEGIN .*KEY"`; `.multimodel/` contains plans and machine details only.
- [ ] Commits use the GitHub no-reply address (set in this repo's git config).
- [ ] The MediaRemote/perl route uses a private framework; say so in the README.
- [ ] Release builds signed with Developer ID and notarized, or document "right-click → Open" for unsigned builds.
