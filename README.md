# Grindstone — Target-Agnostic Fuzzing Campaign Framework

Grindstone automates iterative fuzzing campaign development for C/C++ libraries. It generalizes the Karpathy autoresearch loop to any target, with automatic escalation through three fuzzer tiers: libFuzzer (mutational) → AFL++ (structure-aware) → SymCC (symbolic execution).

Grindstone identifies high-priority attack surfaces, generates initial harnesses, and runs a closed-loop experiment cycle that automatically escalates when coverage plateaus. The goal is to minimize the human time spent on harness scaffolding and repetitive fuzzer tuning.

## Requirements

- **Claude Code** with the Docker Sandbox plugin
- **Docker Desktop** 29.x or later
- **Internet access** for cloning target repositories
- **No local toolchain required** — all fuzzing tools (clang, afl++, symcc) are installed inside the Docker Sandbox at campaign time

Grindstone is designed to run exclusively inside a Docker Sandbox. The `/fuzz` command invokes package installs and compiles untrusted third-party source — isolation is mandatory.

## Install

Grindstone ships three Claude Code components — a slash command, two skills, and one agent — that need to live in a working directory's `.claude/` tree or in user scope.

### Option A: Manual install (recommended)

Pick a working directory where you want to run campaigns from. Clone the source somewhere else, then symlink the components into your working dir's `.claude/`:

```bash
# 1. Clone grindstone source
git clone https://github.com/nickpending/grindstone.git ~/src/grindstone

# 2. Create a working directory for fuzzing sessions
mkdir -p ~/fuzzing && cd ~/fuzzing

# 3. Symlink components into the working dir
mkdir -p .claude
ln -s ~/src/grindstone/commands .claude/commands
ln -s ~/src/grindstone/skills   .claude/skills
ln -s ~/src/grindstone/agents   .claude/agents
```

Symlinks mean edits in `~/src/grindstone/` reflect live. Use `cp -r` instead if you want a detached copy.

### Option B: Install with Kit (for Kit users)

