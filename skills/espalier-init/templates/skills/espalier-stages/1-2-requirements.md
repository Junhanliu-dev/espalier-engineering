# /espalier — Stage 1–2 procedure

> Loaded by the espalier SKILL's Stage Execution Protocol when Stage 1–2
> starts (requirements written and grilled; requirements reviewed). The router holds pre-flight, resumption, the state file,
> rollback, human checkpoints, and completion; `espalier/pipeline.md` is the
> contract. Verbatim procedure — read once, at stage entry.

### Stage 1 and Stage 2 — loads

**Knowledge recall — first, before the requirement is drafted.** What past
changes learned is in `espalier/knowledge/`; read only what this request
touches:

```bash
. espalier/hooks/drift-helpers.sh
printf '%s\n' "{the requirement text}" | knowledge_match     # one line per entry whose keywords occur in the request
knowledge_external                                            # `none`, or the project's own knowledge tool
```

Read each matched entry (`espalier/knowledge/{file}.md`). When
`knowledge_external` is not `none`, also query that tool, read-only, with
the request's key terms — `mcp:<server>` through that server's search
tool, `skill:<name>` by invoking the skill, `dir:<path>` by grepping the
directory — and skip it silently when the tool is not available in this
session. Everything recalled is a LEAD, not a fact: verify it against the
current code before it shapes a criterion, exactly as a wiki claim. Record
what survived under `## Known Pitfalls` in `requirements.md` — one line
each, citing `knowledge/{file}.md` (or the external source) and the
`path:line` that confirms it; omit the section when nothing was recalled.
`## Known Pitfalls` is part of the contract set.

Stage 1: read `espalier/skills/espalier-requirements/SKILL.md` (it invokes
`espalier-grill` — unless the triage step already did, in which case the
`grill:` record it printed — also saved as `triage-grill.md` in the
change folder when it asked anything — is written into the requirement
files first and nobody is asked again) and write `requirements.md` — the contract sections; the
grill's Q&A goes to `requirements-notes.md` — then `tasks.md`, the plan
(espalier-requirements → Task Decomposition: dependency order, real paths,
signatures, a done condition per task). Stage 2: review both per
`espalier/skills/espalier-review/SKILL.md` (a heading outside the contract
set is a P2 → `requirements-notes.md`; in `tasks.md`, a task with no
`Done when:`, a path that does not exist and is not marked `(new)`, an
`After:` cycle, or an acceptance criterion no task serves is a P1). Then
the gate below. Everything the
grill reads lands in THIS context — the gate's session-boundary preference
(step 3d) is what releases it.

### Requirements Approval Gate (BLOCKING — before Stage 3 Coding)

MANDATORY. Must NOT be skipped on a PASS. Stages 1 (requirements written +
grilled) and 2 (requirements review) finish WITHOUT writing any code. Do NOT
chain Stage 1 → 2 → 3 automatically — that is the bug this gate closes. After
Stage 2's gate passes (no P0/P1 reqs findings), HALT and get explicit user
sign-off on `requirements.md` before Stage 3.

1. Present a concise summary of the final `requirements.md` — in THIS order,
   the decisions most likely to change first, so the human's attention lands
   where an edit is cheapest:
   - the decisions the code will freeze: the data-model, interface, and
     user-facing lines of `## Technical Considerations`, and every
     `## Open Questions` entry with its conservative default — the human
     ratifies each default here (a rejected default is an **Edit**; an
     `approach:` entry is the grill saying talking could not settle it —
     offer `/espalier-map` in the same breath);
   - the one-line goal and the acceptance criteria;
   - scope in / out, `## References` when present, `## Known Pitfalls`
     when knowledge was recalled, and what the grill resolved;
   - the plan — `tasks.md`, one line per task: its id, what it delivers,
     what it comes after, its file count and its done condition. The human
     approves the order of work together with the requirement.

