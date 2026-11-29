# M4 — file shelf, settings, onboarding

## Scope
The file Shelf, a native Settings window with live settings, first-launch onboarding, a global shortcut (⌥⌘N), external-display pills, full-screen hiding, and motion profiling. The first Shelf turned out too thin, so it was redesigned (S1–S4) inside the same milestone.

## Shelf redesign
- **S1 storage**: items stored as bookmark data in Application Support so they survive relaunch and follow renamed files; stable ids and kinds; lazy LRU thumbnails.
- **S2 intake**: file promises (Mail, Photos, browser images), plain text and links, not only Finder files.
- **S3 actions**: multi-select, drag out all selected, Quick Look, Open, Reveal, Copy, Share, AirDrop.
- **S4 design**: the island swells with a "Drop to add" glyph and count, a brighter rim and haptic over the target, a "+3" notice after the drop, and a drop panel shaped to the silhouette.
- Codex built model, storage, intake and actions; Gemini the views, drop bloom and acceptance tests; Claude integration.

## Safety rules from two review rounds
- The shelf only deletes its own item directories: UUID-named, real directories (not symlinks) under a cache root that isn't a symlink, carrying an ownership marker whose content matches the UUID.
- An unreadable `Shelf.json` is quarantined; if quarantine fails the store goes read-only for the session. Orphan sweeps only after a clean load, and only for markers older than 7 days.
- Items dragged out with "remove after drag" leave the shelf at once; their files are deleted later (pending-delete list).
- A drop that adds nothing shows "Couldn't add to Shelf" instead of a success notice.
- ⌥⌘N picks among non-full-screen islands only; expanded-height changes respect Reduce Motion.
- The drag watcher polls at 10 Hz and only speeds up once a real file drag starts (it used to poll on every click).

## Acceptance
- Shelf survives relaunch; renamed files still open.
- A Mail attachment, a browser image and selected text can be dropped.
- Three selected files drag into a Mail message in one drag.
- Idle CPU while clicking around is unchanged with the shelf empty.
- All tests green; visual QA passes.
