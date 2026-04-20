---
description: Run a fuzzing campaign against a C/C++ library
argument-hint: <target-repo-or-path> [campaign-name]
---

# /fuzz — Automated Fuzzing Campaign Orchestrator

Orchestrates the full fuzzing campaign lifecycle: toolchain setup, source fetching, harness generation, and multi-level experiment loop with automatic fuzzer escalation.

**This command manages level transitions.** It invokes the fuzz-loop skill once per level, reads results, and decides whether to escalate. The fuzz-loop skill only sees the current level's instructions.

**DO NOT MODIFY files in `$CAMPAIGN_ROOT/<target>/source/` — those are the target under test.**

## Campaign Data Location

All campaign data lands outside the grindstone source tree, in an XDG data directory:

```bash
CAMPAIGN_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/grindstone/campaigns"
mkdir -p "$CAMPAIGN_ROOT"
```

Campaign artifacts (source, corpus, crashes, logs, reports) persist across sessions and are never committed to the grindstone source tree. Export `CAMPAIGN_ROOT` at the start of every shell block that references campaign paths.

## Phase 0: Campaign Resume Check

**Goal:** Detect existing campaign state and skip to the right phase.

Before starting a new campaign, check if `$CAMPAIGN_ROOT/<name>` already exists:

1. Parse the campaign name from arguments (same logic as Phase 2 step 1)
2. If `$CAMPAIGN_ROOT/<name>/experiments.log` does NOT exist → new campaign, proceed to Phase 1
3. If `experiments.log` exists, check for Final Summary sections:

| State Found | Action |
|-------------|--------|
| No Final Summary for any level | Campaign was interrupted mid-level. Proceed to Phase 1 (toolchain), skip Phase 2-4 (setup already done), resume the current level's fuzz-loop |
| Final Summary for Level 1, no Level 2 experiments | Level 1 complete. Proceed to Phase 1 (toolchain), then Phase 5a (diagnosis), then Phase 6 (Level 2) |
| Final Summary for Level 2, no Level 3 experiments | Levels 1-2 complete. Proceed to Phase 1 (toolchain), then Phase 7 (Level 3) |
| Final Summary for Level 3 or all levels complete | Campaign already finished. Proceed to Phase 8 (summary) if no reports/campaign.md exists, otherwise inform the operator the campaign is complete |

