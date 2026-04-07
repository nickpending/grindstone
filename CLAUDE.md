# Grindstone

Target-agnostic fuzzing campaign framework using the Karpathy autoresearch loop.

## What This Is

Grindstone automates libFuzzer harness development for C/C++ libraries. Given a target library, it:
1. Analyzes the API surface
2. Generates an initial fuzzer harness
3. Runs an iterative experiment loop to optimize coverage and find crashes

The pattern was proven on the quirc QR-code library (369 to 593 coverage edges, 98% coverage in 15 experiments) and generalized to work with any C/C++ target.

## How It Works

Run inside a Docker Sandbox with Claude Code:
```
docker sandbox run claude . -- --dangerously-skip-permissions
```

Then invoke:
```
/fuzz <target-repo-or-path> [campaign-name]
```

The `/fuzz` command orchestrates three phases:
1. **Toolchain check** — installs clang, llvm, libfuzzer-dev if needed
2. **Harness generation** — the harness-writer skill reads source headers, identifies high-priority functions, writes `harness.c` and `compile.sh`
3. **Experiment loop** — the fuzz-loop skill iterates: branch, modify harness, compile, fuzz 5 min, measure, keep/discard, repeat

## Campaign Directory Structure

Each target gets its own campaign directory:

```
campaigns/<target>/
  source/         # Target library code (read-only during loop)
  harness.c       # Fuzzer harness (the single editable file)
  compile.sh      # Compile command for the harness + library
  fuzz_target     # Compiled fuzzer binary
  corpus/         # Fuzzer corpus (grown during runs)
  crashes/        # Crashing inputs (saved by fuzzer)
  experiments.log # Detailed research journal
  results.csv     # Machine-readable metrics per experiment
```

## The Karpathy Loop

Each experiment:
1. Branch from main
2. Modify `harness.c` with a hypothesis about improving coverage
3. Compile with `compile.sh`
4. Run fuzzer for 5 minutes
5. Measure coverage edges, corpus size, crashes
6. KEEP if coverage improved or crashes found, DISCARD otherwise
7. Git commit (kept) or revert (discarded)
8. Repeat until termination condition

Termination: 20 experiments, 2 hours, plateau (3 no-improvement), or diminishing returns.

## Key Rules

- Only `harness.c` is editable during the loop — source files are read-only
- Every experiment is logged in both CSV and journal format
- Git tracks every experiment — full reproducibility
- Crash triage takes priority over coverage optimization
- Research directions come from reading the target's source code, not from hardcoded suggestions
