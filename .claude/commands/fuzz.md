---
description: Run a fuzzing campaign against a C/C++ library
argument-hint: <target-repo-or-path> [campaign-name]
---

# /fuzz — Automated Fuzzing Campaign Orchestrator

Automated fuzzing campaign framework for C/C++ libraries. Orchestrates harness generation, initial compilation, and multi-level experiment loop with automatic fuzzer escalation.

**Important:** The initial git commit MUST happen after harness-writer succeeds and BEFORE fuzz-loop begins. If harness-writer returns `STATUS: error`, the campaign aborts immediately.

**DO NOT MODIFY files in `campaigns/<target>/source/` — those are the target under test.**

## Phase 1: Toolchain Check

**Goal:** Ensure required fuzzing tools are available inside the Docker Sandbox.

1. Check for clang: `command -v clang >/dev/null 2>&1` or install via `apt-get install -y clang`
2. Check for libfuzzer: `command -v llvm-cov >/dev/null 2>&1` or install via `apt-get install -y libfuzzer-dev`
3. Check for AFL++: `command -v afl-fuzz >/dev/null 2>&1` or install via `apt-get install -y afl++`
4. Check for SymCC: `command -v symcc >/dev/null 2>&1`. If not found, document that Level 3 will be skipped in the campaign summary.
5. Hard stop if clang and libfuzzer-dev cannot be made available.

**Note on SymCC:** SymCC may require manual build from source on some systems. If apt install fails and SymCC is unavailable, log in the campaign's `operator.log`: "SymCC not available. Level 3 escalation will be skipped." and proceed.

## Phase 2: Campaign Setup

**Goal:** Create campaign directory structure and fetch/copy target source.

1. Parse arguments:
   - `$0` = target (required) — URL (starting with `http`) or local path
   - `$1` = campaign name (optional) — default to `basename $0` with `.git` stripped
2. Create directory structure:
   ```bash
   mkdir -p campaigns/<name>/source
   mkdir -p campaigns/<name>/corpus
   mkdir -p campaigns/<name>/crashes
   ```
3. Fetch source:
   - If `$0` starts with `http`: `git clone $0 campaigns/<name>/source/`
   - If `$0` is a local path: `cp -r $0 campaigns/<name>/source/`
4. Verify source directory is not empty. Hard stop if empty after clone/copy.

## Phase 3: Harness Generation

**Goal:** Generate initial libFuzzer harness via harness-writer skill.

1. Invoke harness-writer with structured arguments:
   ```
   CAMPAIGN_DIR: campaigns/<name>
   SOURCE_DIR: campaigns/<name>/source
   ```
2. Parse structured return from harness-writer (will contain `STATUS: ok` or `STATUS: error`)
3. If `STATUS: error`: **HARD STOP** with message: "harness-writer failed after 3 retries. Campaign aborted. Check source directory for API availability."
4. If `STATUS: ok`: Extract and log: `TARGETS`, `CORPUS_SIZE`, `SEED_TYPE`

## Phase 4: Initial Git Commit

**Goal:** Create the initial commit on main branch before experiment loop.

**This phase is owned by /fuzz, not by harness-writer or fuzz-loop.**

1. `cd campaigns/<name> && git init` (if not already initialized)
2. `git add -A && git commit -m "Initial harness: <TARGETS from harness-writer>"`
3. This creates the `main` branch with the initial commit. fuzz-loop will branch from this.

## Phase 5: Experiment Loop

**Goal:** Invoke fuzz-loop skill to run the multi-level iterative fuzzing campaign.

1. Invoke fuzz-loop with structured arguments:
   ```
   CAMPAIGN_DIR: campaigns/<name>
   TARGET: <name>
   ```
2. fuzz-loop runs until termination (20 experiments per level, 2 hours per level, or plateau detected).

## Phase 6: Summary

**Goal:** Present final campaign results.

1. Read `campaigns/<name>/results.csv`
2. Count experiments per fuzzer level
3. Extract final coverage, crash count, escalation history
4. Present summary: "Campaign complete. N experiments across L levels. Coverage: X → Y edges. Crashes: Z."