4. Log to `$CAMPAIGN_ROOT/<name>/operator/campaign.log`: "Campaign resumed. Detected state: <state>. Skipping to Phase <N>."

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
   mkdir -p $CAMPAIGN_ROOT/<name>/source $CAMPAIGN_ROOT/<name>/corpus $CAMPAIGN_ROOT/<name>/crashes
   ```
3. Fetch source:
   - URL: `git clone $0 $CAMPAIGN_ROOT/<name>/source/`
   - Local path: `cp -r $0/* $CAMPAIGN_ROOT/<name>/source/`
4. Verify: `ls $CAMPAIGN_ROOT/<name>/source/*.h $CAMPAIGN_ROOT/<name>/source/**/*.h 2>/dev/null`
   - Hard stop if no header files found.

## Phase 3: Harness Generation

**Goal:** Generate initial harness via harness-writer skill (forked, uses fuzz-expert agent).

1. Invoke `harness-writer` skill:
   ```
   CAMPAIGN_DIR: $CAMPAIGN_ROOT/<name>
   SOURCE_DIR: $CAMPAIGN_ROOT/<name>/source
   ```
2. Parse return:
   - `STATUS: ok` → proceed. Log targets and corpus size.
   - `STATUS: error` → **HARD STOP.** "Harness generation failed. Campaign aborted."

## Phase 4: Initial Git Commit

**Goal:** Create baseline commit on main before experiment loop.

**This phase is owned by /fuzz. Not harness-writer. Not fuzz-loop.**

```bash
cd $CAMPAIGN_ROOT/<name>
git init
git add -A
git commit -m "Initial harness: <TARGETS from harness-writer>"
```

## Phase 5: Level 1 — libFuzzer

**Goal:** Run the Karpathy experiment loop with mutational fuzzing.

Invoke `fuzz-loop` skill:
```
CAMPAIGN_DIR: $CAMPAIGN_ROOT/<name>
TARGET: <name>
LEVEL: 1
```

When fuzz-loop returns, read its Final Summary from `experiments.log`:
- **Stop reason: plateau or diminishing returns** → proceed to Phase 5a (diagnose)
- **Stop reason: 20 experiments or 2 hours** → proceed to Phase 5a (diagnose)
- **Stop reason: manual** → proceed to Phase 8 (summary)

## Phase 5a: Pre-Escalation Diagnosis

**Goal:** Classify the plateau cause before deciding whether to escalate fuzzers.

Read the Final Summary and `operator/fuzz-loop.log` from Level 1. Classify:

- **Fuzzer limitation**: The harness already understands the target (agent read source, built structured generators, attempted domain-specific approaches in the recovery phase) but random mutation cannot satisfy remaining structural constraints (checksums, magic numbers, format validation). → **Escalate to Level 2** (AFL++ with custom mutator targeting the specific constraint).

- **Harness understanding gap**: The harness exercises surface-level API calls but hasn't built generators targeting the deep constraints. The agent may not have read source deeply enough during the recovery phase. → **Log as deviation** in `operator/fuzz-loop.log`. Note: Level 2's Step 1 (Diagnose the Coverage Stall) forces source reading before writing the custom mutator, which addresses this gap. Proceed to Level 2 — the diagnosis step will catch what Level 1 missed.

Log the classification to `$CAMPAIGN_ROOT/<name>/operator/campaign.log`:
```
📌 DIAGNOSIS: Level 1 plateau classified as <fuzzer limitation | harness understanding gap>. Evidence: <specific observation from Final Summary>.
```

## Phase 6: Level 2 — AFL++ (if escalating)

**Goal:** Run structure-aware fuzzing targeting the constraints that blocked Level 1.

Check: is `afl-fuzz` available? If not, log deviation and skip to Phase 8.

Invoke `fuzz-loop` skill:
```
CAMPAIGN_DIR: $CAMPAIGN_ROOT/<name>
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
CAMPAIGN_DIR: $CAMPAIGN_ROOT/<name>
TARGET: <name>
LEVEL: 3
```

When fuzz-loop returns, proceed to Phase 8.

## Phase 8: Campaign Summary

**Goal:** Write persistent campaign report, append learnings, present final results.

### Step 1: Read campaign data

1. Read `$CAMPAIGN_ROOT/<name>/results.csv`
2. Read final summary sections from `$CAMPAIGN_ROOT/<name>/experiments.log`
3. Read all files in `$CAMPAIGN_ROOT/<name>/operator/` for escalation history and agent decisions

### Step 2: Write REPORT.md

Read all files in `$CAMPAIGN_ROOT/<name>/reports/` for harness-writer and other agent reports.

Write `$CAMPAIGN_ROOT/<name>/reports/campaign.md`:

```markdown
# <Campaign Name> — Fuzzing Campaign Report

## Summary
[1-3 sentences: target, levels run, total experiments, final coverage, crashes found]

## Coverage Progression
[Table with one row per experiment across all levels:]

| Exp | Edges | Delta | Method | Level | Verdict |
|-----|-------|-------|--------|-------|---------|
| ... | ... | ... | ... | ... | ... |

## Breakthrough Techniques
[For each experiment with >= 20 edge gain: what changed, why it worked, which source code insight drove it]

## Key Lessons
[3-5 reusable lessons from this campaign. Structure each as: lesson statement + evidence from this campaign]

## Remaining Uncovered
[What code paths were not reached and why — from the final level's Final Summary]
```

### Step 3: Append to campaign learnings

If `$CAMPAIGN_ROOT/learnings.md` does not exist, create it:
```markdown
# Campaign Learnings

Accumulated lessons from fuzzing campaigns. Read by fuzz-loop at the start of each new campaign.
```

Append to `$CAMPAIGN_ROOT/learnings.md`:

```markdown
## <Campaign Name> (<date>)
Target: <target description>
Levels run: <1 | 1→2 | 1→2→3>
Final coverage: <N> edges

### Lessons
- <lesson 1 from REPORT.md Key Lessons>
- <lesson 2>
- ...

### Effective Techniques
- <technique that produced biggest gains, with context about what target characteristics made it effective>
```

### Step 4: Present terminal summary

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

Report: $CAMPAIGN_ROOT/<name>/reports/campaign.md
Learnings: $CAMPAIGN_ROOT/learnings.md
Results: $CAMPAIGN_ROOT/<name>/results.csv
Journal: $CAMPAIGN_ROOT/<name>/experiments.log
Operator logs: $CAMPAIGN_ROOT/<name>/operator/
Crashes: $CAMPAIGN_ROOT/<name>/crashes/
```
