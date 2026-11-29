# Player and Camera Notes redesign

## Request
Make the expanded Now Playing player match Apple's own Dynamic Island player exactly (the compact view stays as is), and make the Notes section feel Apple-like.

## Reference layout
- Artwork 52 pt with 10 pt corners on the left; title (13 pt semibold, white) and artist (grey) stacked beside it; a tinted waveform top-right.
- Time row inline: elapsed, a grey-filled progress bar, remaining as a negative time.
- Transport row: back, play/pause (centre), forward, AirPlay trailing in grey; equal spacing, white glyphs.

## Accepted when
Visual QA against the reference passed, the Codex review was addressed, `swift test` green.
