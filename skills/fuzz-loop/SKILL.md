---
name: fuzz-loop
description: Karpathy-style iterative fuzzer harness optimization. Internal skill for /fuzz command.
user-invocable: false
---

# fuzz-loop

Runs the iterative fuzzer experiment loop. Iteratively improves `harness.c` against a compiled `fuzz_target` binary, measuring coverage improvements and finding crashes.

## $ARGUMENTS

```
CAMPAIGN_DIR: $CAMPAIGN_ROOT/<name>
TARGET: <name>
LEVEL: <1|2|3>
```

## Determine Level

Parse `$ARGUMENTS` for `LEVEL`.

| `LEVEL` | Workflow |
|---------|----------|
| 1 | READ `${CLAUDE_SKILL_DIR}/references/level-1-libfuzzer.md` |
| 2 | READ `${CLAUDE_SKILL_DIR}/references/level-2-afl.md` |
| 3 | READ `${CLAUDE_SKILL_DIR}/references/level-3-symcc.md` |

## Setup (before loading level workflow)

1. Parse `$ARGUMENTS` for `CAMPAIGN_DIR`, `TARGET`, and `LEVEL`
2. Verify prerequisites:
   - `CAMPAIGN_DIR/harness.c` exists
   - `CAMPAIGN_DIR/compile.sh` exists
   - `CAMPAIGN_DIR/corpus/` has at least one seed file
   - Git initialized with at least one commit on `main`
3. Compile if binary missing: `cd CAMPAIGN_DIR && bash compile.sh`
4. Initialize `results.csv` with header row if absent:
   ```
   experiment,timestamp,change_description,coverage_edges,corpus_size,crashes,total_execs,fuzzer_level,verdict
   ```
5. Create directories if missing: `mkdir -p CAMPAIGN_DIR/operator CAMPAIGN_DIR/reports`
6. Log to `operator/fuzz-loop.log`: "Level <LEVEL> started. Target: <TARGET>"
6. If `CAMPAIGN_DIR/../learnings.md` exists, READ it. These are lessons from prior campaigns — techniques that worked, patterns that failed, and reusable insights. Apply relevant lessons to your experiment planning. Do not blindly copy techniques — assess whether they apply to this target's characteristics.

## Core Rules

- **Edit only `harness.c`.** All files in `source/` are read-only.
- **5-minute time budget per experiment.**
- **Log everything.** Every experiment gets one row in `results.csv` and one section in `experiments.log`, even DISCARD experiments.
- **Git tracks kept experiments.** KEEP → commit + merge to main. DISCARD → delete branch.
- **Crash triage has priority.** Minimize, reproduce, analyze before pushing coverage.
- **Operator log captures discoveries.** Agent-level notes, diagnostic decisions, deviations.

## Data Schemas

### results.csv

```
experiment,timestamp,change_description,coverage_edges,corpus_size,crashes,total_execs,fuzzer_level,verdict
```

### experiments.log

```
## Experiment N (Level <L>)
Date: <ISO timestamp>

### Change
<one-line description>

### Hypothesis
<what you expected and why>

### Results
Coverage edges: <N> (delta: +/- from previous best)
Corpus size: <N>
Crashes: <N> (new this run: <M>)
Total execs: <N>
Fuzzer level: <L>

### Observation
<what actually happened>

### Decision
Verdict: KEEP / DISCARD
Reason: <specific justification>
```

### operator/fuzz-loop.log

```
- [HH:MM] <agent note>
- [HH:MM] 📌 DISCOVERY: <finding about target behavior>
- [HH:MM] 📌 DEVIATION: <why loop behavior was modified>
```

## Execute Level Workflow

READ the level workflow matched above. Follow its instructions exactly.

## Final Summary

When the level workflow terminates (plateau, 20 experiments, or 2 hours), append to `experiments.log`:

```
## Final Summary (Level <L>)
Total experiments at this level: <N>
Stop reason: <20 experiments | 2 hours | plateau | diminishing returns>
Coverage: <start edges> → <final edges>
Total crashes found: <N>
Best single experiment: <N> (+<delta> edges)
Key insight: <one sentence>
Remaining uncovered: <what paths were not reached and why>
```

Log to `operator/fuzz-loop.log`: "Level <L> complete. <stop reason>. Coverage: <N> edges."

Return results to `/fuzz` command.