1a. **Section by section (the default).** When
   `. espalier/hooks/drift-helpers.sh && stage_opt section-approval` prints
   `on` — `section-approval: on` in `espalier/.espalier-config`, written on
   at install; edit the line to `off` to get step 1's one summary instead —
   and the run is interactive, a walk REPLACES step 1's summary. Show each
   section of the final, reviewed `requirements.md` in full text (the
   section as written, not a summary of it), one section per turn, and wait
   for the human on each before showing the next. The document's own order;
   a section that is absent is skipped:

   1. Requirement Summary
   2. Acceptance Criteria
   3. Scope Definition, with `## References` when present
   4. Technical Considerations, with `## Open Questions` (every entry with
      its conservative default — "Looks right" here ratifies each default
      shown), `## Convention Notes`, `## Known Pitfalls` and
      `## Retired Surface` when present
   5. The plan — `tasks.md`, every task block in full

   After each section ask with `AskUserQuestion`:

   ```
   Section {k} of {n} — {name}.
     1. Looks right       — show the next section.
     2. Change something  — tell me what; I revise this section and show
                            it again.
     3. Show the rest at once — the remaining sections in one message, no
                            more stops.
     4. Abort             — stop here (Status: ABORTED).
   ```

   - **Change something** → revise the section in `requirements.md` /
     `tasks.md`, show it again and re-ask. A change that moves another
     section (a changed criterion changes its tasks; a scope cut removes a
     criterion) is said in the same message, and a section the human
     already confirmed is shown again when — and only when — the change
     altered it.
   - **Show the rest at once** → print the remaining sections in full,
     then go on; nothing is skipped, only the stops.
   - When the walk ends and any section was changed, re-run the Stage 2
     review on the changed text before step 2. A P0/P1 it raises is fixed
     and the section it touched is shown again.

   Then go to step 2 with a three-line recap (the goal, the number of
   criteria and tasks, which sections were changed) — never step 1's
   summary on top of the walk. Record
   `- Section-Approval: {n} shown, {c} changed` in pipeline-state.md
   (append `, rest shown at once from {k}` when option 3 was taken). The
   walk approves nothing by itself: step 2's question is still the
   approval, and it is still asked. `off`, a missing key, or an unattended
   run → step 1 as written and no line. `--simple` keeps step 1's summary
   and its one question (`stages/simple.md`). A session that ends mid-walk
   starts the walk again on resume.
2. In the SAME turn as this prompt, write the context pack —
   `stages/3-coding.md` → "Stage 3 Entry: Context Pack" holds the format
   (read that section now; paths and facts only, approval-independent). Then
   ask with `AskUserQuestion`:

   ```
   Requirements are written and reviewed. Nothing has been coded yet.
   Approve to start Stage 3 (Coding)?

   Options (tasks.md has two or more tasks):
     1. Approve, step by step — one task at a time; after each one I show
                  what it built and the evidence, and wait for you.
     2. Approve, run the whole plan — every task runs without a stop; you
                  see the result after the review.
     3. Edit    — tell me what to change (the requirement or the task plan);
                  I revise requirements.md / tasks.md and re-ask.
     4. Abort   — stop here; leave requirements.md as a draft (Status: ABORTED).
   ```

   With one task (or no `tasks.md`) there is nothing to step through:
   offer `Approve — proceed to coding` / `Edit` / `Abort`. Record the
   choice as `- Task-Pace: step | all` in pipeline-state.md (one task, an
   unattended run, or a missing line → `all`). Stage 3 reads it
   (`stages/3-coding.md` → Task pace). Both Approve options are the same
   approval of the same text; they differ only in how often the human is
   asked again.

3. In the SAME `AskUserQuestion` call, add a second question collecting the
   Stage 7 push authorization — so a run whose gates all pass later doesn't
   stall waiting for a human who has walked away:

   ```
   When Stage 7 (push) is reached and every gate passes, push to:
     1. {code branch} → {canonical remote}   (pre-authorize; the espalier
        branch goes with it and two pull requests are opened)
     2. A different remote — name it
     3. Ask me again at Stage 7
   ```

   `{canonical remote}` is `canonical-remote:` in
   `espalier/.espalier-config`, else `origin` — the one remote
   `espalier-pr.sh` pushes to. Option 2 is recorded as named; Stage 7 stops
   and says so instead of pushing anywhere else
   (`stages/7-10-delivery.md` step 4).

   Record the choice as `- Push-Target: {branch → remote | ASK}` in
   pipeline-state.md. Stage 7 then pushes a pre-authorized target without
   re-prompting — the programmatic gates (clean tree, branch convention,
   pre-push hook, certificate) still apply in full; only the redundant wait
   is removed. `ASK` or a missing line → prompt at Stage 7 as before. This
   pre-authorization NEVER extends to Stage 10 — delivery acceptance stays a
   human act.

