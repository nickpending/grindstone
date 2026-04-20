# Level 3: SymCC — Symbolic Execution

AFL++ with custom mutators has plateaued. The remaining uncovered paths involve mathematical constraints that even structure-aware mutation cannot satisfy. Symbolic execution solves path constraints algebraically to generate inputs that reach specific code paths.

## Step 1: Diagnose the Mathematical Constraints

1. Read `experiments.log` from Levels 1 and 2 — what was tried and why it didn't work
2. Read source files for mathematically constrained paths:
   - Hash functions or CRC checks
   - Polynomial arithmetic (GF(256), Reed-Solomon, etc.)
   - Error correction code validation
   - Cryptographic operations
   - Complex numerical conditions
3. Log to `operator/fuzz-loop.log`:
   ```
   📌 ESCALATION: Level 2 → Level 3. Diagnosis: <mathematical constraint — e.g., GF(256) polynomial at line N of decode.c>
   ```

## Step 2: Check SymCC Availability

```bash
command -v symcc >/dev/null 2>&1
```

**If SymCC is NOT available:**
- Log to `operator/fuzz-loop.log`: "📌 DEVIATION: SymCC not available. Level 3 skipped."
- STOP. Write Final Summary per SKILL.md. Return to `/fuzz` command with `symcc_available: false`.

**If available:** proceed.

## Step 3: Rewrite compile.sh for SymCC

Replace `CAMPAIGN_DIR/compile.sh`:

```bash
#!/bin/bash
set -e
# Level 3: SymCC symbolic execution
symcc -o fuzz_target \
    harness.c <source .c files>
```

**CRITICAL:** Output binary MUST be named `fuzz_target`.

## Step 4: Compile

```bash
cd CAMPAIGN_DIR && bash compile.sh
```

If compilation fails: diagnose, fix, retry (max 3 attempts). SymCC has stricter compilation requirements than clang — some code patterns may need adjustment in `harness.c`.

## Step 5: Run the Experiment Loop with SymCC

SymCC works differently from libFuzzer and AFL++. Instead of running a fuzzer with mutation feedback, you run the target binary with SymCC instrumentation on existing corpus inputs. SymCC traces the execution symbolically and generates new inputs that satisfy unsolved branch conditions.

### For each experiment:

#### 1. Branch

```bash
git checkout -b experiment-<N>
```

#### 2. Modify harness.c (optional)

At Level 3, harness improvements may focus on:
- Simplifying the path to the constrained code (removing unnecessary branches)
- Adding additional entry points for different constrained paths
- Restructuring how fuzzer bytes map to mathematical inputs

#### 3. Run SymCC on Corpus Inputs

```bash
mkdir -p symcc_output
export SYMCC_OUTPUT_DIR=symcc_output
for f in corpus/*; do
    timeout 30 ./fuzz_target < "$f" 2>/dev/null || true
done
```

SymCC generates new inputs in `symcc_output/` that solve the path constraints encountered during symbolic execution of each corpus input.

#### 4. Measure New Coverage

Run the newly generated inputs through a coverage-instrumented binary to count new edges:

```bash
# Recompile with libFuzzer instrumentation for measurement
clang -fsanitize=fuzzer,address -g -O1 -o fuzz_measure \
    harness.c <source .c files>

# Run each SymCC-generated input
for f in symcc_output/*; do
    ./fuzz_measure "$f" 2>/dev/null || true
done
```

Extract coverage from the measurement run.

#### 5. Merge Corpus

Copy SymCC-generated inputs that increased coverage into `corpus/`:
```bash
cp symcc_output/* corpus/ 2>/dev/null || true
```

#### 6. Record, KEEP/DISCARD, Git

Same rules as previous levels. Use `fuzzer_level=3` in `results.csv`.

### Plateau Detection

Same rules: 3 consecutive no-improvement → STOP.

At Level 3, if SymCC cannot solve the remaining constraints, this likely represents the true ceiling for automated analysis. The remaining uncovered paths may require:
- Manual analysis by a security researcher
- Domain-specific custom test generators
- Different symbolic execution backends (KLEE, QSYM)

Document these observations in the Final Summary.

### Termination

- Plateau (3 consecutive no-improvement)
- 20 experiments at Level 3
- 2 hours elapsed at Level 3

When stopping: write Final Summary per SKILL.md, return to `/fuzz` command.

## Notes

- SymCC is slower per-input than mutational fuzzers but solves constraints that mutation never reaches
- The corpus from Levels 1 and 2 is critical — SymCC extends from the frontier, it doesn't start from scratch
- SymCC may not be available in all environments (requires LLVM instrumentation pass). Graceful skip is built in.
- Coverage measurement at Level 3 requires a separate instrumented binary (`fuzz_measure`) since the SymCC binary has different instrumentation
