# /espalier — Quick lane (record-only)

> Loaded by the espalier router when triage routes the run here
> (`stages/triage.md`) or the invocation carries `--quick`, before Stage 0,
> and kept resident for the whole run — it OVERRIDES the stage files
> wherever it says so and is silent everywhere else. `espalier/pipeline.md`
> stays the contract for the stages that run. Verbatim procedure — read once.

The quick lane is for a change too small to be worth a written spec: the
pipeline makes the change, proves it, has it reviewed once, and RECORDS it —
a brief requirement, the files changed, the test results — in the same
`espalier/changes/{type}/{slug}/` folder a full run uses, then sweeps the
wiki and opens the same two pull requests. What it drops is the paperwork
BEFORE the code: the spec review and the approval gate. The questions are
not dropped — the triage step grilled the requirement before it picked
this lane (`stages/triage.md` → The grill); only a `--quick` run, which
skips triage, is ungrilled. It
also runs without the security auditor and the contract phase, which is why
triage keeps every risk-axis value and every change to what a critical
path does out of it.

It is not `--simple`. Simple mode writes a spec, waits for approval, keeps
no record and commits nothing. Quick mode writes no spec, asks nothing up
front, keeps the record and delivers through Stage 7.

### The folder and the state file

`espalier/changes/{type}/{slug}/` — created from `_template` exactly as the
full lane creates it; every path in every stage file applies unchanged.
Three extra lines in the Status block:

```markdown
- Mode: quick
- Routed: triage          ← `flag` when the run was started with --quick
- Base-Ref: {git rev-parse HEAD}
```

`- Mode: quick` is what every later read keys off. `- Base-Ref:` is written
at creation, before the first commit and after `change_branch` (the router
→ the state file) has put the checkout on `{type}/{slug}`. Session Resumption needs no special
case: a quick run is an ordinary change folder and resumes at its
`Current Stage:` under a plain invocation.

### What runs, and the overrides

| Stage | Quick lane |
|-------|------------|
| 0 pre-flight | Runs as written. A critical / expired row still prompts. Non-critical signals are printed and recorded to `espalier/.drift-report.md` only — there is no approval gate to carry the maintenance question. |
| 1 requirement | The BRIEF — see below, written from the triage step's grill record (`| 1 | PASSED | {ts} | quick: brief; {grill verdict} |`; under `--quick`: `quick: brief, no grill`). |
| 2 spec review | Row only: `| 2 | SKIPPED | {ts} | quick: no spec review, no approval gate |`. |
| Approval gate | NOT RUN. Triage's one line was the notice. |
| 3 coding | Unchanged (one task, so `- Task-Pace:` is never written and nothing is stepped through; the PLAN GAP line applies with the brief as the plan) — context pack, coder spawn, commits per seam, `exit_gate` on every return, handoff and blocked sentinels. |
| Reach check | NEW — after the Stage 3 exit gate is green, before the review. See below. |
| 4 review | Reviewer ONLY, single-record gate — see below. Fixpoint loop, `FIX ROUND {n}` re-spawn, `max-code-rounds` cap, `ROUND {n} FAIL` rows, the certificate, the Post-Review drift and convention index: unchanged. |
| 5 / 6 | Rows only: `| 5 | SKIPPED | {ts} | quick: no security contract |` and `| 6 | SKIPPED | {ts} | quick: reviewed at Stage 4 |`. |
| 7 | Unchanged — `full_gate`, the doc sweep (`WIKI SWEEP:`), `record_commits`, the code PR and the espalier PR. No `- Push-Target:` was collected, so Stage 7 asks where to push, as it does for any run without one. |
| 8 / 8.5 / 9 | Unchanged (`stage_opt ci-verify` / `deploy-verify`; the drift check). |
| 10 | Unchanged — `delivery_brief`, the human checkpoint, Completion. The delivery brief IS the record: requirement, files changed, verification, review verdict, pull requests. |

Session-boundary stops are not offered — the run is one session by design.

#### Stage 1 — the brief

