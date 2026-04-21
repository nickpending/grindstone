# Grindstone

<div align="center">

  **Autonomous fuzzing campaigns for C/C++ libraries**

  [GitHub](https://github.com/nickpending/grindstone) | [Issues](https://github.com/nickpending/grindstone/issues)

  [![Status](https://img.shields.io/badge/Status-Alpha-orange?style=flat)](#status-alpha)
  [![Runs in](https://img.shields.io/badge/Runs%20in-Docker%20Sandbox-2496ED?style=flat&logo=docker)](#docker-sandbox-required)
  [![Built with](https://img.shields.io/badge/Built%20with-Claude%20Code-6B4E9B?style=flat)](https://claude.com/claude-code)
  [![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

</div>

---

**Grindstone** runs a closed-loop fuzzing workflow for C/C++ libraries: read the target's source, generate a harness, run experiments, escalate fuzzers when coverage stalls. It generalizes the Karpathy autoresearch pattern — hypothesis, experiment, keep or discard — into a multi-tier fuzzing pipeline that moves from libFuzzer to AFL++ to SymCC without operator intervention.

The goal is to remove the repetitive parts of fuzzing (harness scaffolding, compiler flag tuning, coverage diffing, plateau detection) so the operator can focus on triage and research questions.

## Status: Alpha

This is early software. The core workflow — harness generation, Level 1 libFuzzer loop, Level 2 AFL++ escalation — has been proven on real targets. Level 3 SymCC integration is best-effort and skipped when SymCC isn't installable. Expect rough edges.

## ✨ What It Does

- 🔬 **Autonomous harness generation** — a `fuzz-expert` agent reads target headers, selects the attack surface, and writes `harness.c` + `compile.sh`
- 🔁 **Karpathy autoresearch loop** — each experiment proposes a change, measures coverage delta, and keeps or discards based on evidence
- 📈 **Three-tier escalation** — libFuzzer → AFL++ with custom mutators → SymCC symbolic execution, driven by plateau detection
- 🧱 **Level isolation** — the agent only sees the current fuzzer tier's instructions, preventing premature escalation
- 🐳 **Docker Sandbox isolation** — `--dangerously-skip-permissions` lives inside a container, never on your host
- 📦 **XDG-respecting data layout** — campaigns land in `$XDG_DATA_HOME/grindstone/campaigns`, never in the source tree
- 🎯 **Target-agnostic** — no hardcoded target knowledge; works on any C/C++ library with a public API
- ⏸️ **Resume-aware** — re-invoking `/fuzz` on an existing campaign picks up where it left off

## 🎬 Quick Start

### Requirements

- [Claude Code](https://claude.com/claude-code) with the Docker Sandbox plugin
- Docker Desktop 29.x or later
- Internet access (to clone target repositories)

No local C/C++ toolchain required — clang, AFL++, and SymCC are installed inside the sandbox at campaign time.

### Install

Grindstone runs out of a dedicated working directory. The repo is the source of truth; the working directory is where campaigns are launched from. `install.sh` wires the two together.

```bash
# Clone the source
git clone https://github.com/nickpending/grindstone.git ~/src/grindstone
cd ~/src/grindstone

# Create a working directory (path is yours to choose)
./install.sh ~/fuzzing
```

The installer creates `~/fuzzing/.claude/` with symlinks to the source repo's `commands/`, `skills/`, and `agents/`. Edits in the source reflect live. Install as many working directories as you want — they all point back to the same source.

### Run

```bash
cd ~/fuzzing
docker sandbox run claude . -- --dangerously-skip-permissions
```

Inside the sandbox:

```bash
/fuzz https://github.com/dlbeer/quirc
```

This fetches the target, generates a harness, runs Level 1, escalates to Level 2 if coverage plateaus, and writes a final report.

## 📂 Campaign Data Location

Campaign artifacts never touch the grindstone source tree. They land under XDG:

```
$CAMPAIGN_ROOT = ${XDG_DATA_HOME:-$HOME/.local/share}/grindstone/campaigns
```

Per-campaign layout:

```
$CAMPAIGN_ROOT/<target>/
├── source/                # Target library source (read-only to harnesses)
├── harness.c              # Fuzzer entry point (iteratively improved)
├── compile.sh             # Clang compilation command
├── fuzz_target            # Compiled binary (always this name)
├── corpus/                # Seed test cases (grown during fuzzing)
├── crashes/               # Crashing inputs and minimized crash files
├── results.csv            # Machine-readable metrics per experiment
├── experiments.log        # Detailed research journal
├── operator/              # Agent-level notes and escalation decisions
├── reports/               # Final campaign report
└── custom_mutator.c       # AFL++ custom mutator (Level 2 only)
```

Cross-campaign learnings accumulate in `$CAMPAIGN_ROOT/learnings.md` and are read by `fuzz-loop` at the start of each new campaign.

## 🔼 Three-Level Fuzzer Escalation

Escalation is driven by coverage plateau detection, not fixed thresholds. The agent must observe a real stall before moving up a tier.

### Level 1 — libFuzzer (Mutational)

Entry point. Random byte mutation to discover new code paths.

- 5 minutes per experiment
- Terminates on: 3 consecutive experiments with no coverage gain, OR 20 experiments, OR 2 hours
- Escalates to Level 2 on plateau

### Level 2 — AFL++ with Custom Mutators (Structure-Aware)

Auto-escalated when Level 1 plateaus. The agent diagnoses the specific constraint blocking coverage (magic numbers, checksums, format validation) and writes a custom mutator targeting it.

- Reads source code to identify the blocking constraint before writing the mutator
- Compiled with `afl-clang-fast`; mutator compiled to `.so`
- Runs `afl-fuzz` with `-DAFL_CUSTOM_MUTATOR_ONLY=1`
- Coverage measured via `afl-showmap`

### Level 3 — SymCC (Symbolic Execution)

Advanced escalation for mathematical constraints (hash functions, CRC, polynomial equations). SymCC instruments the harness with symbolic execution and solves path constraints algebraically.

- Skipped gracefully if SymCC isn't installable in the sandbox image
- Same termination rules as prior tiers

## 📊 Reading Results

**`results.csv`** — one row per experiment:

```
experiment,timestamp,change_description,coverage_edges,corpus_size,crashes,total_execs,fuzzer_level,verdict
1,2026-04-06T14:22:34Z,Variable input dimensions,248,15,0,14523,1,KEEP
2,2026-04-06T14:28:45Z,Multiple decode attempts,256,18,0,15012,1,KEEP
```

**`experiments.log`** — one section per experiment with hypothesis, results, observation, and KEEP/DISCARD decision. This is the research journal.

**`operator/`** — agent-level log. Captures escalation decisions, diagnostic reasoning, and deviations from normal flow:

```
- [14:22] Campaign started. Level 1 (libFuzzer). Target: quirc
- [14:47] 📌 ESCALATION: Level 1 → Level 2. Coverage plateaued at 593 edges after 3 consecutive no-improvement experiments.
- [14:48] 📌 DISCOVERY: QR finder pattern (0x1F1F1F1F) required in header. Custom mutator needed.
- [15:13] 📌 ESCALATION: Level 2 → Final Summary. AFL++ finder-pattern mutator made only +2 edge gain in 5 experiments.
```

## 🐳 Docker Sandbox Required

Grindstone runs with `--dangerously-skip-permissions`. That flag bypasses all Claude Code safety prompts — `/fuzz` autonomously clones third-party repositories, installs apt packages, compiles and runs untrusted code, and writes arbitrary files under `$CAMPAIGN_ROOT`.

**Never run `/fuzz` outside a Docker Sandbox.** Running `claude --dangerously-skip-permissions` on your host grants those capabilities to your user account. Inside the sandbox, blast radius is confined to the container.

## 🏗️ Architecture

Four Claude Code artifacts compose the pipeline:

| Component | Type | Role |
|-----------|------|------|
| `commands/fuzz.md` | Orchestration Command | Entry point and level manager. Runs phases 0-8: resume check, toolchain, setup, harness gen, git init, Level 1, Level 2, Level 3, summary. |
| `skills/harness-writer/` | Forked Workflow | Analyzes target API, generates `harness.c` + `compile.sh`, tests compilation, builds seed corpus. Uses `fuzz-expert` agent. |
| `skills/fuzz-loop/` | Workflow Router | Routes by `LEVEL` argument to level-specific reference files. Loads only the current tier's instructions. |
| `agents/fuzz-expert.md` | Custom Agent | Fuzzing domain expertise — harness construction, coverage analysis, crash triage, API surface identification. |

**Level isolation.** `/fuzz` invokes `fuzz-loop` once per level with a `LEVEL` argument. `fuzz-loop` loads only `references/level-<N>.md` for the current tier. The agent cannot see escalation paths during Level 1 — this prevents premature escalation and forces coverage maximization at each level.

**Inter-skill contracts:**
- Binary name is always `fuzz_target`
- `harness-writer` returns `STATUS: ok|error` for the command to parse
- `/fuzz` owns the initial git commit on main (inside `$CAMPAIGN_ROOT/<name>/`)
- `/fuzz` manages level transitions based on `fuzz-loop`'s Final Summary
- `fuzz-loop` receives `LEVEL` and loads only that tier's reference

## 🛠️ Troubleshooting

**Campaign aborts with "harness-writer failed"**
The generated harness didn't compile after 3 retries. The target may not have a straightforward fuzzer-friendly entry point. Check `reports/harness-writer.md` for the agent's diagnosis.

**Level 2 escalation doesn't happen**
Coverage isn't plateauing yet. The loop requires 3 consecutive experiments with zero coverage improvement. Keep iterating.

**SymCC not available**
SymCC isn't always in apt repositories inside the sandbox image. The campaign skips Level 3 and writes a Final Summary. Levels 1 and 2 still run normally.

**Crash triage takes a long time**
Crash minimization and ASan reproduction are intentionally prioritized over coverage. If crashes are found, the agent spends time analyzing them before continuing experiments.

## 📁 Project Structure

```
grindstone/
├── agents/
│   └── fuzz-expert.md
├── commands/
│   └── fuzz.md                        # /fuzz orchestrator
├── skills/
│   ├── harness-writer/
│   │   └── SKILL.md                   # API analysis + harness gen
│   └── fuzz-loop/
│       ├── SKILL.md                   # Router: dispatches by LEVEL
│       └── references/
│           ├── level-1-libfuzzer.md
│           ├── level-2-afl.md
│           └── level-3-symcc.md
├── install.sh                         # Bootstrap a working directory
├── LICENSE
└── README.md
```

## 📜 License

MIT — see [LICENSE](./LICENSE).
