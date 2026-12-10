# /espalier — Stage 3 procedure

> Loaded by the espalier SKILL's Stage Execution Protocol when Stage 3
> starts (coding — requirements approved). The router holds pre-flight, resumption, the state file,
> rollback, human checkpoints, and completion; `espalier/pipeline.md` is the
> contract. Verbatim procedure — read once, at stage entry.

### Stage 3 Entry: Context Pack (assemble once — every spawn reuses it)

In the SAME orchestrator turn that presents the Requirements Approval Gate
prompt — the pack is paths/facts only and approval-independent — write
`espalier/changes/{type}/{slug}/context-pack.md` (overwrite if resuming a
pre-Stage-3 crash; never rewrite it mid-loop — re-spawn rounds reuse it).
On **Edit** that changes the layer set, re-derive the pack before
re-asking; on **Abort** it is harmless dead weight:

```markdown
# Context Pack: {slug}
- Requirement: espalier/changes/{type}/{slug}/requirements.md
- Tasks: espalier/changes/{type}/{slug}/tasks.md  (the approved plan — order, files, signatures, done conditions; `none` on a quick run)
- Layers touched: {layer list, from tasks.md}
- Layer specs: espalier/skills/espalier-coding/specs/{layer}.md  (one line per touched layer)
- Rules: espalier/rules/coding-standards.md · engineering-structure.md · security-standards.md · production-standards.md
- Reference files: {1-2 existing files per touched layer that exemplify its conventions}
- Facts established: {verified facts a spawn must not re-derive, one per line, each with `path:line` — or "none"}
- References: {requirements.md `## References` entries — path and what to take from it, one per line; or "none"} — the requester's model for this change, read before the reference files
- Knowledge: {`espalier/knowledge/{file}.md` for every entry recalled at Stage 1, one per line with its index sentence; or "none"} — what an earlier change learned here; a lead to verify against the code, as with Scoped docs
- Grep-only: {`grep_only_files` output — path (size), one per line; or "none"} — searched, never Read; grep for the symbol
- Scoped docs: {`scoped_docs <reference files>` output — nearest last; or "none"} — workspace docs on the path from each reference file up to the repo root (root instruction file excluded — always loaded). Grep each for the files you touch; Read the matching sections (offset/limit). A claim there is a trap, an invariant, a deliberate stub, or a rejected alternative: verify it against the code before relying on it, as with the pack.
- Verify: `. espalier/hooks/drift-helpers.sh && exit_gate espalier/changes/{type}/{slug} {test files}` — one call, the gate's own commands (build ∥ typecheck ∥ lint, then the tests named)
- Build: {build command} · Lint: {lint command} · Tests: {test command}
```

Fill the two new lines from the helpers (`. espalier/hooks/drift-helpers.sh`):
`grep_only_files` lists every tracked file matching `grep-only-paths:` in
`espalier/.espalier-config` with its size — patterns and sizes, no threshold;
`scoped_docs {reference files}` walks up from each reference file collecting
`CLAUDE.md` / `AGENTS.md`, nearest last, root excluded, de-duplicated. Empty
output → `none`. On Codex / Copilot the `- Scoped docs:` line is the only path
by which a workspace doc reaches a coder.

**Requirement shape (information only).** Before the first coder spawn,
print `req_shape_check "espalier/changes/{type}/{slug}"` — every
`requirements.md` heading outside the contract set (espalier-requirements
→ "Contract and notes"), each with `→ requirements-notes.md`. No size, no
refusal: the human approved this text at the gate; the line is for the next
Stage 2, not this Stage 3.

**Baseline — once, before the first coder spawn.** Every later step
measures the change from `- Base-Ref:` — the panel's `COMMITS:` line, the
review certificate, `record_commits`, the push gate. Record it when the
state file has none; a re-spawn, a rollback or a resumed session never
overwrites it (the quick and simple lanes wrote it with the state file, so
this is a no-op there):

```bash
STATE="espalier/changes/$TYPE/$SLUG/pipeline-state.md"
if ! grep -qE '^(- )?Base-Ref:' "$STATE"; then
  BASE=$(git rev-parse HEAD) || exit 1
  AFTER='^- Status:'; grep -q "$AFTER" "$STATE" || AFTER='^## Status'
  awk -v b="$BASE" -v a="$AFTER" '{ print } !d && $(0) ~ a { print "- Base-Ref: " b; d = 1 }' "$STATE" > "$STATE.tmp" && mv "$STATE.tmp" "$STATE"