Run the knowledge recall of `stages/1-2-requirements.md` first
(`knowledge_match` on the request; matched entries are leads to verify and
go on the context pack's `- Knowledge:` line). Then write `requirements.md`
yourself, from the request, the grill record's `decided:` lines (each one
a criterion or a scope line, in the requester's words) and the files
triage already located. When the grill asked anything, write its `asked:`
lines to `requirements-notes.md` under `## Resolved by grill` and its
convention notes under `## Convention Notes` in the brief — the first
write of Stage 1, before the brief's own sections. Nothing is asked again.
No `tasks.md` — the brief is the one task, the context
pack's `- Tasks:` line reads `none`, and the coder's `TASK:` is the
requirement itself. No question. The contract
headings, each as short as the change:

```markdown
## Requirement Summary
- **What:** {one sentence}
- **Why:** {one clause, from the request — or "as requested"}

## Acceptance Criteria
- [ ] {the observable result, one to three lines}

## Scope Definition
- **In scope:** {the change}
- **Out of scope:** everything else
- **Files likely touched:** {the files triage located}
- **Layers involved:** {the one layer}

## Technical Considerations
- Data model changes: none
- Breaking changes: none
```

If you cannot write the acceptance criteria without asking the requester
something, the change was not quick: escalate (below) before any code.

#### The reach check (after Stage 3, before Stage 4)

Triage estimated; the diff is the fact. With the exit gate green:

```bash
BASE=$(grep -E '^(- )?Base-Ref:' "espalier/changes/$TYPE/$SLUG/pipeline-state.md" | tail -1 | sed 's/.*Base-Ref:[[:space:]]*//' | tr -d '[:space:]')
git diff --name-only "$BASE"..HEAD -- . ':(exclude)espalier/'
```

Read that list and the coding report against triage's four questions
(`stages/triage.md` → The estimate): more than 3 source files (tests not
counted), more than one layer, a data-model or public-interface change, a
value on a risk axis (the coding report's Notes name every sensitive field
the coder handled), a change to what a flow in `wiki/critical-paths.md`
does. For a changed file that page names, read its hunks
(`git diff "$BASE"..HEAD -- {file}`): only a message, a label, a log line
or a comment changed → still quick; a condition, a calculation, a call,
what is stored or what is returned changed → outgrew the lane.

- **Still quick** → append `; reach confirmed: {n} file(s), {layer}` to the
  Stage 3 row's Notes and go to Stage 4.
- **Outgrew the lane** → append `; reach: escalate — {the failing question,
  with the path}` to the Stage 3 row's Notes and escalate.

#### Escalation to the full pipeline

From Stage 1 (the brief could not be written), from the reach check, or
because the reviewer filed a security finding. Never silent, never
automatic — the requirement was never approved, so the human decides. ONE
`AskUserQuestion`:

```
This change outgrew the quick lane: {reason}.
  1. Continue in the full pipeline — I write the full requirement
     (asking only what you have not already answered), you approve it,
     then the two-agent review (with the security auditor) and the rest
     run. Code already committed stays on the branch and is reviewed
     against the approved requirement.
  2. Abort — Status: ABORTED; the commits stay on the branch for you.
```

On 2: set `- Status: ABORTED`, add `| {stage} | ABORTED | {ts} | {reason} |`,
leave `- Current Stage:` where it is, and stop — nothing is reviewed,
pushed or opened.

On 1: delete the `- Mode: quick` line, rewrite the routing line to
`- Routed: {triage|flag} (escalated: {reason})`, add
`| {stage} | REROUTED | {ts} | {reason} |`, set
`- Current Stage: 1`, drop this file from consideration, and run the full
lane from Stage 1 — Stage 2, the Requirements Approval Gate, then Stage 3
— with three things settled here, because the run is not starting from
nothing:

- **The grill is not repeated.** `- Routed: triage` → the triage step
  already grilled this requirement and Stage 1 of this run wrote its
  record (`requirements-notes.md` → `## Resolved by grill`, the brief's
  `## Convention Notes`): Stage 1 keeps that record, rewrites the brief
  into the full `requirements.md` from it, and asks ONLY what the
  escalation newly opened — the reason above, and any `[quick-escalate]`
  finding — never a question the record already answers
  (`stages/triage.md` → The line: the requester is never asked the same
  thing twice). `- Routed: flag` → no grill ever ran (`--quick` skips
  it): the grill runs now, in full, as Stage 1 writes it (`--no-grill`
  still honoured).
- **`tasks.md` is written for the gap only.** The plan lists what is
  still to build or change to meet the full requirement; what the branch
  already holds is named once, at the top, as `Already on the branch:
  {files} ({shas})`, and is no task. Nothing already committed is
  re-planned; when the branch already meets every criterion the plan is
  one task — the tests or the correction the escalation reason calls for.
- **Stage 3 keeps what exists.** `- Base-Ref:` is NOT rewritten (the
  review and the certificate cover the whole change, the quick lane's
  commits included), the commits stay, and the coder's `TASK:` is the
  gap task from `tasks.md` — never a rebuild of what is on the branch.

Unattended (`--quick` in a headless run): no question — option 1's state
edits, then the full lane's own unattended rules.

#### Stage 4 — reviewer only

Spawn `harness-reviewer` ALONE each round with the `stages/4-panel.md`
review prompt and one added line:

```
QUICK MODE: there is no security auditor and no contract delta review this
run — your verdict is the only gate, and the line above that defers
abuse-test coverage does NOT apply. For every client-supplied value on a
risk axis (money / identity / permission / owner / state) the diff touches,
check against espalier/rules/security-standards.md that it is re-derived or
verified server-side AND that the diff carries a passing abuse test for it
(tamper → rejected → store unchanged). Write no security-record.md. A
finding on a risk-axis value — a missing abuse test included — is a P0
tagged [quick-escalate].
```

No `harness-security` spawn, no `security-record.md`, no contract. The gate
read is SINGLE-record:
`V=$(grep '^VERDICT:' espalier/changes/{type}/{slug}/review-record.md | tail -1)`,
written THIS round, with the record's `SPEC:` line read first as
`4-panel.md` step 3 reads it (none → an incomplete review; `SPEC: FAIL` →
a FAIL round, the next spawn a full review), then `PASS` /
`PASS_WITH_FIXES` with `p0=0 p1=0` → advance;
`FAIL` or any P0/P1 → the fixpoint loop exactly as `4-panel.md` steps 2–4
run it for one agent. A `[quick-escalate]` finding is not fixed around: it
is the escalation above, with the finding as the reason. On PASS: the
`| 4 | PASSED |` row, `certificate_write "espalier/changes/{type}/{slug}"`,
the `deviations_list` print, the
Post-Review drift and convention index — all as written, reading one
record — then the two SKIPPED rows for Stages 5 / 6 and on to Stage 7.

### Completion

As the full lane's Completion, in full: the record is projected onto the
espalier PR, both pull requests are left open, `espalier-stats.sh` counts
the run. A quick run's findings digest, territory notes and convention rows
are written exactly as a full run's are.
