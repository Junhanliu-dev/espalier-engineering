# Development Pipeline

## Lanes above and beside this pipeline

This file defines the FULL pipeline (`/espalier`, 10 stages). Related lanes
route into it rather than through it:

- `/espalier-fix` — the slim bug lane (7 stages, no Stage 2).
- `/espalier-map` — multi-session planning for efforts too big for one
  session (epics, greenfield). It plans only — a cleared map hands off
  `Status: FILED` change skeletons under `espalier/changes/feat/`, each with
  `charted_from:` frontmatter, and THIS pipeline adopts and runs them one at
  a time from Stage 1. See `espalier/skills/espalier-map/SKILL.md`.
- `/espalier-maprun` — the batch executor for a CLEARED map: an interactive
  master dispatches headless `/espalier` workers (stages 1–6, isolated
  worktrees, push-blocked) over hours/days, merges what passes into an
  integration branch, and relays worker questions to the human. Stages 7–10
  remain a deliberate human act on the assembled branch. See
  `espalier/skills/espalier-maprun/SKILL.md`.
- `--simple` (a MODE of `/espalier` and `/espalier-fix`, not a lane) — the
  human-review run: Stages 1–4 as below (the gate asks one question, Stage 4
  is the reviewer alone), Stages 5/6 as SKIPPED rows, then a Final Gate in
  place of 7–10: the full suite (`full_gate` — build, typecheck, lint, every
  test), an assembled brief, Approve /
  Request Changes / Abort. The code stays UNCOMMITTED for a human to commit
  by hand; the records live in `espalier/.simple/{slug}/` (gitignored) and
  Approve deletes them. No Stage 0 pre-flight, no certificate, no
  convention or drift write, no sweep, no push, no PR. Procedure:
  `espalier/skills/espalier/stages/simple.md`.
- The quick lane and triage (v0.32 — `/espalier` only) — a MODE, not a
  lane: the triage step grills the requirement, then sizes it; Stage 1 is
  a brief the orchestrator writes from that grill's record (no second
  grill; `--quick` skips triage and so the grill), Stage 2 and
  the Requirements Approval Gate do not run, Stage 4 is the reviewer alone,
  Stages 5/6 are SKIPPED rows, and Stages 7–10 run as below — the change is
  recorded in `espalier/changes/{type}/{slug}/`, the wiki swept, the code
  PR and the espalier PR opened. With `triage: on` in
  `espalier/.espalier-config` a plain `/espalier <requirement>` picks it by
  REACH before Stage 0: at most 3 source files in one layer, no data-model
  or public-interface change, nothing on a risk axis or a wiki critical
  path, criteria writable without a question → quick; anything else, or any
  doubt → this pipeline. One `triage:` line, no question; `--quick` /
  `--full` force a lane. Unattended runs and FILED-skeleton adoptions are
  always full. A diff that outgrew the lane, or a risk-axis review finding,
  escalates here with the human's consent. `/espalier-fix` does not triage.
  Procedure: `espalier/skills/espalier/stages/triage.md`,
  `espalier/skills/espalier/stages/quick.md`.
- `/espalier-simplify` — the evidence-first simplification survey of the
  EXISTING code. Read-only: it ranks accidental complexity with a proof
  record per candidate into `espalier/wiki/simplify-survey.md` and files
  proven cuts as `Status: FILED` skeletons under `espalier/changes/refactor/`
  (`simplify_from:` frontmatter) that THIS pipeline adopts and runs — the
  coder retires the whole boundary, the panel re-proves every retired name,
  and Completion flags the docs that described it for `/espalier-prune`. See
  `espalier/skills/espalier-simplify/SKILL.md`.
- `/espalier-repot` — moves the install between **inside mode** (`espalier/`
  a tracked directory; Stage 7 projects records onto an espalier PR) and
  **outside mode** (v0.30: the tree lives at
  `<parent>/espalier-main/<basename>/espalier/` in its own local git repo with
  no remote; the project holds a gitignored symlink and tracks NOTHING
  espalier-related). `/espalier-init --outside` installs outside from the
  start. In outside mode `espalier-pr.sh` commits records into that local repo
  instead of projecting an espalier branch — the code PR is the only PR, and
  the espalier row of `## Pull Requests` reads `local: <root> @ <sha>`. See
  `espalier/skills/espalier-repot/SKILL.md`.

## Stages

