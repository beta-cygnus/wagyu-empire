# Wagyu Empire — status and resume checkpoint

Read this first when resuming after a context reset. It is the single source of truth for where things stand.
Update it at every checkpoint commit.

## What this is

A complete Roblox business simulator ("Wagyu Empire") plus an automated, zero-budget marketing track.
The owner's master prompt attachment **never arrived** (session folder was empty, nothing on disk matched).
The game is therefore built from a self-authored brief: `design/GAME_FRAME.md` + `design/TECH_FRAME.md`.
Everything is data-driven so the real brief can be reconciled when it is re-attached.

## Hard constraints (owner's instructions)

* Another agent (OpenAI Codex, working in `Documents\Codex\...\re\work`, running `lune` tests and a
  desktop-control helper) is building a SEPARATE game on this machine. Never touch its files or processes.
  Never stop processes by name. No ports unless verified free and unusual. **Do not launch Roblox Studio**
  (shared plugin folder + shared desktop) without the owner's go-ahead.
* Keep local resource use controlled: one render / test process at a time, below-normal priority.
* No downloads without explicit owner approval. Toolchain approval was requested (see "Waiting on owner").
* Nothing is published / posted / sent without explicit owner approval.
* Compute priority must be earned: milestone + passing checks + measured bottleneck + what resources unlock.

## Timeline (local time, 2026-12-13)

| Time | Event |
|---|---|
| 14:02 | Session start; survey of workspace, machine, other agent's footprint |
| 14:29 | Checkpoint 0 committed: contracts + scaffold (serial phase ≈ 27 min incl. two interruptions) |
| 14:35 | Build workflow launched — run id `wf_c71e743e-e2b` (49 agents: 12 specs → audit → 18 builds → 18 verifies) |
| 14:44 | Marketing workflow launched — run id `wf_8ea2127e-c61` (19 agents: research, strategy, video pipeline, storyboards, kits) |

## Architecture in one paragraph

Pure deterministic simulation core in `src/shared/Core` (no Roblox API; time and randomness injected) with
one module per gameplay system registered in `Core/Registry.luau`; data tables in `src/shared/Config`;
Roblox server shell in `src/server` (DataStore persistence with session locking, 1 Hz stepping, diff
replication, monetization, leaderboards, plots/world); client in `src/client` (in-house UI kit, app shell,
26 screens, client-rendered ranches). Zero external dependencies, zero uploaded assets — UI and world are
built from code. Tests in `tests/` run headlessly under Lune. Ownership map: `design/TECH_FRAME.md` §9.

## Task graph

```
survey + contracts (DONE, serial)
 ├─ BUILD LANE
 │   specs x12 ∥ kernel ∥ persistence  → audit ∥ builds x16 → verify x18
 │   → integrate + test (needs toolchain) → review loop + balance sim → release prep
 └─ MARKETING LANE
     research x6 ∥ video pipeline (engine ∥ director → integrate)
     → strategy → critiques x2 → revise ∥ storyboards x24 + kits x3
     → content QA + first renders → launch calendar → publish (needs owner approval) → release prep
```

## Waiting on owner

1. **Re-attach the master prompt** (it did not arrive).
2. **Toolchain download approval**: Lune 0.11.2, luau-lsp 1.70.1, Rojo 7.7.1, Selene 0.33.0, StyLua 2.7.0
   from official GitHub releases (≈ 20 MB) + Roblox API definition files (≈ 5 MB). Installer with pinned
   SHA-256: `tools/install-toolchain.ps1`. Until then nothing written in Luau has been executed.
3. **Posting decisions** (later): which accounts the game's videos go on (the connected Instagram + TikTok
   accounts have an existing, unrelated history), and approval of each batch before scheduling.
4. **Studio play-test window** (later): the only step that needs the shared desktop.

## How to resume

1. `git log --oneline` — checkpoints are commits on `main`.
2. Check both workflows finished: results arrive as task notifications; their journals are under the session's
   `subagents/workflows/<run id>/journal.jsonl`. Scripts can be resumed with `resumeFromRunId`.
3. If toolchain approved: `powershell -ExecutionPolicy Bypass -File tools\install-toolchain.ps1`, then
   `powershell -ExecutionPolicy Bypass -File tools\check.ps1`.
4. Read `design/specs/_AUDIT.md` and `design/requests/*.md` for open cross-group items.
5. Next phases, in order: integration fixes → review workflow (correctness, exploits, UX, economy,
   performance) → economy simulation bots + balancing → headless Roblox harness → marketing game hooks
   (`marketing/GAME_HOOKS.md`: promo codes, attribution, trailer mode) → release prep.

## Evidence log (append results here; never claim a check that was not run)

| When | Check | Result |
|---|---|---|
| 14:29 | Contracts + scaffold committed | commit `db62b23` |
| — | Luau unit specs | NOT RUN (no runtime installed yet) |
| — | Type analysis / lint / place build | NOT RUN (tools not installed yet) |