fi
grep -E '^(- )?Base-Ref:' "$STATE"
```

The last line prints the recorded SHA; no output means the state file has
no `## Status` block — stop and repair it, never run Stage 3 without a
baseline.

Derive the layer list and reference files ONCE (from the requirement +
`engineering-structure.md` + a quick glob of the touched layers). The
pack lists PATHS AND FACTS only — never conclusions, never verdicts,
never "this part is fine": every agent still reads the named files
itself and trusts the current code over
the pack. Add the `CONTEXT PACK:` line to EVERY Stage 3-6 spawn prompt (the
prompt templates below carry it). A spawn that finds no pack (resumed old
change, fix lane before its pack step) falls back to its own discovery —
the pack is an accelerator, never a gate.

### Parallel Sub-Tasks (Stage 3)

The sub-tasks ARE the tasks of the approved `tasks.md` — one coder spawn per
task, never re-derived here (sizing rules: espalier-requirements → Task
Decomposition). A second spawn costs one context-pack read; a spawn that
runs past its attention costs a review round. The contract phase stays one
spawn; a contract too large for one spawn hands off (harness-coder.md →
Handoff). Splitting changes DISPATCH only: the panel still reviews the
COMBINED diff once.

No `tasks.md` in the change folder (a run approved before v0.32, a quick
run): the requirement is the one task — or, when `requirements.md` still
carries an inline Task Decomposition list, its sub-tasks in the order
written.

