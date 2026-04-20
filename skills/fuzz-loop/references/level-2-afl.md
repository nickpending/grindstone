# Level 2: AFL++ — Structure-Aware Mutation

libFuzzer has plateaued. Random mutation cannot reach the remaining code paths. You are now escalating to AFL++ with a custom mutator that targets the specific constraints blocking coverage.

## Step 1: Diagnose the Coverage Stall

Before writing any code, understand WHY coverage stalled.

1. Read `experiments.log` — what approaches were already tried at Level 1?
2. Read key source files in `source/` — what specific constraints block the remaining paths?
3. Classify the blocker:
   - **Magic number / header check** — code expects specific bytes at specific offsets
   - **Checksum / CRC validation** — code rejects inputs where computed checksum doesn't match
   - **Length-prefixed format** — code reads a length field then reads that many bytes
   - **Structured format requirement** — code expects hierarchical data (e.g., tagged fields, nested structures)
   - **State machine** — code transitions through states that require specific input sequences
   - **Mathematical constraint** — polynomial equations, error correction codes, hash functions

4. Log diagnosis to `operator/fuzz-loop.log`:
   ```
   📌 ESCALATION: Level 1 → Level 2. Diagnosis: <specific constraint and which source file/line>
   ```

## Step 2: Write the Custom Mutator

Create `CAMPAIGN_DIR/custom_mutator.c` targeting the diagnosed constraint.

The mutator implements the AFL++ custom mutator API:

```c
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* Called once at startup */
void *afl_custom_init(void *afl, unsigned int seed) {
    srand(seed);
    return NULL;
}

/* Called for each mutation. Return the new size of buf. */
size_t afl_custom_mutate(void *data, unsigned char *buf, size_t buf_size,
                          unsigned char *add_buf, size_t add_buf_size,
                          size_t max_size) {
    // Your structure-aware mutation logic here.
    // Mutate the input while preserving the structural constraint
    // that the target code expects.
    return buf_size;
}

void afl_custom_deinit(void *data) {
    // Cleanup if needed
}
```

**Mutation strategies by constraint type:**

| Constraint | Mutator Approach |
|-----------|-----------------|
| Magic number | Always write correct magic bytes, mutate everything else |
| Checksum | Mutate payload, then recalculate and update checksum field |
| Length prefix | Mutate payload, then update length field to match |
| Structured format | Mutate within valid structural boundaries (e.g., change field values but keep field delimiters) |
| State machine | Generate valid state transition sequences, then corrupt individual transitions |

## Step 3: Rewrite compile.sh for AFL++

Replace `CAMPAIGN_DIR/compile.sh`:

```bash
#!/bin/bash
set -e
# Level 2: AFL++ with custom mutator
CC=afl-clang-fast
AFL_USE_ASAN=1 $CC -o fuzz_target \
    harness.c <source .c files>
# Compile custom mutator to shared library
clang -shared -fPIC -o custom_mutator.so custom_mutator.c
```

Make executable: `chmod +x compile.sh`

**CRITICAL:** Output binary MUST be named `fuzz_target`.

## Step 4: Compile and Verify

```bash
cd CAMPAIGN_DIR && bash compile.sh
```

If compilation fails: diagnose, fix `custom_mutator.c` or `harness.c`, retry (max 3 attempts).

## Step 5: Run the Experiment Loop with AFL++

For each experiment, same loop structure as Level 1 but with AFL++ invocation:

### Run AFL++

```bash
AFL_CUSTOM_MUTATOR_LIBRARY=./custom_mutator.so \
AFL_CUSTOM_MUTATOR_ONLY=1 \
timeout 300 afl-fuzz -i corpus/ -o afl_output/ -t 5000 -- ./fuzz_target @@
```

### Measure Coverage

```bash
afl-showmap -C -i afl_output/queue/ -o /dev/null -- ./fuzz_target @@
```

Count edges from afl-showmap output.

### Merge Corpus

Copy new inputs from `afl_output/queue/` to `corpus/`:
```bash
cp afl_output/queue/id:* corpus/ 2>/dev/null || true
```

### Record, KEEP/DISCARD, Git

Same rules as Level 1. Use `fuzzer_level=2` in `results.csv`.

### Plateau Detection

Same rules: 3 consecutive no-improvement → STOP and report plateau to `/fuzz` command.

### Termination

- Plateau (3 consecutive no-improvement)
- 20 experiments at Level 2
- 2 hours elapsed at Level 2

When stopping: write Final Summary per SKILL.md, return to `/fuzz` command.

## Notes

- Coverage numbers from AFL++ (`afl-showmap`) and libFuzzer (`cov:`) are measured differently. They are not directly comparable. Note this in `operator/fuzz-loop.log` at the start of Level 2.
- The custom mutator is the key artifact. If it targets the wrong constraint, coverage won't improve. Re-diagnose if the first 3 experiments show no gain.
- `harness.c` can still be improved at Level 2 — the mutator helps the fuzzer, the harness helps the coverage.
