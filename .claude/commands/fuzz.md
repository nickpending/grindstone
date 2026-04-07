---
description: Run a fuzzing campaign against a C/C++ library
argument-hint: <target-repo-or-path> [campaign-name]
---

# /fuzz — Automated Fuzzing Campaign Orchestrator

Orchestrates the full fuzzing campaign lifecycle: toolchain setup, source fetching, harness generation, and multi-level experiment loop with automatic fuzzer escalation.

**This command manages level transitions.** It invokes the fuzz-loop skill once per level, reads results, and decides whether to escalate. The fuzz-loop skill only sees the current level's instructions.

**DO NOT MODIFY files in `campaigns/<target>/source/` — those are the target under test.**

## Phase 1: Toolchain Check

**Goal:** Ensure required fuzzing tools are available.

1. Check: `command -v clang && command -v llvm-cov`
   - If missing: `apt-get update -qq && apt-get install -y -qq clang llvm libfuzzer-dev`
2. Check: `command -v afl-fuzz`
   - If missing: `apt-get install -y -qq afl++`
3. Check: `command -v symcc`
   - If missing: log "SymCC not available. Level 3 escalation will be skipped if needed."
   - SymCC is optional — campaign proceeds without it.
4. **Hard stop** if clang and libfuzzer-dev cannot be installed.

## Phase 2: Campaign Setup

**Goal:** Create campaign directory and fetch target source.

1. Parse arguments:
   - `$0` = target (required) — URL (starts with `http`) or local path
   - `$1` = campaign name (optional) — defaults to `basename $0` with `.git` stripped
2. Create structure:
   ```bash
   mkdir -p campaigns/<name>/source campaigns/<name>/corpus campaigns/<name>/crashes
   ```
3. Fetch source:
   - URL: `git clone $0 campaigns/<name>/source/`
   - Local path: `cp -r $0/* campaigns/<name>/source/`
4. Verify: `ls campaigns/<name>/source/*.h campaigns/<name>/source/**/*.h 2>/dev/null`
   - Hard stop if no header files found.

## Phase 3: Harness Generation

**Goal:** Generate initial harness via harness-writer skill (forked, uses fuzz-expert agent).

1. Invoke `harness-writer` skill:
   ```
   CAMPAIGN_DIR: campaigns/<name>
   SOURCE_DIR: campaigns/<name>/source
   ```
2. Parse return:
   - `STATUS: ok` → proceed. Log targets and corpus size.
   - `STATUS: error` → **HARD STOP.** "Harness generation failed. Campaign aborted."

## Phase 4: Initial Git Commit

**Goal:** Create baseline commit on main before experiment loop.

**This phase is owned by /fuzz. Not harness-writer. Not fuzz-loop.**

```bash
cd campaigns/<name>
git init
git add -A
git commit -m "Initial harness: <TARGETS from harness-writer>"
```

## Phase 5: Level 1 — libFuzzer

**Goal:** Run the Karpathy experiment loop with mutational fuzzing.

Invoke `fuzz-loop` skill:
```
CAMPAIGN_DIR: campaigns/<name>
TARGET: <name>
LEVEL: 1
```

When fuzz-loop returns, read its Final Summary from `experiments.log`:
- **Stop reason: plateau or diminishing returns** → proceed to Phase 6 (escalate)
- **Stop reason: 20 experiments or 2 hours** → proceed to Phase 6 (escalate)
- **Stop reason: manual** → proceed to Phase 8 (summary)

## Phase 6: Level 2 — AFL++ (if escalating)

**Goal:** Run structure-aware fuzzing targeting the constraints that blocked Level 1.

Check: is `afl-fuzz` available? If not, log deviation and skip to Phase 8.

Invoke `fuzz-loop` skill:
```
CAMPAIGN_DIR: campaigns/<name>
TARGET: <name>
LEVEL: 2
```

When fuzz-loop returns, read its Final Summary:
- **Stop reason: plateau** → proceed to Phase 7 (escalate to SymCC)
- **Stop reason: 20 experiments or 2 hours** → proceed to Phase 7
- **Stop reason: manual** → proceed to Phase 8

## Phase 7: Level 3 — SymCC (if escalating)

**Goal:** Run symbolic execution to solve mathematical constraints.

Check: is `symcc` available? If not, log "SymCC unavailable. Level 3 skipped." and proceed to Phase 8.

Invoke `fuzz-loop` skill:
```
CAMPAIGN_DIR: campaigns/<name>
TARGET: <name>
LEVEL: 3
```

When fuzz-loop returns, proceed to Phase 8.

## Phase 8: Campaign Summary

**Goal:** Present final results across all levels.

1. Read `campaigns/<name>/results.csv`
2. Read final summary sections from `campaigns/<name>/experiments.log`
3. Read `campaigns/<name>/operator.log` for escalation history

Present:
```
CAMPAIGN COMPLETE: <name>

Levels run: <1 | 1→2 | 1→2→3>
Total experiments: <N> (L1: <N1>, L2: <N2>, L3: <N3>)
Coverage: <start> → <final> edges
Crashes found: <N>
Escalation history:
  - Level 1: <stop reason> at experiment <N>
  - Level 2: <stop reason> at experiment <N> (if run)
  - Level 3: <stop reason> at experiment <N> (if run)

Results: campaigns/<name>/results.csv
Journal: campaigns/<name>/experiments.log
Operator log: campaigns/<name>/operator.log
Crashes: campaigns/<name>/crashes/
```
