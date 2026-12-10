<p align="center">
  <img src="docs/assets/hero.svg" alt="Espalier Engineering — train your AI coding agents to grow along your codebase's conventions, on the first try" width="100%">
</p>

<p align="center">
  <a href="./CHANGELOG.md"><img src="https://img.shields.io/badge/version-v0.32.0-2ea44f" alt="version v0.32.0"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/works%20with-Claude%20Code%20%C2%B7%20Codex%20%C2%B7%20Copilot-8a63d2" alt="works with Claude Code, Codex, and GitHub Copilot">
</p>

An espalier trains a fruit tree to grow flat along a wall — pruned, wired, productive. **Espalier does the same for your AI coding agents:** it reads your codebase, discovers the patterns already in it, and encodes them as machine-enforced guardrails. Generated code grows along *your* conventions on the first try, not the fifth.

## Quick start

```text
/plugin marketplace add Junhanliu-dev/espalier-engineering
/plugin install espalier-engineering@espalier-engineering
/espalier-init
```

That's it. One ~10–15 minute setup per repo, then every future change reuses it.

## The problem

AI coders write plausible code that **doesn't fit your codebase**. They invent helpers you already have, pick libraries you don't use, and `throw` where your repo standardised on `Result<T>` years ago. It's not a model-intelligence problem — it's an **unwritten rules** problem. The model can't read your team's Slack history.

<p align="center">
  <img src="docs/assets/before-after.svg" alt="Without Espalier: 3–5 rework rounds between coder and reviewer. With Espalier: conventions loaded up front, typically 1 round." width="100%">
</p>

## How it works

<p align="center">
  <img src="docs/assets/how-it-works.svg" alt="espalier-init reads your codebase, discovers its patterns, generates an espalier/ directory of rules, skills, agents, wiki and hooks, and every later change runs through a gated pipeline" width="100%">
</p>

1. **`/espalier-init` discovers** — parallel scout agents read your code and extract the conventions nobody wrote down.
2. **It writes them down** — as a per-project `espalier/` directory: always-loaded rules, phase-loaded skills, sub-agent definitions, a wiki, and programmatic hooks.
3. **Every change is gated** — a coder agent writes, a *separate* reviewer agent (different tool set) checks against the same rules, the full suite (build, typecheck, lint, every test) runs before any pull request opens, and hooks block pushes that skip the gates.
4. **It stays honest** — drift detection flags docs the code has outgrown; refreshes are gated, never silent.

```
espalier/
├── rules/        # always loaded: coding standards, security, production standards
├── skills/       # the pipelines: /espalier, /espalier-fix, /espalier-ask, …
├── agents/       # harness-coder / harness-reviewer / harness-security
├── wiki/         # architecture, data models, critical paths
├── hooks/        # programmatic gates: layer checks, pre-push, drift detect
├── maps/         # multi-session decision maps
└── changes/      # typed audit trail — one folder per requirement
```

## The commands

| Command | What it does |
|---|---|
| `/espalier-init [--outside]` | One-time setup: discover conventions, generate + wire the guardrails. `--outside` keeps every espalier file out of the project repo, in a sibling `espalier-main/<project>/` with its own local git |
| `/espalier [--quick\|--full\|--simple] <feature>` | Triage picks the lane by reach — a small change (≤ 3 files in one layer, no data-model or interface change, nothing security-sensitive, no question needed) runs the quick lane: no spec or approval gate, reviewed once, recorded in `espalier/changes/`, wiki swept, both PRs opened. Everything else runs the full pipeline; `--quick` / `--full` force one. Full 10-stage pipeline: grilled requirements → your approval → code → independent review → tests → the full local suite (build, typecheck, lint, every test) → gated push. Waiting on CI and deploying are opt-in. `--simple`: grill → spec → your approval → code → review → tests, then stop with everything uncommitted for your own review — no records kept, no PR |
| `/espalier-fix [--simple] <bug>` | Slimmer bug-fix lane that auto-links each fix to the change that caused it; `--simple` as above |
| `/espalier-ask <question>` | Read-only Q&A — answers from your docs, verified against the code, every claim sourced |
| `/espalier-audit` | Repo-wide security audit of *existing* code; findings hand off into fix runs |
| `/espalier-simplify [scope]` | Evidence-first simplification survey of *existing* code — proven cuts file as refactor changes the pipeline runs; the docs that described them get flagged for prune |
| `/espalier-map <idea>` | Plan work bigger than one session (epics, greenfield) as a decision map |
| `/espalier-maprun` | Execute a cleared map: headless workers in isolated worktrees, reviewable slice PRs |
| `/espalier-doctor` / `/espalier-prune` | Detect doc drift / refresh a stale doc (gated) |
| `/espalier-migrate` | Upgrade an existing install to the current version |
| `/espalier-repot` | Move an existing install outside the project repo (`espalier-main/<project>/`, local git, nothing tracked) — or back in |

