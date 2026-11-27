# Spike A — Now Playing on macOS 27.0.1

**Question.** QQMusic has no AppleScript dictionary (`sdef` returns nothing) and browsers have no per-app media API, so universal Now Playing needs the system's Now Playing info (private MediaRemote framework), which Apple restricted to entitled processes in macOS 15.4.

**Run** (`make spike-nowplaying`, with Chrome holding a paused YouTube Music track):

| Route | Result |
|---|---|
| Direct `MRMediaRemoteGetNowPlayingInfo` from our own process | 0 keys — **blocked** |
| Same call from a dylib loaded into `/usr/bin/perl` (an Apple platform binary) | 13 keys: title, artist, duration, playback rate 0 (paused), now-playing app `com.google.Chrome` — **works** |

Artwork data was not returned for this Chrome item; to check with Spotify/QQMusic in M2 (fall back to the app's AppleScript artwork URL for Spotify, or the page's artwork via MediaRemote's separate artwork call).

**Decision.** v1 Now Playing = a long-lived perl-hosted helper streaming MediaRemote notifications as JSON lines to the app; commands (play/pause/next/seek) through `MRMediaRemoteSendCommand` in the same helper. AppleScript for Spotify/Music/QuickTime stays as a fallback if Apple closes the perl route. This uses a private framework: acceptable for a personal/outside-App-Store app; must be stated in the README before publishing.
