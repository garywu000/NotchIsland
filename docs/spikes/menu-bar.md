# Spike B — menu bar status items on macOS 27.0.1

**Run:** `make spike-menubar`, then `make spike-press ITEM="Google Drive"`, with Accessibility granted to NotchIslandSpikeLab.

## What we saw
- Accessibility (`AXExtrasMenuBar` of every running app) lists **25** status items with frames. `CGWindowList` lists none (ruled out earlier).
- **macOS 27 has a built-in overflow.** A system item "Show Hidden Menu Bar Items" (owner `MenuBarAgent`) sits right of the notch at x 893. Items that don't fit are **stacked on top of each other at x 869–879, behind that button**, not under the notch. 11 were hidden: Claude, WD Discovery, Antigravity, Codex Web GPT, Ollama, Creative Cloud, Google Drive, Macs Fan Control, Google Chrome, Muse, ChatGPT.
- System items (Control Center modules, clock, input source) belong to `MenuBarAgent`, `TextInputMenuAgent` and `SystemUIServer`.
- Most third-party items have no AX title; the owner app's name is the usable label.
- A full scan takes **1.9 s** (some apps are slow to answer AX).
- `AXPress` on the hidden Google Drive item returned success, and the user confirmed its menu opened, even though the item sits behind the overflow button.

## Decisions for v1
1. **Hidden detection** = items whose frame lies at or left of the system overflow button and/or overlaps other items (stacked), plus anything overlapping the notch (older macOS behaviour). Not "overlaps the notch" alone. `NotchGeometry.isHiddenByNotch` stays for the notch case; a new pure `MenuBarLayout.classify(items:overflowButton:)` in IslandCore does the rest, with tests built from this run.
2. **Labels** = owner app name + app icon (`NSRunningApplication.icon`) by default; the item's own image via one-shot ScreenCaptureKit is an upgrade when Screen Recording is granted.
3. **Scanning** runs per app concurrently with short AX timeouts, is cached, and refreshes on app launch/quit, never on the main thread.
4. **Tucking chosen icons (user's Q1)** must coexist with macOS 27's own overflow; re-test the Ice-style spacer approach at the start of M3 before building on it.

## Still open
- Press a visible third-party item (e.g. WeChat) for comparison.
