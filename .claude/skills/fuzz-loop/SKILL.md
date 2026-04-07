---
name: fuzz-loop
description: Karpathy-style iterative fuzzer harness optimization with automatic escalation. Internal skill for /fuzz command.
user-invocable: false
---

# fuzz-loop

Runs the iterative fuzzer experiment loop with automatic three-level fuzzer escalation. Iteratively improves `harness.c` against a compiled `fuzz_target` binary, measuring coverage improvements and finding crashes. Automatically escalates from libFuzzer (Level 1) to AFL++ with custom mutators (Level 2) to SymCC symbolic execution (Level 3) when plateaus are detected.

All experiments are logged to `results.csv` (metrics), `experiments.log` (detailed journal), and `operator.log` (agent-level notes).

## $ARGUMENTS

```
CAMPAIGN_DIR: campaigns/<name>
TARGET: <name>
```

## Core Rules

- **Edit only `harness.c`.** All files in `source/` are read-only. Do not modify them.
- **5-minute time budget per experiment.** Measure wall-clock time or use `-max_total_time=300`.
- **Log everything.** Every experiment gets one row in `results.csv` and one section in `experiments.log`, even DISCARD experiments.
- **Git tracks kept experiments.** KEEP experiments get a commit; DISCARD experiments get the branch deleted.
- **Crash triage has priority.** If crashes are found, minimize, reproduce, and analyze before pushing for more coverage.
- **Operator log captures escalations and discoveries.** Agent-level notes, diagnostic decisions, deviations from normal loop.

## Data Schemas

### results.csv

Header row (create if absent):
```
experiment,timestamp,change_description,coverage_edges,corpus_size,crashes,total_execs,fuzzer_level,verdict
```

Fields:
- `experiment`: Row number (1-indexed)
- `timestamp`: ISO 8601 timestamp of completion
- `change_description`: One-line summary of what changed in harness.c
- `coverage_edges`: Number of coverage edges discovered by fuzzer
- `corpus_size`: Number of test cases in corpus
- `crashes`: Total unique crashes found (cumulative across all experiments)
- `total_execs`: Total executions in this experiment
- `fuzzer_level`: 1=libFuzzer, 2=AFL++, 3=SymCC
- `verdict`: KEEP|DISCARD

Example row:
```
1,2026-04-06T14:22:34Z,Variable input dimensions,248,15,0,14523,1,KEEP
```

### experiments.log

Structured journal. One section per experiment:

```
## Experiment N (Level <L>)
Date: <ISO timestamp>

### Change
<one-line description of what was modified in harness.c>

### Hypothesis
<what you expected this change to do — which code paths you were trying to reach, what limitation you were addressing>

### Results
Coverage edges: <N> (delta: +/- from previous best)
Corpus size: <N>
Crashes: <N> (new this run: <M>)
Total execs: <N>
Fuzzer level: <1|2|3>

### Observation
<what actually happened — did the hypothesis hold? any surprises in the fuzzer output? unexpected behavior?>

### Decision
Verdict: KEEP / DISCARD
Reason: <specific justification based on results>
```

### operator.log

Agent-level log (append-only). Tracks discoveries, escalation decisions, deviations from normal loop.

```
## Session: <timestamp>
- [HH:MM] <agent note>
- [HH:MM] 📌 ESCALATION: Level <N> → Level <N+1>. Reason: <why coverage stalled>.
- [HH:MM] 📌 DISCOVERY: <finding about target behavior, constraint blocking coverage, etc.>
- [HH:MM] 📌 DEVIATION: <why loop behavior was modified — e.g., SymCC unavailable, git failed>
```

## Phase 0: Setup

**Goal:** Initialize campaign state and verify prerequisites.

1. Parse `$ARGUMENTS` for `CAMPAIGN_DIR` and `TARGET`
2. Verify prerequisites exist:
   - `CAMPAIGN_DIR/harness.c`
   - `CAMPAIGN_DIR/compile.sh`
   - `CAMPAIGN_DIR/fuzz_target` binary (or compile it now)
   - `CAMPAIGN_DIR/corpus/` with at least one seed file
   - Git repo initialized with at least one commit on `main`
3. Initialize state variables:
   - `current_level = 1`
   - `experiment_num = 1`
   - `consecutive_no_improvement = 0`
   - `consecutive_small_improvement = 0`
   - `best_coverage = 0`
4. Initialize `results.csv` with header row if absent
5. Log to `operator.log`: "Campaign started. Level 1 (libFuzzer). Target: <TARGET>"

## Phase 1: Level 1 — libFuzzer (Mutational Fuzzing)

