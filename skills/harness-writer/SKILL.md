---
name: harness-writer
description: Generate initial libFuzzer harness for a C/C++ library. Internal skill for /fuzz command.
context: fork
agent: fuzz-expert
user-invocable: false
---

# harness-writer

Generates an initial libFuzzer harness targeting the attack surface of a C/C++ library. Reads headers and source, identifies high-priority functions, writes `harness.c` and `compile.sh`, tests compilation, and creates seed corpus. Returns structured status for the `/fuzz` command to make the initial git commit.

## $ARGUMENTS

```
CAMPAIGN_DIR: $CAMPAIGN_ROOT/<name>
SOURCE_DIR: $CAMPAIGN_ROOT/<name>/source
```

## Logging

Throughout this process, maintain an operator log at `CAMPAIGN_DIR/operator/harness-writer.log`:

```
- [HH:MM] <agent note>
- [HH:MM] 📌 DISCOVERY: <finding about target API or structure>
- [HH:MM] 📌 DEVIATION: <why approach was modified>
```

Log: API surface assessment rationale, which functions were selected and why others were rejected, compilation failures and how they were diagnosed, seed corpus strategy decisions.

Create the directory if it doesn't exist: `mkdir -p CAMPAIGN_DIR/operator`

## Process

### Step 1: Read Inputs

1. Parse `$ARGUMENTS` block for `CAMPAIGN_DIR` and `SOURCE_DIR`
2. Verify `SOURCE_DIR` exists and is not empty

### Step 2: Discover API Surface

**Goal:** Identify public functions that take untrusted input and rank by attack surface.

1. Glob for all `*.h` files in `SOURCE_DIR` (recursive)
2. Read all header files to extract public function signatures
3. Identify functions matching these patterns:
   - Takes `const uint8_t *buf, size_t len` (buffer + size)
   - Takes `const char *str` (string input)
   - Takes `FILE *fp` (file input)
   - Takes opaque struct pointers that represent external data
4. Rank functions by attack surface priority:
   - Tier 1: Direct buffer/size input (highest priority — fuzzer bytes map directly)
   - Tier 2: Parses structured data (JSON, binary formats, images)
   - Tier 3: Does memory operations and allocations
   - Tier 4: String operations
5. Identify initialization and cleanup functions:
   - Init functions that must run before target functions (context setup)
   - Cleanup functions that must run after (resource deallocation)
6. Record target function names for the return status

### Step 3: Determine Compile Command

**Goal:** Build the complete clang compilation command.

1. Glob for all `*.c` files in `SOURCE_DIR` (recursive)
2. Construct clang command:
   ```
   clang -fsanitize=fuzzer,address -g -O1 \
       -o fuzz_target \
       harness.c <all .c files from SOURCE_DIR>
   ```
3. **CRITICAL:** Output binary MUST be named `fuzz_target` — this is the universal contract with fuzz-loop

### Step 4: Write Harness

**Goal:** Create initial `harness.c` targeting the highest-priority attack surface.

1. Write `CAMPAIGN_DIR/harness.c` with:
   - Standard includes: `#include <stdint.h>`, `#include <stddef.h>`, `#include <string.h>`
   - Include target library headers (relative path from harness.c to headers in `source/`)
   - `int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)` entry point
   - Initialization: Call init functions identified in Step 2 (if any)
   - Primary fuzzing path: Feed `data`/`size` into the highest-priority target function
   - At least one additional code path (e.g., different input parameters or API sequence)
   - Cleanup: Call cleanup functions (if any)
   - Return 0
   - Comments explaining which functions are targeted and why

2. **Structural reference:** Follow the standard libFuzzer harness pattern (init target, feed fuzzer bytes to API, cleanup) generalized for any C/C++ target

### Step 5: Write Compile Script

**Goal:** Create executable `compile.sh` with the correct compilation command.

1. Write `CAMPAIGN_DIR/compile.sh`:
   ```bash
   #!/bin/bash
   set -e
   clang -fsanitize=fuzzer,address -g -O1 \
       -o fuzz_target \
       harness.c <source .c files> \
       "$@"
   ```
2. Make executable: `chmod +x CAMPAIGN_DIR/compile.sh`
3. **CRITICAL:** `-o fuzz_target` is fixed — never varies

### Step 6: Test Compile (max 3 retries)

**Goal:** Verify the harness compiles and the binary is produced.

1. `cd CAMPAIGN_DIR && bash compile.sh` with attempt counter at 1
2. If exit code != 0:
   - Read compiler error output
   - Diagnose error (missing include, wrong function name, API mismatch)
   - Fix `harness.c` only — never modify source files
   - Increment attempt counter, retry (max 3 attempts total)
3. If still failing after 3 attempts:
   - Return `STATUS: error` (hard stop — no fallback)
   - Do NOT proceed to Step 7
4. If compilation succeeds and `fuzz_target` binary exists:
   - Proceed to Step 7

### Step 7: Create Seed Corpus

**Goal:** Generate initial test cases for the fuzzer.

1. Analyze the target input format from Step 2:
   - What did the highest-priority function expect?
   - Is there an inferable format (JSON, PNG, QR code, etc.)?

2. Two paths:
   - **Format-aware:** If input format is inferable (e.g., JSON parser expects `{}`, `[]`, `""`; image decoder expects minimal valid header bytes; string parser expects short valid strings):
     - Write 3-5 seed files in format-aware manner (e.g., `{}`, `[]`, short valid JSON objects)
     - Write to `CAMPAIGN_DIR/corpus/seed_01`, `seed_02`, etc.
   - **Generic fallback:** If format is not inferable:
     - Write generic seeds: empty file, single byte `\x00`, single byte `\xff`, 4-byte length-prefixed empty
     - Write to `CAMPAIGN_DIR/corpus/`
     - Note in return status: `SEED_TYPE: generic` (vs. `format-aware`)

### Step 8: Write Report

**Goal:** Capture the analysis and decisions as a persistent artifact.

Create `mkdir -p CAMPAIGN_DIR/reports` if it doesn't exist.

Write `CAMPAIGN_DIR/reports/harness-writer.md`:

```markdown
# Harness Generation Report

## Target
[Library name, language, brief description of what it does]

## API Surface Analysis
[Summary of header analysis: how many public functions found, how they were ranked]

### Selected Targets
[For each function targeted in the harness: name, signature, why it was selected, what tier]

### Rejected Candidates
[Functions considered but not targeted, with brief reasoning]

## Harness Architecture
[Description of the harness structure: how many paths, what each path does, how fuzzer bytes are mapped to inputs]

## Seed Corpus Strategy
[Format-aware or generic? What format was inferred? What seeds were created and why?]

## Compilation
[Attempts needed, any errors encountered and how they were resolved]
```

### Step 9: Return Structured Result

**Goal:** Signal completion status for `/fuzz` command to parse.

**On successful harness creation:**
```
STATUS: ok
HARNESS: CAMPAIGN_DIR/harness.c
COMPILE_CMD: CAMPAIGN_DIR/compile.sh
TARGETS: <comma-separated list of targeted function names>
CORPUS_SIZE: <N seeds created>
SEED_TYPE: format-aware|generic
```

**On failure (after 3 compilation attempts):**
```
STATUS: error
REASON: <what failed — e.g., "Compilation failed: undefined reference to target_parse" or "No suitable functions found in API">
ATTEMPTS: <N attempts made>
```

The `/fuzz` command will read `STATUS:` line and hard-stop if error.