Highlights along the way:

- **Grilled requirements** — before any code, Stage 1 interrogates the request exactly as hard as its vagueness warrants, then **stops for your explicit sign-off**. Later stages execute a spec they can't misread.
- **Separate judge** — the reviewer is always a different agent with read-only tools. It can't rubber-stamp its own work, and a security auditor joins it on every change's trust boundary.
- **Causal links** — six months later, "why does this feature have 4 fixes against it?" is answered by the audit trail, automatically.
- **Team-ready** — on multi-dev repos, upkeep collapses to one rotating person's ~15-minute weekly job ([how it works](./docs/multi-dev-maintenance-how-it-works.md)).

## Works with your agent — whichever it is

The `espalier/` directory is platform-neutral; init wires it into any subset of:

- **Claude Code** — auto-loaded via `.claude/` symlinks + settings hooks
- **OpenAI Codex** — repo skills, `AGENTS.md` section, `.codex/` agents + hooks ([guide](./docs/codex-integration.md))
- **GitHub Copilot** — Agent Skills, `copilot-instructions.md`, `.github/` agents + hooks ([guide](./docs/copilot-integration.md))

Same rules, same gates, on all three. Add a platform later with one re-wire — nothing is ever unwired.

<details>
<summary><b>Manual / per-project / Codex / Copilot install commands</b></summary>

### Manual git clone + symlink (Claude Code)

```bash
git clone https://github.com/Junhanliu-dev/espalier-engineering ~/repos/espalier-engineering
ln -sfn ~/repos/espalier-engineering/skills/espalier-init ~/.claude/skills/espalier-init
```

Restart Claude Code; update later with `git pull`.

### Project-scoped install

```bash
mkdir -p .claude/skills
ln -sfn /path/to/espalier-engineering/skills/espalier-init .claude/skills/espalier-init
```

### Codex (OpenAI)

```bash
git clone https://github.com/Junhanliu-dev/espalier-engineering ~/repos/espalier-engineering
mkdir -p ~/.agents/skills
ln -sfn ~/repos/espalier-engineering/skills/espalier-init    ~/.agents/skills/espalier-init
ln -sfn ~/repos/espalier-engineering/skills/espalier-migrate ~/.agents/skills/espalier-migrate
```

Restart Codex, run `$espalier-init`, pick **Codex** (or **Both**) at the platform question. After init: restart Codex, trust the project, run `/hooks` once to trust the two quality gates. Pipelines are `$espalier`, `$espalier-fix`, `$espalier-ask`, `$espalier-audit`.

Already ran init from Claude Code? Add Codex wiring without redoing discovery:

```bash
bash ~/repos/espalier-engineering/scripts/bootstrap-espalier.sh \
  --wire-only --platforms=codex \
  --plugin-dir="$HOME/repos/espalier-engineering/skills/espalier-init" --yes
```

### GitHub Copilot

```bash
git clone https://github.com/Junhanliu-dev/espalier-engineering ~/repos/espalier-engineering
mkdir -p ~/.copilot/skills
ln -sfn ~/repos/espalier-engineering/skills/espalier-init    ~/.copilot/skills/espalier-init
ln -sfn ~/repos/espalier-engineering/skills/espalier-migrate ~/.copilot/skills/espalier-migrate
```

Reload VS Code (or restart Copilot CLI), run `/espalier-init`, include **GitHub Copilot** at the platform question. Sub-agents are `@harness-coder` / `@harness-reviewer` / `@harness-security`. Add Copilot to an existing install with `--wire-only --platforms=copilot` as above.

</details>

## What it costs

Init is a one-time ~$2–5 on a medium repo (Opus main + Sonnet scouts + cache). Without Espalier, *every* request re-discovers your conventions and burns 3–5 review rounds — you typically earn the init cost back within 5–10 feature requests. Full token/cost breakdown, plan budgets, and per-command cost classes: [docs/usage-cost.md](./docs/usage-cost.md).

**Skip Espalier for:** throwaway prototypes, single-file scripts, solo projects where consistency doesn't matter. For anything you'll iterate on for weeks, it pays back fast.

## Philosophy

> When an agent makes an error, engineer its elimination — not with prompt tweaks, but with files, rules, automated checks, and system structure.