3b. If Stage 0 recorded a `deferred-to-approval-gate` pre-flight summary,
   add a THIRD question to the SAME `AskUserQuestion` call:

   ```
   Pre-flight noted: {N} stale doc(s) ({tiers}), {M} convention promotion
   candidate(s), doctor {due|not due}.
     1. Handle after this change (default — gardener rota covers it)
     2. Pause & handle now — run /espalier-prune + convention decisions,
        then continue to Stage 3
     3. Ignore this run
   ```

   "Pause & handle now" runs the SAME mechanics as the Stage 0 prompt's
   "Handle now" (Convention Promotion's race guard, per-key status flip,
   isolated `docs:` commit) — relocated, not altered, and still before any
   code is written.

3c. ONLY when deploy verification is switched on
   (`. espalier/hooks/drift-helpers.sh && stage_opt deploy-verify` prints
   `on` — `deploy-verify: on` in `espalier/.espalier-config`; off or absent
   is the default and Stage 9 then records a clean SKIPPED row) AND the
   discovered `## Deploy & Verification` section of
   `espalier/rules/development-process.md` is configured (it does NOT read
   "No deploy configuration discovered"), add a deploy question to the same
   call:

   ```
   When Stage 9 (deploy verify) is reached, deploy with the
   discovered command to:
     1. {discovered target/environment}   (pre-authorize)
     2. Somewhere else — specify
     3. Ask me again at Stage 9
   ```

   Record `- Deploy-Target: {target | ASK}` in pipeline-state.md. Stage 9
   honors it (see pipeline.md Stage 9): a pre-authorized target deploys and
   health-checks without re-prompting; `ASK`/missing prompts at Stage 9. The
   health-check gate, its rollback path, and the Stage 10 human acceptance
   are untouched; it NEVER extends to Stage 10.

3d. In the SAME `AskUserQuestion` call — when it still has a slot (the
   tool takes four questions; with 3b AND 3c both present, ask this one
   right after) — collect the session-boundary preference, first option
   default:

   ```
   Session boundaries — state is on disk at each; nothing depends on this:
     1. Continue here at both (default)
     2. Stop after approval — a fresh session runs from Stage 3
     3. Stop after the Stage 4 PASS — a fresh session runs from Stage 5
     4. Stop at both
   (Everything Stage 1 read into this context — code, docs, the grill's
   answers — stays resident on "continue"; a fresh session starts from
   requirements.md, the context pack, and the stage's procedure. The
   `Continue in a fresh session` path of v0.25, chosen once, here.)
   ```

   Record it as `- Session-Boundary: none | after-2 | after-4 | both` in
   pipeline-state.md. Skip the question on an unattended run
   (`interactivity_mode` returns `unattended`) exactly as the Completion's
   BUILT offer is skipped — no line, every boundary continues.

4. Advance to Stage 3 ONLY on **Approve** (either pace). On **Edit**, revise `requirements.md`
   and `tasks.md` per the feedback (a changed criterion changes its tasks),
   re-run the Stage 2 gate, and re-present this gate. On
   **Abort**, write Status: ABORTED to pipeline-state.md and stop.

5. **Stage boundary (read, never asked).** After **Approve** — the
   `| 2 | PASSED |` row, `- Push-Target:`, `- Session-Boundary:`, and the
   context pack are on disk — read the preference: `after-2` or `both` →
   write `- Current Stage: 3` (Session Resumption resumes by this line),
   print `run /clear, then /espalier with no argument: Session Resumption
   picks this change up at Stage 3 from pipeline-state.md`, and stop. Any
   other value or a missing line → continue here. Nothing forces the reset;
   Session Resumption is unchanged.

**Non-interactive exception:** auto-approve ONLY when the run is EXPLICITLY
unattended — `interactivity_mode` (in `drift-helpers.sh`) returns `unattended`,
i.e. one of `CI` / `ESPALIER_UNATTENDED` / `ESPALIER_LOOP` / `ESPALIER_HEADLESS`
is set. Do NOT key this off a bash TTY test: stdin has no TTY inside Claude Code
even when the user is present, so a TTY check would silently auto-approve every
interactive run — defeating the gate. If you (the orchestrator) can call
`AskUserQuestion`, you ARE interactive and MUST prompt. Only on a genuinely
headless run, record `requirements auto-approved (non-interactive)` in the Stage
History and proceed.

Record the outcome in pipeline-state.md Stage History (e.g.
`| 2 | PASSED | … | Requirements approved by user |`).