**Order.** A task is READY when every task its `After:` names is done
(its files committed, its done condition met). Dispatch in waves: all
ready tasks, then the tasks they unblocked, until none remain. A task
whose `After:` is not done is never dispatched early, however disjoint its
files. Tick each finished task in `tasks.md` (`## T2 — … ✓ {sha}` — the
task's commit; its LAST one when the report lists more than one) in the
same bash that records its commit — a resumed session reads the ticks.

**The plan is kept true, before and after each task.** Before a task is
dispatched, re-read its block in `tasks.md`: a block that contradicts an
acceptance criterion or a ratified default — or that no longer reads as
the human approved it — is asked about first (which text stands), the
document corrected, and only then dispatched. After a task returns, a
`### Deviations` line that quotes a `tasks.md` line means the code now
differs from the plan: correct that line in `tasks.md` to what was built,
in the same bash that ticks the task, and say `plan corrected: T{n} —
{the line}` in the step checkpoint (or in the Stage 3 row under `all`).
The plan a later reader opens never disagrees with the code. In the step
checkpoint that line goes under `Settled by the approved text` — a call
made without asking the human is still one the human is shown.

**Every file a task wrote passes the edit check.** The layer-boundary
check runs as a hook on `Edit` / `Write`; a file a coder wrote through the
shell (a heredoc, `>>`, a script) never met it. After each task's commit —
both paces, before the checkpoint or the next wave — run the check over
the files of EVERY commit the task made: `{shas}` is each sha on the
report's `- Commits:` lines, space-separated (one for a planned task; a
quick run's one task may list several — all of them are checked):

```bash
[ -f espalier/hooks/check-layer-boundaries.sh ] && for sha in {shas}; do git show --name-only --format= "$sha"; done | sort -u | while IFS= read -r f; do
  [ -f "$f" ] || continue
  bash espalier/hooks/check-layer-boundaries.sh "$PWD/$f" || echo "BOUNDARY: $f"
done
```

A `BOUNDARY:` line is a red gate, handled and COUNTED as one (Stage 3 exit
gate step 3: the `GATE-RED` row, the cap, then the re-spawn): back to the
coder with the check's output, a new commit, the check again. No output is
a pass.

### Task pace (the human's choice at the approval gate)

`- Task-Pace:` in pipeline-state.md — `step` or `all`; a missing line, a
quick run, and every unattended run are `all`.

**`all`** — the waves below, no stop between tasks.

**`step`** — one task at a time, and the human confirms each before the
next starts. Dispatch is SERIAL in dependency order: no wave, no
`PARALLEL DISPATCH` lines, the coder builds and commits its own task. A
handoff, a blocked report or a red exit gate is handled as written first;
the checkpoint comes only once the task's exit gate is green and its
commit is ticked in `tasks.md`. In the same bash as the tick, record that
the task is built and awaits its answer —
`stage_row "$TYPE" "$SLUG" 3 TASK-DONE "T{n} {sha}"` — the row a resumed
session reads (below). Then print the task checkpoint — from the
coding report and the gate's output, never from memory of the run:

```
T{n} — {the task's title}   ({k} of {N})
- Done when: {the task's condition} → {the evidence the report gives for it}
- Gate:      {exit_gate's lines, one per job}
- Commit:    {sha} — {files}
- Deviations: {the report's ### Deviations lines, or none}
- Settled by the approved text: {each plan line the coder found wrong or
              silent and built from a criterion or a ratified default
              instead — "plan: {line} → built: {what}, per {AC n / the
              default}"; tasks.md is already corrected; or none}
- Pitfalls:   {the report's ### Pitfalls lines, or none}
- Next:      T{n+1} — {title}   (after the last task: the review)
```

and ask, ONE `AskUserQuestion`:

```
T{n} is built, verified and committed.
  1. Continue — {T{n+1}, or the review}
  2. Change something — tell me what
  3. Run the rest without stopping
  4. Stop here — nothing is lost; /espalier shows this checkpoint again
```

- **1** → `stage_row "$TYPE" "$SLUG" 3 TASK-CONFIRMED "T{n}, by user"`,
  then the next task.
- **2** → the answer is feedback on THIS task. When it changes what the
  plan or the requirement says — a different signature, a criterion
  reworded, a task added — correct `tasks.md` / `requirements.md` FIRST
  (the answer is the approval; re-run the Stage 2 review on the changed
  section only), and only then the code: the document a later change
  reads must never disagree with what was built. Then `report_archive …
  "task{n}-fix"` and re-spawn the coder on the same task with one added
  line, `FEEDBACK: {the human's words}` — a new commit, never an amend —
  and show the checkpoint again. Not a review round; it counts against no
  cap.
- **3** → rewrite the line to `- Task-Pace: all`, record
  `TASK-CONFIRMED "T{n}, by user; pace → all"`, and run the remaining
  tasks in waves.
- **4** → `stage_row … 3 PAUSED "after T{n}, by user"`, leave
  `- Status: IN_PROGRESS` and `- Current Stage: 3`, and stop. Stopping
  confirms nothing: T{n} stays unconfirmed.

A resumed `step` run reads the Stage History first. When the last
`TASK-DONE` row has no `TASK-CONFIRMED` row after it — the run was paused
at that task's checkpoint, or the session ended there — print that task's
checkpoint again (from `coding-report.md`, which still holds its report,
and a fresh `exit_gate`) and ask the same question: the human confirms
T{n} before T{n+1} or the review starts. Otherwise it starts at the first
unticked task. No checkpoint is shown again for a task that has its
`TASK-CONFIRMED` row.

Within one wave (`all`), compare the ready tasks' planned file sets (their `Files:`
lines). Sub-tasks are PARALLEL-SAFE only when the sets are pairwise
disjoint — counting any shared module both would edit (barrel files, route
tables, migration indexes, shared fixtures are overlap — and each
sub-task's planned TEST files count too: shared test fixtures, helpers, or
suite barrel files are overlap). Dispatch
parallel-safe sub-tasks as concurrent `harness-coder` spawns in ONE message,
with two extra lines in each prompt:

- `REPORT TARGET: espalier/changes/{type}/{slug}/coding-report.part-{n}.md`
  — parts, never `coding-report.md` directly.