1. **Discover, don't prescribe** — extract patterns from the actual code; never impose templates.
2. **Quality gates must be programmatic** — `ci_status == 'success'`, not "check if CI passes".
3. **Separate execution from judgment** — coder and reviewer are different agents with different tool sets.
4. **Context layering** — rules always loaded; skills per phase; wiki on demand.
5. **Every rule has a reason** — an observed pattern, or a known failure mode it prevents.

## Latest release

**v0.32.0 — triage, the quick lane, the task plan and knowledge.** A plain `/espalier <requirement>` picks its own lane before Stage 0. A small change runs the new quick lane (`- Mode: quick`): no grill, no spec review, no approval gate, no security auditor — the coder makes the change, the read-only reviewer reviews it once, and Stages 7–10 run as written, so the change is recorded in its `espalier/changes/` folder (a brief requirement, files changed, verification), the wiki is swept, and the code PR and the espalier PR open. Everything else runs the full pipeline, which gains two things. A **task plan**: Stage 1 writes `tasks.md` (tasks in dependency order, each with its files, signatures and a done condition), the approval gate shows it, and Stage 3 dispatches it one commit per task. A **knowledge store**: `espalier/knowledge/` holds what past changes taught (one file per entry, keywords + one sentence + detail); Stage 1 recalls the entries whose keywords occur in the request, Stage 10 offers what the run learned and writes only what you keep, and `knowledge-external:` lets the pipeline consult a knowledge MCP server, skill or decision-record directory the project already uses. Triage measures reach, not vagueness — at most 3 source files in one layer, no data-model or public-interface change, no value on a risk axis and no change to what a wiki critical path does, criteria writable without a question — and any doubt is full. One `triage:` line, no question; `--quick` and `--full` force a lane. Unattended runs, resumed runs and FILED-skeleton adoptions are always full. The estimate is checked against the real diff after Stage 3, and a change that outgrew the lane escalates to the full pipeline with the human's consent. `--simple` and `/espalier-fix` are untouched. **This changes behaviour where it is on:** a small flagless `/espalier` writes code with no spec and no approval gate. Fresh installs get `triage: on`; migration #43 writes `triage: off` and `/espalier-migrate` asks. Validation checks 74 and 75 (65 / 70 / 75 by platform set). Eval: `eval/triage/`.

**v0.31.0 — local verification.** The check a human review waits on moves from CI to the machine the pipeline runs on. Stage 7 of `/espalier` and `/espalier-fix`, and the `--simple` Final Gate, now start with `full_gate`: the installed gate's build, typecheck and lint as concurrent jobs, then every test — not the scoped tests the coder's exit gate ran. Red goes back to the coder; no pull request opens on a tree that has not passed it, and the result lands in `verify-result.md` and the delivery brief. Typecheck is a fourth gate command (`run_typecheck`, from a new `ci_checks.typecheck` the scouts discover; a stack whose build already type-checks gets a clean no-op), run by the push hook, `exit_gate` and `full_gate` alike. Stage 8 (CI) and Stage 9 (deploy) become opt-in — `ci-verify: on` / `deploy-verify: on` in `espalier/.espalier-config`; off, the default, records a clean SKIPPED row. **This changes behaviour for existing installs:** after migration #42 a run no longer waits on CI or deploys unless a key is turned on, and `/espalier-migrate` asks. The cost is two full-suite runs per change (the explicit gate, then the push hook's backstop). Validation check 73 (63 / 68 / 73 by platform set).

**v0.30.0 — the human-review lane and the outside install.** Two independent additions, both opt-in, both contract-equal elsewhere. `--simple` on `/espalier` and `/espalier-fix` runs the grill, the spec, your approval, the coder, a reviewer-only review panel and the exit gate exactly as today — then stops. The coder never runs git, nothing is committed, no PR is opened, no record is kept: the working files live in a gitignored `espalier/.simple/<slug>/` that is deleted when you approve the result, and the tree you are left with is exactly the agents' uncommitted work, for you to read and commit by hand (a dirty tree at start is refused, so the diff is never mixed with yours). `--outside` on `/espalier-init` puts the whole `espalier/` tree one level up, in `espalier-main/<project>/` with its own remote-less local git repo, reached through a locally excluded symlink; the `.claude/` wiring goes to `settings.local.json` and `CLAUDE.local.md`, so the project repo never tracks one espalier byte and the espalier PR becomes a local commit in that folder. `/espalier-repot` moves an existing install out or back in, staging the git changes and leaving the commit to you. Migration #41; validation totals unchanged.