**Goal:** Run the Karpathy experiment loop with libFuzzer for iterative harness optimization.

For each experiment at Level 1:

### 1. Branch

```bash
git checkout -b experiment-<N>
```

### 2. Modify harness.c

Think about how to improve code coverage. Consider these research directions (general, not target-specific):
- **Variable input dimensions from fuzzer bytes** — Let the fuzzer control width/height or similar dimensional parameters
- **Multiple API call sequences** — Chain different function calls in sequence within the same harness
- **Direct struct construction** — Bypass validation layers by constructing structs directly from fuzzer bytes
- **Boundary values** — Test zero-size, max-size, and edge case parameter values
- **Multiple code paths** — Exercise different branches within the same harness (if statements, loops, error paths)
- **Target-specific directions** — Read source code in `source/` mid-loop to identify uncovered paths and constraints

### 3. Compile

```bash
cd CAMPAIGN_DIR && bash compile.sh
```

If compilation fails: diagnose, fix `harness.c`, retry (max 3 attempts). If still failing after 3 attempts: log failure to `experiments.log`, DISCARD this experiment, continue to next experiment without aborting the campaign.

### 4. Fuzz (5-minute budget)

```bash
mkdir -p CAMPAIGN_DIR/crashes
cd CAMPAIGN_DIR
./fuzz_target corpus/ crashes/ \
    -max_total_time=300 \
    -print_final_stats=1 \
    2>&1 | tee run_output.txt
```

### 5. Measure Results

Extract from `run_output.txt`:
- `cov`: coverage edges discovered
- `corp`: corpus size
- `crashes`: number of unique crashes
- `execs`: total executions

Use grep to extract: `grep -E "cov:|#[0-9]+ DONE" run_output.txt | tail -5`

### 6. Record to results.csv

Append one row with all fields including `fuzzer_level=1` and `verdict=KEEP|DISCARD`

### 7. Record to experiments.log

Append full `## Experiment N (Level 1)` section with all subsections

### 8. KEEP/DISCARD Decision

- **KEEP if:** coverage edges increased OR new unique crashes found
- **DISCARD if:** coverage stayed same or decreased AND no new crashes

### 9. Git Commit (if KEEP)

```bash
git add harness.c experiments.log results.csv operator.log
git commit -m "Experiment <N>: <description> — cov:<edges> crashes:<crashes>"
git checkout main
git merge experiment-<N>
```

If DISCARD:
```bash
git checkout main
git branch -D experiment-<N>
```

### 10. Crash Triage (if new crashes)

1. Minimize each new crash: `./fuzz_target -minimize_crash=1 crashes/<crash_file>`
2. Reproduce with ASan: `./fuzz_target crashes/<crash_file> 2>&1 | tee crash_analysis_<N>.txt`
3. Log crash details to `experiments.log`: bug class, file/line, stack trace, memory location

### 11. Plateau Detection

- No coverage improvement → `consecutive_no_improvement += 1`
- Improvement < 5 edges → `consecutive_small_improvement += 1` and reset `consecutive_no_improvement = 0`
- Improvement >= 5 edges → reset both counters to 0
- If `consecutive_no_improvement >= 3` → **PLATEAU DETECTED** → escalate to Level 2
- If `consecutive_small_improvement >= 3` → try one fundamentally different approach in the next experiment; if next also < 5 edges → escalate to Level 2

### 12. Termination Check at Level 1

- 20 experiments at Level 1 completed → escalate to Level 2
- 2 hours elapsed at Level 1 → escalate to Level 2

## Phase 2: Escalation to Level 2 — AFL++ (Structure-Aware Mutation)

**Trigger:** Level 1 plateau (3 consecutive no-improvement experiments), OR 20 experiments, OR 2 hours elapsed.

### 1. Diagnose Coverage Stall

**Goal:** Identify the specific constraint blocking further coverage improvement.

1. Read `source/` headers and key implementation files
2. Read `experiments.log` to understand which approaches were already tried
3. Identify the blocking constraint:
   - Magic number check (e.g., `\x89PNG` for PNG images)?
   - CRC/checksum validation?
   - Length-prefixed or structured format requirement?
   - Complex state machine?
   - Polynomial equation or hash function?
4. Log diagnosis to `operator.log`: "📌 ESCALATION: Level 1 → Level 2. Diagnosis: <specific constraint blocking coverage>"

### 2. Write AFL++ Custom Mutator

Create `CAMPAIGN_DIR/custom_mutator.c` targeting the diagnosed constraint.

The mutator must implement the AFL++ custom mutator API:
```c
size_t afl_custom_mutate(unsigned char *buf, size_t buf_size, unsigned char *add_buf, size_t add_buf_size, size_t max_size);
```