- `PARALLEL DISPATCH: do NOT run the build / test / dependency-install
  commands (nor exit_gate), and do NOT run git — other coders share this
  working tree and concurrent runs corrupt each other. Write code only; put your commit
  message under "- Commit:" in your part; the orchestrator runs the exit
  gate on the combined result and commits each part's files as one commit
  after the wave.` (The coders' self-run build is a convenience
  check, not a gate — the orchestrator's Stage 3 exit gate is, and it still
  runs.)

After ALL return, check each part for the handoff sentinel first
(`grep -q '^- HANDOFF: true' coding-report.part-{n}.md`): a part that
carries it is archived (`report_archive` with the part's path as DIR is not
the shape — move it by hand to `coding-log/NN-handoff-{n}-part{k}.md`) and
continued by a fresh coder on the SAME part target with the `CONTINUATION:`
line (Stage 3 exit gate, below) BEFORE concatenation; the combined report
never carries the sentinel. Then concatenate the parts into
`coding-report.md` in sub-task order — KEEP the part files until the Stage 3
exit gate passes — and run the
exit gate ONCE on the combined tree. A failure attributable to one sub-task
re-spawns only that coder, again targeting ITS `coding-report.part-{n}.md`
(never `coding-report.md` — an overwrite there would erase the other
sub-tasks' reports that Stages 4-6 read); re-concatenate after the fix.
Unclear attribution → re-run the failing sub-tasks serially (serial
re-spawns may run the build themselves again). Only after the exit gate
passes: commit each part's files as ONE commit with the part's `- Commit:`
message, in sub-task order (`git add {the part's Files created / modified /
Test files}` — never `-A`, never `espalier/`), record the SHAs under the
combined report's `- Commits:`, then delete the part files. Any overlap or
uncertainty → serial dispatch.

### Sub-Agent Delegation

**Stage 3 (Coding):**
```
Agent tool:
  prompt: |
    You are the harness-coder.
    Your instructions are espalier/agents/harness-coder.md (auto-loaded as
    your system prompt on Claude Code; read it only if it is not already in
    your context).

    CONTEXT PACK: espalier/changes/{type}/{slug}/context-pack.md — read it
    first; it names the layers/specs/rules/reference files (paths and facts
    only — verify against current code).
    REQUIREMENT: {paste requirement from Stage 1 output}
    TASK: {the task's whole block from tasks.md — id, Files, Signatures,
    Done when, Criteria} — build THIS task only; its `Done when:` is your
    finish line, and its `Files:` / `Signatures:` are the plan you were
    approved to build (a departure is a Deviation — log it, never widen
    silently). Report `- Task: T{n} — done: {the evidence the done
    condition asks for}`.
    {On a continuation after a handoff add:}
    CONTINUATION: espalier/changes/{type}/{slug}/coding-log/NN-handoff-{n}.md
    — read its ## Handoff first; its Facts are verified (cite them, do not
    re-derive), its Remaining is your task list.
    {On a re-spawn after a blocked report add, with the CONTINUATION line
    naming coding-log/NN-blocked-{n}.md:}
    RESOLUTION: {the human's decision — or the unattended default — on the
    criterion in the continuation's ## Blocked block, one line}
    TESTS: alongside the code, write the interface tests and failure-mode
    tests for this change per espalier/skills/espalier-testing/SKILL.md,
    and the abuse test (tamper → rejected → store unchanged) for every
    client-supplied sensitive value you classify under Security-Aware
    Coding. The Stage 4 auditor's contract may name more fields; a
    contract phase then writes only the gaps. List the test files in
    their own "Test files" subsection of the coding report.
    {On a change whose requirements.md carries simplify_from: add:}
    SIMPLIFICATION CHANGE: read espalier/agents/modes/simplification.md
    first (its harness-coder section) — requirements.md is a cut filed by
    /espalier-simplify; apply "Simplification Changes: Retire the Whole
    Obligation" and report a "### Retired Surface" block.

    COMMITS: this task is ONE commit, made when its done condition holds —
    message per espalier/rules/development-process.md → Commit Conventions,
    body cites {type}/{slug} T{n}; stage by path, never espalier/. A task
    of tasks.md is one seam — the plan already cut the work at its seams —
    so this line and Commit Discipline agree: its "never the whole task as
    one commit at the end" (and the You Must NOT line that repeats it) is
    about work holding several seams, which this task does not. (A task that genuinely needs a second commit — a
    mechanical rename before the change — says why in the report.) List
    every commit under "- Commits:". Under
    PARALLEL DISPATCH you run no git: the one commit is the message you
    put under "- Commit:", made by the orchestrator after the wave.
    {With no tasks.md — a quick run, a change approved before v0.32 —
    replace the COMMITS paragraph above with:}
    COMMITS: there is no task plan, so the requirement is your task and
    Commit Discipline applies as written — one commit per seam, each at a
    clean point, message per espalier/rules/development-process.md →
    Commit Conventions, body cites {type}/{slug}; stage by path, never
    espalier/. List every commit under "- Commits:" — each one is checked.
    PLAN GAP: the task block is the contract for HOW, as requirements.md
    is for WHAT. When it is silent or wrong on something you must settle
    to finish — which existing function to call, a signature the code
    does not have, a file that is not what the plan says it is — look
    first at what the human approved: an acceptance criterion, a
    `## Open Questions` default, a decision recorded in
    requirements-notes.md. When one of those settles it, the approved
    text wins over the plan line: build to it and log one
    `### Deviations` line that quotes the plan line and the approved
    text that overrides it — the orchestrator corrects tasks.md from
    that line. When NOTHING approved settles it and the candidates would
    behave differently for a caller or a user, do NOT pick one — not the
    likelier one, not the conservative one: it is case 3 of Territory vs
    Contract. Stop at a clean point with a `## Blocked` block
    (`- Criterion: plan T{n} — {the plan's line, or "silent on
    {what}"}`, `- Contradiction:` the `path:line` that shows it,
    `- Options:` the conservative one first) and the sentinel
    `- BLOCKED-ON-REQUIREMENT: plan T{n} — {what}`. A gap whose
    candidates behave the same (a private name, a helper's shape) is
    yours to settle: one `### Deviations` line.
    FILE WRITES: every change to a tracked file goes through Edit or
    Write — an append with `>>`, a heredoc, a script that writes a file
    all count as shell edits and are not allowed (Editing Discipline):
    they skip the edit hook. A write you made any other way is named in
    your report under "### Deviations".
    PITFALLS: under "### Pitfalls" in your report, one line per trap you
    hit or implicit rule you had to discover to finish this task —
    `path:line — what a newcomer would get wrong here` — or the single
    line `- none`. Facts about the code, not a diary: these are offered to
    the human as knowledge for the next change.

    When done, write your coding report to:
    espalier/changes/{type}/{slug}/coding-report.md
```

(With `test-mode: serial`, drop the TESTS lines — tests are written after
the final panel PASS instead; see the Stage 5/6 section.)

**Stage 3 exit gate (PROGRAMMATIC — after EVERY coder return, before any
panel spawn).** Order matters — sentinel first, gate second, so a handoff
report is archived before anything overwrites or appends to it:

1. **Sentinel.** `grep -q '^- HANDOFF: true' espalier/changes/{type}/{slug}/coding-report.md`
   (after a parallel wave: each `coding-report.part-{n}.md`). Present → the
   coder handed off at a clean point (harness-coder.md → Handoff).
1b. **Blocked sentinel.** `grep -q '^- BLOCKED-ON-REQUIREMENT:' …coding-report.md`
   (same files). Present → the coder stopped at a clean point because the
   code contradicts a criterion and no conservative option satisfies it
   (harness-coder.md → Territory vs Contract). Treat it as a handoff for
   steps 2-4 with these differences: the archive label is `blocked-{n}`,
   the row is `| 3 | BLOCKED {n} | {ts} | {criterion} |`, and BEFORE the
   continuation spawn the criterion is resolved — by the human, never by
   you or the coder. Interactive: ONE `AskUserQuestion` carrying the
   report's `## Blocked` block (Criterion, Contradiction, Options):
   ```
   The code contradicts an approved criterion; the coder stopped.
     1. Take the conservative option (default) — recorded under
        ## Open Questions as ratified; the criterion stands
     2. Change the criterion — tell me the new text; I edit the line,
        re-run the Stage 2 review on that section, and continue (this
        answer is the approval — no second gate)
     3. Abort — Status: ABORTED
   ```
   When the sentinel reads `plan T{n} — …` (a PLAN GAP: the task block
   was silent or wrong), the same question with its first line as `The
   plan did not settle this; the coder stopped rather than guess.` and
   option 2 as `Tell me the answer — I correct tasks.md first (and
   requirements.md when a criterion changes), then the coder continues
   from the corrected plan`. On option 2, in either form, the document
   is corrected BEFORE the continuation spawn — the code is never ahead
   of the text the human approved.
   Option 1: `. espalier/hooks/drift-helpers.sh && open_question_append
   "espalier/changes/{type}/{slug}" "{criterion} → {conservative option}
   (ratified at Stage 3 BLOCKED {n})"`. Unattended (`interactivity_mode`
   = unattended): option 1 with `(default — revisit)` in place of
   `(ratified …)`, no question, never a hang. The continuation prompt
   then carries `CONTINUATION:` naming `coding-log/NN-blocked-{n}.md` AND
   a `RESOLUTION:` line (the decision, one line). The panel never sees a
   blocked report.
2. **Archive** (sentinel present). `. espalier/hooks/drift-helpers.sh &&
   report_archive "espalier/changes/{type}/{slug}" "handoff-{n}"` moves the
   report to `coding-log/NN-handoff-{n}.md` ({n} counts this change's
   handoffs); append `| 3 | HANDOFF {n} | {ts} | {remaining item count};
   next: {file} |` to Stage History.
3. **Gate.** `exit_gate "espalier/changes/{type}/{slug}"` (drift-helpers.sh)
   runs the discovered build, typecheck and lint as concurrent jobs, then — folded
   mode — the discovered test command scoped to the coding report's listed
   test files where the runner supports path filtering (full suite where it
   does not), and prints one line per job plus the log path of any failure.
   The commands have one source: the `run_build` / `run_typecheck` /
   `run_lint` / `run_tests`
   bodies init substituted into `espalier/hooks/pre-push-gate.sh`. Exit
   codes: `0` green; `1` a job failed — red; `2` a `run_*` function is
   missing or unparseable in a
   customised gate; `3` the greenfield placeholder gate. Only `1` is red.
   On `2` or `3` run the gate by hand exactly as before: build, typecheck
   and lint as concurrent background jobs in ONE bash call (`$BUILD & $TYPECHECK & $LINT &`,
   per-pid `wait`s, each job's output to its own temp file) — UNLESS the
   discovered commands plainly depend on each other, then serial — then the
   scoped test run; concurrency changes the wait, never the gate. The
   coder's self-reported "Build status: pass" is a claim, not the gate. On
   red, record it, check the cap, and only then re-spawn — do NOT spawn the
   review panel on unbuildable or failing code (a wasted panel round), and
   do NOT count it as a P0 round (the `code=` numerator does not move):
   ```bash
   . espalier/hooks/drift-helpers.sh && stage_row "$TYPE" "$SLUG" 3 GATE-RED "{target} {k} — {the failing job}: {its log path}"
   ```
   `{target}` names what the coder was spawned on — `T{n}` (`T1` when
   there is no `tasks.md`), `T{a}-T{b}` for a wave's combined gate,
   `round{n}` for a `FIX ROUND {n}`, `contract` for the contract phase.
   `{k}` counts this target's red gates IN A ROW: 1 when the Stage History
   holds no `GATE-RED` row for this target or its gate has been green
   since the last one, else that row's `{k}` + 1. A `BOUNDARY:` line
   (above) writes the same row with `boundary: {file}` as the failing job
   and counts in the same `{k}`. The cap is `max-code-rounds` (default 3;
   the espalier skill → Escalation holds the read, with `CTR="gate
   {target}"`): `{k}` = cap → the coder is NOT re-spawned — escalate
   (Escalation, counter `gate {target}`; unattended: `- Status: ESCALATED`
   and stop). `{k}` < cap → archive the current report
   (`report_archive … "exit-gate-fix"`) and re-spawn the coder with the
   failing job's log.
4. **Continuation** (sentinel present). Green or red, the next spawn is a
   fresh `harness-coder` with the SAME prompt (same REPORT TARGET for a
   part) plus the `CONTINUATION:` line naming
   `coding-log/NN-handoff-{n}.md` (`NN-blocked-{n}.md` plus the
   `RESOLUTION:` line after a blocked report) — and, when the gate was
   red, the failing log, exactly as a red gate re-spawns a coder (its
   `GATE-RED` row and cap included). The panel is spawned only
   on a report without the sentinel. Unattended runs (maprun workers) need
   no human for any of this. A continuation that comes back with the same
   sentinel and nothing gained — a handoff whose `Remaining` list is no
   shorter than the one it was given, a block on a criterion its
   `RESOLUTION:` line already settled — is a red gate too: the `GATE-RED`
   row (`handoff without progress` / `blocked again on {criterion}` as the
   failing job), the same `{k}`, the same cap. A handoff that shortened
   the list is progress and counts nothing.

`report_archive DIR LABEL` runs before EVERY coder spawn after the first,
so `coding-report.md` is always the CURRENT spawn's report and every prior
spawn's report is one file in `coding-log/` (read only when named). Labels
name the spawn that wrote the archived report: `stage3` (`stage3-part{k}`
for a wave's parts), `handoff-{n}` (`handoff-{n}-part{k}`), `blocked-{n}`,
`round{n}-fix` (the FIX ROUND {n} report), `exit-gate-fix`,
`contract-phase`, `task{n}-fix` (a step checkpoint's feedback), and
`task-T{n}` — T{n}'s finished report, archived before the NEXT task's
spawn (a wave's combined report: `task-T{a}-T{b}`). A no-op when no report
exists.

**One report for the review.** Tasks dispatched one after another each
write `coding-report.md` fresh, so after the last task it holds that task
alone — while the panel, `deviations_list`, the delivery brief and the
knowledge offer all read `coding-report.md`. After the LAST task's exit
gate is green (and, under `step`, its checkpoint is confirmed), before the
panel is spawned:

```bash
. espalier/hooks/drift-helpers.sh && report_combine "espalier/changes/$TYPE/$SLUG"
```

It rebuilds `coding-report.md` as every `coding-log/NN-task-T….md` in order
followed by the last task's report — the shape a parallel wave's
concatenated parts already have — and leaves the archives in place. It
prints nothing for a single task or on a second call. The panel is never
spawned on a multi-task change before this has run.

**`test-mode` (read once at Stage 3 entry — word-key pattern, NOT the round
caps' integer grep):**

```bash
TEST_MODE=$(grep '^test-mode:' espalier/.espalier-config 2>/dev/null | awk '{print $(2)}')
if [ -z "$TEST_MODE" ]; then
  LEG=$(grep '^speculative-tests:' espalier/.espalier-config 2>/dev/null | awk '{print $(2)}')
  [ "$LEG" = "off" ] && TEST_MODE=serial || TEST_MODE=folded
fi
case "$TEST_MODE" in folded|serial) ;; *) echo "WARN: unknown test-mode '$TEST_MODE' — using folded" >&2; TEST_MODE=folded ;; esac
```

`folded` (default): tests ride the Stage 3 coder and the panel reviews
code+tests together. `serial`: tests are written AFTER the final panel
PASS and reviewed at Stage 6 — the pre-v0.22 flow, kept as the
conservative fallback. The legacy `speculative-tests` key maps through the
table above; `.espalier-config` is user-owned and never auto-rewritten.