**v0.29.0 — the PR split.** A pipeline run now ends in two sibling pull requests instead of one branch carrying both the work and its bookkeeping: a code PR with every path outside `espalier/`, and an espalier PR with all of `espalier/**`, so the diff a reviewer reads is the change itself. Both target the canonical branch — a stacked design was probed first and rejected, because GitHub closes a child PR irrecoverably when its base branch is deleted. The new `espalier/hooks/espalier-pr.sh` projects the records in a temp worktree (the main checkout never switches branches), pushes by refspec so `pre-push-gate.sh` stays untouched, refuses a code branch that leaked `espalier/` commits, and its `ci-scan` reports how the espalier PR lands against `pull_request` path filters and required checks. Between the two PRs, a Stage 7 doc sweep (`harness-reviewer` in `WIKI SWEEP:` mode) reads the change's own diff against `espalier/wiki/` and `espalier/rules/`, cites the hunk behind every patch, never deletes, and commits what that diff falsified onto the espalier PR. `MAINTENANCE COMMITS` v1 → v2: drift your change caused rides your espalier PR. Every gate, rubric, sentinel, round cap and escalation path is contract-equal to v0.28.1. Migration #40, validation checks 71–72 (62 / 67 / 72 by platform set).

**v0.28.1 — the trim.** Every shipped agent, skill, rule, and stage template says the same rules in fewer lines (8,723 → 8,611 template lines, −1.3%, across 23 files) with every rule, gate, rubric, sentinel, tag, cap, path, heading, and code fence byte-identical — only restated rationale, history notes, doubled sentences, and section announcers went; point-of-use repeats, exceptions, and the one worked example per format stayed on purpose. Migration #39 introduces a reusable mechanism for text-only refreshes: the release ships its exact template diff and applies it per file with `git apply`, all-or-nothing per file — a pristine file trims byte-for-byte, a customised file is left untouched and recorded (nothing to port). No new check, key, or hook.

**v0.28.0 — the ceiling ledger.** Second idea-level transplant from [DietrichGebert/ponytail](https://github.com/DietrichGebert/ponytail) (MIT), inside the same rule as the first: conventions first, correctness within them, clarity then brevity break ties; **every gate, rubric, verdict sentinel, round cap, and escalation path is contract-equal to v0.27.0, and every new finding is advisory P3.** A deliberate shortcut with a KNOWN ceiling (a global lock, an unbounded scan, a naive heuristic, a cache with no eviction) now carries ONE line at the site — `ceiling: <limit>; <trigger>` — the one comment the budget already allows, so the upgrade path stays attached to the code it constrains instead of buried in a change folder; the reviewer files `[ceiling]` / `[no-trigger]` at P3, `espalier-stats.sh` prints the ledger (`ceilings: markers=N no-trigger=M`, one row per marker with its blame date), and `/espalier-simplify` hands every marker to its scouts as a lead (a fired trigger is a cut or an upgrade change). The ladder's rung 4 opens a shipped `references/platform-native.md` lookup ("you think you need X / the platform has Y") when conventions are silent; the floor keeps physical-world calibration knobs; a fix lands where every caller routes through, never on the reported path alone; the reviewer gains a `shrink:` tag that is invalid whenever the shorter form would draw a Readability row; the grill counts an over-specified mechanism as a signal and lands the requester's choice as a Scope out-line or a kept criterion. No new lane, skill, or command. Migration #38, validation check 70 (60 / 65 / 70 by platform set). Design and the rejected pieces (intensity modes, "ship lazy and question", a one-check test minimum, `net: -N lines`): `docs/ponytail-v4-transplant-plan.md`.

**v0.27.0 — finding the unknowns.** The map (requirements.md) is not the territory (the code); v0.27 gives the pipeline a channel for what the territory teaches during and after implementation — with the contract still frozen and every resolution a human's. The coder logs each departure from an approved criterion under `### Deviations` (the conservative option, the `path:line` contradiction, what was left undone) or stops with `- BLOCKED-ON-REQUIREMENT:` for the human to resolve — it never edits requirements.md; the reviewer's Deviation Review verifies the block every round (`[deviation]` P1), the auditor files a relaxed control as P0, the Stage 4 PASS prints the deviations, Stage 10 presents an assembled `delivery-brief.md` and offers a quiz. Before coding, the grill reads the map to an unfamiliar requester first (Step 1.6, cited, never a proposal), shows its candidate builds at `full` tier, and records an undecided approach instead of choosing; `## References` carries the requester's named model; the approval gate leads with the decisions most likely to change. Contract-equal to v0.26.0 — no gate, rubric, sentinel, or cap changes; nothing sets a budget. Migration #37; validation 59/64/69. Design: `docs/unknowns-plan-v1.md`.

Full history and migration guides: [CHANGELOG.md](./CHANGELOG.md) · upgrade any install with `/espalier-migrate`.

## License

MIT — see [LICENSE](./LICENSE).
