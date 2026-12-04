# Activity API

Install the CLI from Settings and add `~/.local/bin` to PATH if necessary.

```sh
notchisland notify --id build --title "Building" --symbol hammer --progress 0.4
notchisland notify --id build --title "Build finished" --state succeeded
notchisland end --id build
notchisland run --id make --title "Building" -- make test
notchisland run --id codex --title "Codex" -- codex exec "Run the tests"
```

The CLI sends a local URL using `open -g`. No server or network connection is needed.
IDs are 1–64 ASCII letters, digits, dots, underscores or hyphens. Progress is 0–1.
States are running, succeeded or failed. A maximum of eight activities is retained,
with a limit of twenty updates per second. Entries expire after thirty minutes.

A Claude Code Stop hook can invoke the CLI:

```json
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"~/.local/bin/notchisland notify --id claude-code --title 'Claude finished' --state succeeded"}]}]}}
```

Direct URL example: `notchisland://activity?id=build&title=Building&progress=0.4`.
Percent-encode query values. The optional open parameter is a URL opened on explicit user interaction.

## File actions

```sh
notchisland shelf add ./report.pdf
notchisland actions
notchisland action zip ./report.pdf
```

Install the current CLI from Settings to use these commands. File requests are sent
through a private local inbox. Direct `notchisland://action` and
`notchisland://shelf` links are ignored.

Unattended Rename requires a saved pattern. Folder Monitoring offers actions whose
file outputs Notch Island can track. Run Shortcut and Open With remain available
from the Shelf. Compress keeps multi-page TIFFs in TIFF format to preserve every page.