If you use [Kit](https://github.com/nickpending/kit) for component management:

```bash
kit use grindstone --dir ~/fuzzing
```

## Quick Start

From your working directory, launch Claude Code in a Docker Sandbox:

```bash
cd ~/fuzzing
docker sandbox run claude . -- --dangerously-skip-permissions
```

Inside the sandbox session:

```bash
/fuzz https://github.com/dlbeer/quirc
```

This will:
1. Check for required tools (clang, libfuzzer-dev, afl++, symcc) and install what's missing
2. Clone the quirc repository into `$CAMPAIGN_ROOT/quirc/source/`
3. Generate an initial harness targeting quirc's public API (via fuzz-expert agent)
4. Create a git repository with the initial commit
5. Run Level 1 (libFuzzer) experiment loop
6. If coverage plateaus → escalate to Level 2 (AFL++ with custom mutators)
7. If Level 2 plateaus → escalate to Level 3 (SymCC symbolic execution)
8. Present final campaign summary with results across all levels

## Campaign Data Location

Campaign artifacts never touch the grindstone source tree. They land in an XDG data directory:

```
$CAMPAIGN_ROOT = ${XDG_DATA_HOME:-$HOME/.local/share}/grindstone/campaigns
```

Per-campaign layout:

```
$CAMPAIGN_ROOT/<target>/
├── source/                # Target library source code (read-only to harnesses)
├── harness.c              # Fuzzer entry point (iteratively improved)
├── compile.sh             # Clang compilation command (output: fuzz_target)
├── fuzz_target            # Compiled binary (always this name)
├── corpus/                # Seed test cases (grown during fuzzing)
├── crashes/               # Crashing inputs and minimized crash files
├── results.csv            # Machine-readable metrics per experiment
├── experiments.log        # Detailed research journal
├── operator/              # Agent-level notes and escalation decisions
├── reports/               # Campaign report written at completion
└── custom_mutator.c       # AFL++ custom mutator (created at Level 2 escalation)
```

Cross-campaign learnings are accumulated in `$CAMPAIGN_ROOT/learnings.md` and read by fuzz-loop at the start of each new campaign.

## Three-Level Fuzzer Escalation

Grindstone automatically progresses through three fuzzer levels based on coverage plateau detection:

### Level 1: libFuzzer (Mutational Fuzzing)

Entry point. Mutates input bytes randomly to discover new code paths.

- Time per experiment: 5 minutes
- Termination: 3 consecutive experiments with no coverage improvement, OR 20 experiments, OR 2 hours
- Trigger escalation: Coverage plateaus (no improvement for 3 consecutive experiments)

### Level 2: AFL++ with Custom Mutators (Structure-Aware Fuzzing)

Automatic escalation when Level 1 plateaus. The agent diagnoses the specific constraint blocking coverage (magic numbers, checksums, format requirements) and writes a custom mutator targeting that constraint.

- Requires: Diagnosis of why coverage stalled (reads source code, identifies constraints)
- Compilation: Uses `afl-clang-fast` and compiles custom mutator to `.so`
- Execution: `afl-fuzz` with `-DAFL_CUSTOM_MUTATOR_ONLY=1` to use only custom mutations
- Coverage measurement: `afl-showmap`
- Same termination rules as Level 1
- Trigger escalation: Level 2 plateau (3 consecutive no-improvement), OR 20 experiments, OR 2 hours

### Level 3: SymCC (Symbolic Execution)

Advanced escalation triggered by Level 2 plateau or explicit mathematical constraints. Solves path constraints algebraically to generate inputs that exercise mathematically constrained code paths.

- Requires: Diagnosis of mathematical constraints (hash functions, CRC, polynomial equations)
- Execution: SymCC compiles the harness with symbolic execution instrumentation and generates inputs by solving constraints
- Availability: If SymCC is not available in the Docker Sandbox, Level 3 is skipped and the campaign writes a Final Summary at Level 2
- Same termination rules: 20 experiments or 2 hours at Level 3
- Campaign end: Final Summary written, campaign complete

## Reading Results

### results.csv

Machine-readable metrics. One row per experiment (including DISCARD experiments).

Header: `experiment,timestamp,change_description,coverage_edges,corpus_size,crashes,total_execs,fuzzer_level,verdict`

Columns:
- `experiment`: Row number (1-indexed)
- `timestamp`: ISO 8601 completion time
- `change_description`: What was modified in the harness
- `coverage_edges`: Coverage edges discovered in this run
- `corpus_size`: Number of test cases accumulated
- `crashes`: Cumulative unique crashes found
- `total_execs`: Total fuzzer executions this run
- `fuzzer_level`: 1=libFuzzer, 2=AFL++, 3=SymCC
- `verdict`: KEEP (kept the change) or DISCARD (reverted the change)

### experiments.log

Detailed research journal. Each experiment is a section with hypothesis, results, observations, and decision.

```
## Experiment 1 (Level 1)
Date: 2026-04-06T14:22:34Z

### Change
Variable image dimensions from fuzzer input

### Hypothesis
Fixed dimensions limit grid size exploration. By deriving width and height from fuzzer bytes,
we can explore more of identify.c's dimension-handling code.

### Results
Coverage edges: 248 (delta: +0 baseline)
Corpus size: 15
Crashes: 0
Total execs: 14523

### Observation
Coverage is exactly baseline — the change didn't increase paths.

### Decision
Verdict: KEEP
Reason: No regression and minimal code change. Foundation for subsequent experiments.
```

### operator/ logs

Agent-level operational logs. Capture escalation decisions, diagnostic reasoning, and deviations from normal behavior.

```
- [14:22] Campaign started. Level 1 (libFuzzer). Target: quirc
- [14:47] 📌 ESCALATION: Level 1 → Level 2. Coverage plateaued at 593 edges after 3 consecutive no-improvement experiments (exp 12-14).
- [14:48] 📌 DISCOVERY: Source analysis reveals QR finder pattern (0x1F1F1F1F) required in header. Custom mutator needed.
- [15:13] 📌 ESCALATION: Level 2 → Final Summary. AFL++ finder-pattern mutator made only +2 edge gain in 5 experiments.
```

## Docker Sandbox Required

**Grindstone is launched with `--dangerously-skip-permissions`.** That flag bypasses all Claude Code safety prompts — the `/fuzz` command autonomously clones third-party repositories, installs apt packages, compiles and runs untrusted code, and writes arbitrary files under `$CAMPAIGN_ROOT`.

**NEVER run `/fuzz` outside a Docker Sandbox.** Running `claude --dangerously-skip-permissions` on your host grants those capabilities to your user account. Inside the sandbox, the blast radius is confined to the container.

## Architecture

Four Claude Code artifacts work together:

| Component | Type | Role |
|-----------|------|------|
| `commands/fuzz.md` | Orchestration Command | Entry point and level manager. Runs phases 1-8: toolchain, setup, harness gen, git init, Level 1, Level 2, Level 3, summary. Decides when to escalate by reading fuzz-loop results between levels. |
| `skills/harness-writer/` | Forked Workflow (internal) | Analyzes target API, generates harness.c and compile.sh, tests compilation, creates seed corpus. Uses fuzz-expert agent. |
| `skills/fuzz-loop/` | Workflow Router (internal) | Routes by LEVEL argument to level-specific reference files. Only loads current level's instructions — agent never sees other levels. |
| `agents/fuzz-expert.md` | Custom Agent | Fuzzing domain expertise — harness construction, coverage analysis, crash triage, API surface identification. Used by harness-writer via `agent:` field. |

**Level isolation:** The `/fuzz` command invokes fuzz-loop once per level with a `LEVEL` argument. fuzz-loop loads only `references/level-<N>.md` for the current level. The agent cannot see escalation paths during Level 1 execution — this prevents premature escalation and forces the agent to maximize coverage at each level before moving on.

**Level reference files:**
- `skills/fuzz-loop/references/level-1-libfuzzer.md` — mutational fuzzing experiment loop
- `skills/fuzz-loop/references/level-2-afl.md` — structure-aware fuzzing with custom mutators
- `skills/fuzz-loop/references/level-3-symcc.md` — symbolic execution for mathematical constraints

**Inter-skill contracts:**
- Binary name is always `fuzz_target`
- harness-writer returns `STATUS: ok|error` for the command to parse
- `/fuzz` command owns the initial git commit on main (inside `$CAMPAIGN_ROOT/<name>/`)
- `/fuzz` command manages level transitions based on fuzz-loop's Final Summary
- fuzz-loop receives `LEVEL` argument and loads only that level's reference

## Troubleshooting

**Campaign aborts with "harness-writer failed"**
The generated harness didn't compile after 3 retries. Check the target's API — the library may not have a straightforward fuzzer-friendly entry point.

**Level 2 escalation doesn't happen**
Coverage is not plateauing yet. The loop requires 3 consecutive experiments with zero coverage improvement to escalate. Keep iterating.

**SymCC not available message**
SymCC may not be in apt repositories in the Docker Sandbox image. The campaign will skip Level 3 and write a Final Summary. Level 1 and 2 still run.

**Crash triage takes a long time**
Crash minimization and reproduction with ASan is intentionally prioritized over coverage improvement. If crashes are found, the agent spends time analyzing them before continuing.

## Project Structure

```
grindstone/
├── agents/
│   └── fuzz-expert.md              # Fuzzing domain expert agent
├── commands/
│   └── fuzz.md                     # /fuzz orchestrator (level manager)
├── skills/
│   ├── harness-writer/
│   │   └── SKILL.md                # Forked: API analysis + harness gen
│   └── fuzz-loop/
│       ├── SKILL.md                # Router: dispatches by LEVEL
│       └── references/
│           ├── level-1-libfuzzer.md   # Mutational fuzzing loop
│           ├── level-2-afl.md         # Structure-aware + custom mutators
│           └── level-3-symcc.md       # Symbolic execution
├── LICENSE
└── README.md
```

Campaign data lives outside the source tree, under `${XDG_DATA_HOME:-$HOME/.local/share}/grindstone/campaigns/`.

## License

MIT — see [LICENSE](./LICENSE).
