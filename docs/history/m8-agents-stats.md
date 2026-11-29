# M8 — agent activities and system stats

## Request
Live progress for coding agents and terminal commands, and system stats, in the same Apple-like design language.

## Scope
- Claude Code and Codex hooks plus the `notchisland` CLI post agent state; wings show e.g. "Claude: waiting for approval", "Codex: working 12m", "Tests passed ✓ 2m 13s". When an agent needs you, the island pulses and offers a jump-to-terminal button.
- System stats (CPU, memory, network speed, battery time left) on hover and in the expanded view.

## Decisions
- Agent events arrive as URLs and are strictly parsed: bad kind/session/state/host rejected, project and detail truncated, control characters stripped.
- Priority: an agent needing input beats a running timer; a working agent loses to a running timer but beats Now Playing. At most 12 agents tracked; a "finished" notice only on the transition.
- The Claude Code hook never prints to stdout, always exits 0, and ignores prompt fields, so prompts never leave the hook.
- The hook installer merges into existing settings without touching other keys or hooks, is idempotent, makes backups, refuses invalid JSON, and uninstall restores the previous hooks section.

## Acceptance
1. Parser, agent board rules, priority order and all format strings as specified.
2. CPU and network rates handle counter resets and zero deltas.
3. Installer and hook behaviour above, tested with fixtures (a dry-run mode prints the URL instead of opening it).
4. All existing tests pass.
