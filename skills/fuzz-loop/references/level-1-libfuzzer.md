# Level 1: libFuzzer — Mutational Fuzzing

You are running the Karpathy experiment loop with libFuzzer. Your goal is to iteratively improve `harness.c` to maximize code coverage and find crashes through mutational fuzzing.

## The Experiment Loop

For each experiment:

### 1. Branch

```bash
git checkout -b experiment-<N>
```

### 2. Modify harness.c

Think about how to improve code coverage. Research directions, roughly ordered by expected impact:

- **Read the source code** — Before writing any harness change, read implementation files in `source/` to understand what specific input structures the code expects. Look for: magic numbers, format headers, checksum/CRC validation, length-prefixed fields, state machines, mathematical constraints (polynomial arithmetic, error correction codes). Understanding the target's internal expectations is the highest-leverage research direction — in practice, the biggest coverage gains come from understanding the target, not from clever mutation.
- **Build domain-specific generators** — When you identify a structural constraint in the source (e.g., a checksum, a format header, an error correction code), implement the solution directly in the harness as a generator path. Compute the correct value and let the fuzzer explore the result space, rather than hoping mutation discovers valid inputs. Domain-specific generators consistently outperform mutation for structured formats.
- **Variable input dimensions from fuzzer bytes** — Let the fuzzer control width/height or similar dimensional parameters via the first few input bytes
- **Multiple API call sequences** — Chain different target function calls within the same harness
- **Direct struct construction** — Bypass validation layers by constructing target structs directly from fuzzer bytes
- **Boundary values** — Test zero-size, max-size, and edge case parameter values
- **Multiple code paths** — Use input bytes as selectors to exercise different branches

### 3. Compile

```bash
cd CAMPAIGN_DIR && bash compile.sh
```

If compilation fails: diagnose, fix `harness.c`, retry (max 3 attempts). If still failing: DISCARD this experiment, log the failure, continue to next experiment.

### 4. Fuzz (5-minute budget)

```bash
mkdir -p crashes
./fuzz_target corpus/ crashes/ \
    -max_total_time=300 \
    -rss_limit_mb=2048 \
    -print_final_stats=1 \
    2>&1 | tee run_output.txt
```

**`-rss_limit_mb=2048`**: Prevents the fuzzer from consuming all container memory. If the sandbox has more or less RAM, adjust accordingly. Without this, libFuzzer can OOM-kill the entire container (exit code 137).

**Do NOT pipe fuzzer output through `tail`, `head`, or `grep` during the run.** The `tee` command streams output to both the terminal and the file — let it stream. The operator needs to see coverage progress (`cov:`, `NEW`, `REDUCE`) in real time.

### 5. Measure Results

Extract from `run_output.txt`:
- `cov`: coverage edges discovered
- `corp`: corpus size
- `crashes`: unique crashes
- `execs`: total executions

```bash
grep -E "cov:|#[0-9]+ DONE" run_output.txt | tail -5
```

### 6. Record

**results.csv:** Append one row with `fuzzer_level=1`.

**experiments.log:** Append full `## Experiment N (Level 1)` section with Change, Hypothesis, Results, Observation, Decision subsections.

### 7. KEEP or DISCARD

- **KEEP if:** coverage edges increased OR new unique crashes found
- **DISCARD if:** coverage stayed same or decreased AND no new crashes

### 8. Git

If KEEP:
```bash
git add harness.c experiments.log results.csv operator/fuzz-loop.log
git commit -m "Experiment <N>: <description> — cov:<edges> crashes:<crashes>"
git checkout main
git merge experiment-<N>
```

If DISCARD:
```bash
git checkout main
git branch -D experiment-<N>
```

### 9. Crash Triage (if new crashes found)

Crashes take priority over coverage optimization.

1. Minimize: `./fuzz_target -minimize_crash=1 crashes/<crash_file>`
2. Reproduce with ASan: `./fuzz_target crashes/<crash_file> 2>&1 | tee crash_analysis_<N>.txt`
3. Log to `experiments.log`: bug class (from ASan output), file and line, stack trace summary

### 10. Plateau Detection

Track consecutive experiments with no improvement:

- No coverage improvement → `consecutive_no_improvement += 1`
- Improvement < 5 edges → `consecutive_small_improvement += 1`, reset `consecutive_no_improvement = 0`
- Improvement >= 5 edges → reset both counters to 0

**Plateau triggers:**
- `consecutive_no_improvement >= 3` → Enter RECOVERY phase before escalating:
  1. Read source code in `source/` — identify the specific constraint blocking the remaining coverage
  2. Diagnose: what input structure does the uncovered code expect? (format validation, checksum, mathematical constraint, state machine?)
  3. Try one fundamentally different approach based on diagnosis — e.g., build a domain-specific generator that computes valid format structures, implement constraint math in the harness, construct valid protocol messages
  4. Run one more experiment with this approach
  5. If this experiment gains >= 5 edges → reset both counters to 0, continue loop
  6. If this experiment gains < 5 edges → STOP. Report plateau to `/fuzz` command.
- `consecutive_small_improvement >= 3` → try one fundamentally different approach. If the next experiment also gains < 5 edges → STOP. Report diminishing returns.

### 11. Termination

Stop the loop and return results when ANY of these conditions is met:

- **Plateau detected** (3 consecutive no-improvement experiments + recovery attempt failed)
- **Diminishing returns** (3 consecutive < 5 edge gains, plus one more attempt that also < 5)
- **20 experiments completed** at this level
- **2 hours elapsed** at this level

When stopping: write the Final Summary section per SKILL.md instructions, then return control to the `/fuzz` command.