Optionally:
```c
void afl_custom_init();
void afl_custom_deinit();
```

**Examples:**
- If blocked by magic number `\x89PNG`: mutator ensures those bytes are always present at offset 0
- If blocked by checksum: mutator recalculates checksum after each mutation
- If blocked by length prefix: mutator ensures length field matches actual data length

### 3. Rewrite compile.sh for AFL++

Replace `CAMPAIGN_DIR/compile.sh`:
```bash
#!/bin/bash
set -e
# Level 2: AFL++ with custom mutator
CC=afl-clang-fast
AFL_USE_ASAN=1 $CC -o fuzz_target \
    harness.c <source .c files>
# Compile custom mutator to .so
clang -shared -fPIC -o custom_mutator.so custom_mutator.c
```

### 4. Continue Loop at Level 2

Run AFL++ with custom mutator:
```bash
AFL_CUSTOM_MUTATOR_LIBRARY=./custom_mutator.so \
AFL_CUSTOM_MUTATOR_ONLY=1 \
afl-fuzz -i corpus/ -o afl_output/ -t 5000 -- ./fuzz_target @@
```

- Time budget: 5 minutes per experiment
- Measure coverage: `afl-showmap -o /dev/null -i afl_output/ -- ./fuzz_target @@`
- Merge new corpus entries: copy new files from `afl_output/queue/` to `corpus/`
- Same KEEP/DISCARD logic as Level 1
- Same plateau detection (3 consecutive no-improvement → escalate to Level 3)
- Same termination (20 experiments OR 2 hours)
- Log `fuzzer_level=2` to `results.csv`

## Phase 3: Escalation to Level 3 — SymCC (Symbolic Execution)

**Trigger:** Level 2 plateau, OR 20 experiments at Level 2, OR 2 hours elapsed.

### 1. Diagnose Mathematical Constraints

1. Read source for mathematically constrained paths (hash functions, CRC, polynomial arithmetic, ECC, cryptographic checks)
2. Log diagnosis to `operator.log`: "📌 ESCALATION: Level 2 → Level 3. Diagnosis: <mathematical constraint — e.g., CRC32 at line N>"

### 2. Check SymCC Availability

```bash
command -v symcc >/dev/null 2>&1
```

If NOT found:
- Log to `operator.log`: "📌 DEVIATION: SymCC not available. Level 3 skipped. Writing Final Summary."
- Skip to Phase 4 (Final Summary)

### 3. Rewrite compile.sh for SymCC

Replace `CAMPAIGN_DIR/compile.sh`:
```bash
#!/bin/bash
set -e
# Level 3: SymCC symbolic execution
symcc -o fuzz_target \
    harness.c <source .c files>
```

### 4. Run SymCC Symbolic Execution

Generate new inputs by solving path constraints:
```bash
mkdir -p symcc_output
for f in corpus/*; do
    symcc_set_input "$f" ./fuzz_target
done
# Or use symcc-fuzzing-helper if available
```

- SymCC generates new inputs by symbolically executing the harness and solving path constraints
- Collect generated inputs into `corpus/`
- After each SymCC pass, run generated inputs through the binary to measure coverage
- Time budget: 5 minutes per "experiment" (one SymCC pass + coverage measurement)
- Same KEEP/DISCARD/git/logging logic
- `fuzzer_level=3` in `results.csv`

### 5. Termination at Level 3

- 20 experiments OR 2 hours at Level 3 → Final Summary

## Phase 4: Final Summary

**Triggered:** When stopping at any level (20 experiments, 2 hours, plateau, or Level 3 unavailable).

Append to `experiments.log`:

```
## Final Summary
Total experiments: <N> (Level 1: <N1>, Level 2: <N2>, Level 3: <N3>)
Stop reason: <20 experiments | 2 hours | plateau detected | diminishing returns | SymCC unavailable>
Coverage progression: <start edges> → <final edges> (<percentage change>)
Total crashes found: <N>
Best single experiment: <N> with <delta> edge improvement
Escalation history: <"Stayed at Level 1" | "Escalated to Level 2 at experiment N: <reason>" | "Escalated to Level 3 at experiment M: <reason>" | "Level 3 skipped (SymCC unavailable)">
Key insight: <one sentence — what was the most effective research direction?>
Remaining uncovered paths: <analysis of what code paths were never reached and why>
```

Log to `operator.log`: "Campaign complete. <stop reason>. Final coverage: <N> edges. Total: <N> experiments."

Return summary to `/fuzz` command with final statistics.