Each stage is a contract: trigger, what to load, the gate (the programmatic
condition that advances it), the output, the limit. The PROCEDURE — prompts,
gate scripts, bookkeeping — lives in the espalier skill's stage files and is
read at stage entry (`espalier/skills/espalier/SKILL.md` → Stage Execution
Protocol). The eleven headings below are frozen: `pre-push-gate.sh`,
`espalier-stats.sh`, and `maprun.py` parse stage numbers.

### 1. Requirements Analysis
- **Trigger:** New requirement received
- **Load:** the knowledge recall first (`knowledge_match` on the request against the entries of `espalier/knowledge/`, plus the project's own tool when `knowledge-external:` names one — every recalled line a lead to verify); then espalier/skills/espalier-requirements/SKILL.md (invokes espalier-grill unless `--no-grill`)
- **Gate:** requirements.md exists with ≥ 2 acceptance criteria; the grill's verdict recorded (`GRILLED (light|full)` / `SKIPPED: <reason>`); tasks.md exists with a `Done when:` per task
- **Output:** espalier/changes/{type}/{slug}/requirements.md (the contract — `## References` when the requester named a model; `## Known Pitfalls` when knowledge was recalled; `## Open Questions` carries every default the human ratifies at the gate) + tasks.md (the plan the gate shows and Stage 3 dispatches: tasks in dependency order, each with its files, signatures and done condition) + requirements-notes.md (derivation, alternatives, the grill's Q&A and its requester brief)
- **Procedure:** espalier skill → stages/1-2-requirements.md

### 2. Requirements Review
- **Trigger:** Requirements doc complete
- **Load:** espalier/skills/espalier-review/SKILL.md (main agent reviews)
- **Gate:** no P0/P1 findings; a heading outside the requirements contract set is a P2 with Fix = "move to requirements-notes.md"
- **Limit:** `max-req-rounds` (default 3, `espalier/.espalier-config`) — at the cap escalate (espalier skill → Escalation): `- Status: ESCALATED`, `| 2 | ESCALATED | {ts} | {reason, round count} |`
- **Human checkpoint (BLOCKING):** the user approves `requirements.md` before ANY coding — a Stage 2 PASS alone never starts Stage 3. Auto-approved only when `interactivity_mode` = unattended (CI / ESPALIER_UNATTENDED / ESPALIER_LOOP / ESPALIER_HEADLESS), never off a TTY test. The gate also collects `- Push-Target:` (Stage 7), `- Session-Boundary:` (the fresh-session preference for the Stage 2 and Stage 4 boundaries, read there — never asked again), and, when `deploy-verify: on` and deploy is configured, `- Deploy-Target:` (Stage 9).
- **Section approval:** with `section-approval: on` in `espalier/.espalier-config` (the default; `off` restores the one summary) the approval gate shows `requirements.md` and `tasks.md` one section at a time, full text, and waits on each — Looks right / Change something / Show the rest at once / Abort; a changed section is re-reviewed before the approval question; recorded as `- Section-Approval:` in pipeline-state.md; never on an unattended run
- **Output:** espalier/changes/{type}/{slug}/review-record.md (append); `| 2 | PASSED | {ts} | Requirements approved by user |`
- **Procedure:** espalier skill → stages/1-2-requirements.md

### 3. Coding Implementation
- **Trigger:** Requirements approved
- **Load:** the context pack (`context-pack.md` — paths and facts only, written in the approval-gate turn), then spawn `harness-coder` (espalier/agents/harness-coder.md); under `test-mode: folded` (default) the coder also writes the change's interface and failure-mode tests and the abuse test for every sensitive field it classifies, and verifies each cycle with the gate's own `exit_gate` call
- **Gate (PROGRAMMATIC, every coder return):** `- HANDOFF: true` on the report → archive it to `coding-log/` and continue with a fresh coder (the panel never sees a handoff report); `- BLOCKED-ON-REQUIREMENT:` → archive, the HUMAN resolves the criterion (conservative option ratified via `open_question_append`, or the criterion edited and its section re-reviewed; unattended: the conservative option, `(default — revisit)`), continue with a fresh coder carrying `RESOLUTION:` — the coder never edits requirements.md; then `exit_gate` — the discovered build, typecheck and lint exit 0 and, folded, the discovered tests scoped to the report's listed test files pass (exit 1 = red → a `GATE-RED` row and back to the coder without a panel round — red gates in a row for one coder target are capped at `max-code-rounds`, then escalate; exit 2 / 3 = run the gate by hand). The coder's self-reported "Build status: pass" is a claim, not the gate.
- **Task pace:** `- Task-Pace: step | all` in pipeline-state.md, chosen by the human at the approval gate (missing, quick, unattended → `all`). `step`: serial, and after each task's green exit gate and commit the human sees its evidence and answers Continue / Change something / Run the rest / Stop here (`TASK-CONFIRMED` / `PAUSED` rows); a change to the plan or a criterion is written to `tasks.md` / `requirements.md` BEFORE the code. A plan that is silent or wrong where the choices behave differently is never guessed: the coder stops with `- BLOCKED-ON-REQUIREMENT: plan T{n} — …` and the human answers
- **Constraint:** one spawn per sub-task; sub-tasks with pairwise-disjoint planned file sets may run concurrently, any overlap → serial; `report_archive` before every coder spawn after the first (`coding-report.md` is the CURRENT spawn's report)
- **Commits:** a task of `tasks.md` is one seam and lands as ONE commit, made when its done condition holds; with no `tasks.md` (a quick run) the coder commits each bounded unit at a clean point (one seam per commit, message per `espalier/rules/development-process.md` → Commit Conventions, staged by path — harness-coder.md → Commit Discipline); under PARALLEL DISPATCH no coder runs git — the orchestrator commits each part's files as one commit after the wave
- **Baseline (first entry only):** `Base-Ref: $(git rev-parse HEAD)` in pipeline-state.md — never overwritten on a re-spawn
- **Output:** code as atomic commits since `Base-Ref` + espalier/changes/{type}/{slug}/coding-report.md (`- Commits:`; + coding-log/)
- **Procedure:** espalier skill → stages/3-coding.md

### 4. Code Review (fixpoint loop — a two-agent review panel, re-review after EVERY fix)
- **Trigger:** Stage 3 gate green
- **Load:** every round TWO fresh agents on the CURRENT diff, concurrently — `harness-reviewer` (→ review-record.md; its Deviation Review: the report's `### Deviations` against the diff and the diff against the criteria — an unlogged or non-conservative departure is a `[deviation]` P1) and `harness-security` (→ security-record.md; a deviation relaxing a control on a sensitive field is a P0); folded: the reviewer's verdict covers code AND tests; round ≥ 2 runs in DELTA SCOPE (`CHANGED SINCE LAST REVIEW`, modes/re-review.md — a floor, not a ceiling)
- **Two steps, in order:** the reviewer first checks the diff against the spec — every acceptance criterion and every task's `Done when:`, one by one (`met` / `undone` / `wrong`), then the diff against them (`beyond`) — and writes `SPEC: PASS|FAIL undone={n} wrong={n} beyond={n}`; only on `SPEC: PASS` does it judge quality. `SPEC: FAIL` is a FAIL round whose quality checks were not run, and the round after it reviews the whole diff, not a delta
- **Gate (to leave Stage 4):** `SPEC: PASS` in review-record.md, and the MOST RECENT run of BOTH agents saw the CURRENT code and its last `VERDICT:` sentinel is `PASS` or `PASS_WITH_FIXES` with `p0=0 p1=0` — never "the earlier P0s were addressed". `V=$(grep '^VERDICT:' <record> | tail -1)`, both records written THIS round (baseline + `round={n}`); `ESCALATION_REQUIRED` runs the escalation protocol (espalier skill → Escalation), never advances
- **Loop:** a non-PASS verdict from EITHER agent → `report_archive`, re-spawn `harness-coder` under `FIX ROUND {n}:` (modes/fix-round.md — the defect CLASS, `### Class Sweep`), then a FULL panel round on the new diff — a fix is never the last action before the gate; the round's two sentinels + one bracketed finding per failing agent are snapshotted into Stage History (`| 4 | ROUND {n} FAIL | … |`) — the findings digest's only source
- **Limit:** `max-code-rounds` (default 3) — the `code=` numerator of `- Review Rounds:` is the number of FAILED rounds: it starts at 0, goes up by one in the same write as each `ROUND {n} FAIL` row and nowhere else, and is checked right after that write, BEFORE re-spawning; numerator = cap → no fix round, escalate (so the default allows three panel rounds and two fix rounds); security P0/P1 share the counter — at the cap `- Status: ESCALATED`, `| 4 | ESCALATED | {ts} | … |` (espalier skill → Escalation)
- **Certificate (on PASS):** `certificate_write` — `git add -A`, then `Reviewed-Diff: $(git diff <Base-Ref> -- . ':(exclude)espalier/' | git hash-object --stdin)` in pipeline-state.md — the push gate blocks unless it still matches
- **Security contract (on PASS):** `## Security-Sensitive Fields` in security-record.md → `contract_extract` → security-contract.md, the Stage 5/6 input; the deviations surfaced to the human (`deviations_list`, `deviations: {n}` in the PASSED row), drift processing (`drift_index`) and the boundary read (`- Session-Boundary:`) run on that PASS
- **Output:** review-record.md + security-record.md, BOTH overwritten each round; `| 4 | PASSED | … |`
- **Procedure:** espalier skill → stages/4-panel.md

### 5. Contract Phase (folded) / Test Writing (serial)
- **Trigger:** Stage 4 PASS
- **Load (folded, `test-mode: folded` — absent key honors legacy `speculative-tests: off` → serial):** `grep -q '^## Security-Sensitive Fields'` on security-record.md — no contract → `| 5 | SKIPPED | {ts} | folded: no contract |` and advance; non-empty → `contract_gaps`: every entry `covered_by:` a test in the diff → `| 5 | PASSED | {ts} | folded: contract covered at Stage 3 |`, no spawn; gaps → ONE `harness-coder` CONTRACT PHASE spawn reads security-contract.md and writes the abuse tests for the gap entries only
- **Gate (folded):** the Stage 3 exit gate re-run green on the contract tests (`exit_gate`) — on the gap path; the covered path's tests passed the Stage 3 gate and the panel already
- **Serial (`test-mode: serial`):** one spawn writes interface + failure-mode + contracted abuse tests; gate: tests exist for every changed public interface, pass, and every contracted field has its abuse test
- **Output:** the test files listed in coding-report.md (written fresh; the prior report in coding-log/)
- **Procedure:** espalier skill → stages/5-6-contract.md

### 6. Contract Delta Review (folded) / Test Review (serial)
- **Trigger:** Stage 5 done (or SKIPPED)
- **Load (folded, no contract):** `| 6 | SKIPPED | {ts} | folded: reviewed at Stage 4 |` — `Current Stage:` stays monotonic 3→4→5→6→7 (the push gate's integer parse, stats, and maprun depend on the rows)
- **Load (folded, contract):** ONE `harness-reviewer` in delta scope (the contract test files + security-contract.md; modes/stage6-abuse-coverage.md)
- **Gate:** single-record read — last `VERDICT:` is PASS/PASS_WITH_FIXES with `p0=0 p1=0`; every contracted field has a passing tamper → rejected → store-unchanged test (a missing one is a P0)
- **FAIL routing:** test-only fix → contract loop under `max-test-rounds` (default 3, cap checked BEFORE re-spawning); a fix touching any NON-test file → a FULL Stage 4 panel round under `max-code-rounds` (no second counter), then Stage 5 again
- **Serial:** `harness-reviewer` on the Stage 5 tests — Stage 4's fixpoint rule with a single-record gate read; round ≥ 2 in delta scope; limit `max-test-rounds`, at the cap escalate
- **Certificate (on PASS, both modes):** refresh `Reviewed-Diff` (`certificate_write` — it now covers the tests); serial mode reads `- Session-Boundary:` here
- **Output:** review-record.md (overwritten); `| 6 | PASSED | {ts} | contract delta review |`
- **Procedure:** espalier skill → stages/5-6-contract.md

### 7. Code Push
- **Trigger:** Stage 6 done
- **Full suite (PROGRAMMATIC, first — before anything is committed, projected or pushed):** `full_gate` — the discovered build, typecheck and lint exit 0 and the WHOLE test suite passes with a count > 0 (exit 1 = red → Stage 3 under the Rollback Rules, the fix re-certified by a full Stage 4 panel round; exit 2 / 3 = run the gate by hand). Written to `verify-result.md`, recorded `| 7 | VERIFIED | {ts} | full suite: … |`. This is the verification a human review waits on: no pull request opens on a tree that has not passed it, and it does not depend on CI
- **Gate (PROGRAMMATIC):** `verify-result.md` reads `- Result: PASS` for the current tree; clean working tree OUTSIDE `espalier/` (`espalier/` is expected dirty — it is the projection's source); branch name matches convention; no merge conflicts; the pre-push hook (`espalier/hooks/pre-push-gate.sh`) passes — `Current Stage:` ≥ 7, `Reviewed-Diff` matches, and its own build / typecheck / lint / test run is green (the backstop: it re-runs what `full_gate` ran)
- **Human checkpoint:** confirm the push target — SKIPPED when `- Push-Target:` pre-authorized the canonical remote at the approval gate; `ASK` or missing → prompt here (unattended: the canonical remote, recorded `PUSH-DEFAULT`); a different remote → stop, never pushed elsewhere (`stages/7-10-delivery.md` step 4)
- **Commits:** the coder's commits are pushed as made — the pipeline never squashes or rebases them (squash-merge is the pull request's policy; the post-merge hook maps it back); code left uncommitted is committed by path under the report's message. The change's `espalier/` paths do NOT ride the code branch: they are projected onto a sibling branch (`{type}/{slug}-espalier`) by `espalier/hooks/espalier-pr.sh project`
- **Doc sweep:** `harness-reviewer` in `WIKI SWEEP:` mode (`espalier/agents/modes/wiki-sweep.md`) reads this change's diff against `espalier/wiki/` + `espalier/rules/` and patches what the diff falsified — additive only, every patch citing a hunk, deletions proposed in `doc-patches.md` and never applied; skipped when the diff touches no source file
- **Pull requests:** `espalier-pr.sh open` opens BOTH against the canonical branch — siblings, never a stack (GitHub closes a child PR when its base branch is deleted, irrecoverably). Recorded in `## Pull Requests`. No `gh` → exit 5, warn, continue: the pipeline never blocks on the forge. Outside mode (`outside-root:` in `.espalier-config`): the code PR only; the records are a commit in the outside repo (`espalier-pr.sh` handles both modes — the procedure is unchanged)
- **Output:** `## Commits` rows — one per commit in `Base-Ref..HEAD` (Stage 7, SHA, files) in pipeline-state.md (`record_commits`) — read by `/espalier-fix` reverse lookup, written BEFORE the projection so they ride the espalier PR; the convention index projected with the records; the PARTIAL_FIX reverse-link when applicable
- **Procedure:** espalier skill → stages/7-10-delivery.md

### 8. CI Verification
- **Trigger:** pushed
- **Opt-in (v0.31):** runs only when `ci-verify: on` in `espalier/.espalier-config` (`stage_opt ci-verify`). Off or absent (the default) → `| 8 | SKIPPED | {ts} | ci-verify off |` and advance — a clean pass: the Stage 7 full suite already verified the tree, and the repo's CI still runs on the pull request for whoever merges it
- **Gate (PROGRAMMATIC when on — all true):** `ci_status == "success"`, `total_tests > 0`, `tests_passed == total_tests`, `lint_errors == 0` — verified by running the CI command or reading CI output
- **Wait protocol (remote CI):** never poll across messages — one BLOCKING watch per bash call (`gh run watch <run-id> --exit-status` or the provider's equivalent), chunked at ~9 minutes per call; the Stage 8.5 bash may ride the first watch call
- **Rollback:** `total_tests == 0` → Stage 3 (folded — tests are a Stage 3 duty; serial → Stage 5); build or lint failure → Stage 3
- **Output:** espalier/changes/{type}/{slug}/ci-result.md
- **Procedure:** espalier skill → stages/7-10-delivery.md

### 8.5 Doc Drift Check (notify-only)
- **Trigger:** Stage 8 passed or SKIPPED
- **Gate:** none — `stage85_drift` reads `espalier/.drift-state.tsv`, appends a notify table to the change's `doc-patches.md`, surfaces one line; edits no rule/wiki/spec, prompts nothing, never blocks
- **Note:** "8.5" is a label, NOT a numeric stage — `Current Stage:` never holds `8.5` (the push gate's integer parse); recorded in Stage History notes only
- **Output:** espalier/changes/{type}/{slug}/doc-patches.md (on demand)
- **Procedure:** espalier skill → stages/7-10-delivery.md

### 9. Deployment Verification
- **Trigger:** Stage 8 passed or SKIPPED
- **Opt-in (v0.31):** runs only when `deploy-verify: on` in `espalier/.espalier-config` (`stage_opt deploy-verify`). Off or absent (the default) → `| 9 | SKIPPED | {ts} | deploy-verify off |` and advance, whether or not a deploy was discovered — the pipeline never deploys unless the repo asked it to
- **Load (when on):** the `## Deploy & Verification` section of `espalier/rules/development-process.md`
- **Modes (when on):** no deploy configured → `| 9 | SKIPPED | {ts} | no-deploy-config |` and advance (a clean pass); configured → confirm the target (SKIPPED when `- Deploy-Target:` was pre-authorized; `ASK` or missing → prompt), run the discovered deploy command (or confirm the automatic deploy), then the discovered health check. Unattended: pre-authorized → proceed; `ASK`/missing → `| 9 | SKIPPED | {ts} | deploy needs-human (unattended) |` — an unauthorized target is NEVER auto-deployed
- **Gate (PROGRAMMATIC when on and configured):** health check succeeds (HTTP 2xx on the health path, or the health command exits 0)
- **Rollback:** health check fails → do NOT proceed; surface it, follow the project's rollback/redeploy procedure, record it
- **Output:** espalier/changes/{type}/{slug}/deploy-result.md (on demand)
- **Procedure:** espalier skill → stages/7-10-delivery.md

### 10. User Confirmation
- **Human checkpoint:** final delivery acceptance — present `delivery-brief.md` (`delivery_brief`: requirement, ratified decisions, deviations, verdicts, rounds, commits, the full-suite result, CI / deploy when they ran — assembled from the records, never authored) and offer the quiz (interactive only, default no); Approve / Request Changes via `AskUserQuestion` (Request Changes → one rollback to Stage 3: a `FIX ROUND` coder carrying the note, the Stage 4 panel, Stages 5/6, Stage 7 from its full suite with the new commits pushed onto the two open pull requests, then this checkpoint again). In the same call, when `knowledge_candidates` found any, offer the entries drafted from `log.md` — only the ones the human keeps are written (`knowledge_add`) to `espalier/knowledge/`. Push and deploy pre-authorization NEVER extend here
- **Non-interactive exception:** unattended → record `delivery auto-accepted (non-interactive)` and mark COMPLETE — do not hang
- **Output:** espalier/changes/{type}/{slug}/delivery-brief.md (carrying `## Pull Requests` and, when the sweep wrote anything, `## Doc Refresh`); pipeline-state.md `- Status: COMPLETE`; both PRs left OPEN — merging is a human act the pipeline never performs; deviations copied to requirements-notes.md `## Settled for next time`; log.md (this run's knowledge candidates) and any accepted `espalier/knowledge/` entries; the bookkeeping projected and pushed onto the espalier PR (`espalier-pr.sh {type} {slug} close 'chore(espalier): close {slug}'` — never a commit on the code branch; the local copies the pushed branch holds are then retired); both PR links presented
- **Procedure:** espalier skill → Completion

## Rollback Rules
- Rollback targets the EARLIEST stage where the failure originated — the
  stage the failing stage's own rule names
- The named targets are followed whatever the distance: a red Stage 7 full
  suite → Stage 3, a Stage 8 failure → Stage 3 (serial, no tests → Stage 5),
  a Stage 10 Request Changes → Stage 3. A failure with no named target is
  not rolled back — escalate instead
- Each rollback increments a counter; > `max-rollbacks` total rollbacks (default 3,
  from `espalier/.espalier-config`) → human takeover (espalier skill →
  Escalation: one question — one more / I take over / abort; an unattended
  run stops with `- Status: ESCALATED`)

## Review Cycle Limits
Round caps are read from `espalier/.espalier-config` (default 3 each); fall back
to 3 if the file or key is missing.

| Review Type | Max Rounds (config key) | Default | On Exceed |
|-------------|-------------------------|---------|-----------|
| Requirements | `max-req-rounds` | 3 | Human decision |
| Code | `max-code-rounds` | 3 | Human decision |
| Test | `max-test-rounds` | 3 | Human decision |

"Human decision" is the espalier skill's Escalation procedure. A numerator
on `- Review Rounds:` counts FAILED rounds — one per `ROUND {n} FAIL` row —
and the loop escalates when it equals the cap. `max-code-rounds` also caps
the red Stage 3 gates in a row for one coder target.

Under `test-mode: folded`, code+test findings share the `max-code-rounds`
loop (they are one diff); `max-test-rounds` counts contract delta-review
rounds only, and a code-touching contract fix consumes `max-code-rounds`.

## Multi-Developer Maintenance

Maintenance follows per-mechanism lanes — the full table and the three
conflict recipes (maintenance-commit conflicts, per-key convention conflicts,
slug collisions across branches) live in `/espalier-prune` →
Multi-Developer Discipline, which owns the maintenance discipline.
