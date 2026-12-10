---
name: espalier
description: Execute the Espalier development pipeline for a requirement
---

# Espalier Pipeline Runner

## When to Use
- "Implement this requirement using Espalier"
- "Run the full pipeline for this feature"
- "/espalier <requirement description>"

## Instructions

You are the pipeline orchestrator. For the given requirement, drive it through
all 10 stages defined in `espalier/pipeline.md`.

### Install discovery (first step of every invocation)

`espalier/` may be a real directory (inside mode) or a gitignored symlink into
`<parent>/espalier-main/<basename>/espalier` (outside mode, v0.30 — nothing
espalier-related is tracked by this repo; see `/espalier-init --outside` and
`/espalier-repot`). Every `espalier/...` path below works in both modes. When
the symlink is missing (a `git clean -fdx`, a fresh clone on the same machine),
re-create it from the sibling root before anything else — or stop:

```bash
if [ ! -e espalier ]; then
  R="$(git rev-parse --show-toplevel)"
  # The local git config remembers a non-default root (--outside=<dir> /
  # --outside-name); the default sibling is the fallback.
  M="$(git config --local --get espalier.outside-root 2>/dev/null)"
  [ -n "$M" ] && [ -f "$M/.espalier-origin" ] || M="$(dirname "$R")/espalier-main/$(basename "$R")"
  if [ -f "$M/.espalier-origin" ] && [ "$(head -1 "$M/.espalier-origin")" = "$R" ] && [ -d "$M/espalier" ]; then
    [ -L espalier ] && rm -f espalier                      # a dangling link
    ln -s "$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$M/espalier" "$R")" espalier
    bash espalier/hooks/espalier-outside.sh discover "$R"   # rewrites the .git/info/exclude block + the remembered root
    echo "relinked the outside install at $M"
  else
    echo "no espalier install — run /espalier-init first"
    # STOP HERE. Nothing below can run without the tree.
  fi
fi
```

A found install prints `inside <path>`, `outside <root>` or `relinked <root>`
via `espalier/hooks/espalier-outside.sh discover`; `exit 4` is "no install".

### Before Starting

1. Read `espalier/pipeline.md` for stage definitions
2. Check for existing state per Session Resumption (below): a tail-matching
   `IN_PROGRESS` change is resumed; otherwise start from Stage 1 — an
   unrelated in-flight change is surfaced, never silently resumed
3. **Simple mode** (`SIMPLE_MODE=yes` after Flag Parsing — `--full` clears it): read
   `espalier/skills/espalier/stages/simple.md` NOW — before Stage 0 — run
   its pre-checks (unattended → refuse; dirty tree outside `espalier/` →
   refuse; dirty `espalier/` → one line), and keep it resident for the run:
   it overrides the stage files where it says so (the folder is
   `espalier/.simple/{slug}/`, Stage 0 pre-flight does not run, the gate
   asks one question, the coder never runs git, Stage 4 is the reviewer
   alone, Stages 7–10 are its Final Gate). Everything it does not mention
   runs as written.
4. **Triage** (no lane flag — none of `--quick`, `--simple`, `--full`):
   read `espalier/skills/espalier/stages/triage.md` NOW — before Stage 0. It
   GRILLS the requirement first (the `espalier-grill` questions, asked once
   here whichever lane follows; `--no-grill` skips them), then picks the
   lane for the requirement as grilled, by REACH (at most 3 source files in
   one layer, no data-model or public-interface change, nothing on a risk
   axis, no change to what a wiki critical path does, nothing the grill
   left open → quick; anything else, or any doubt → full), prints one
   `triage:` line and proceeds without a lane question. It does not run on a resumed run, an unattended run,
   a FILED-skeleton adoption, or with `triage:` off in
   `espalier/.espalier-config` — all of those are full.
5. **Quick lane** (triage said `quick`, or `QUICK_MODE=yes` after Flag Parsing — `--full` and `--simple` clear it): read
   `espalier/skills/espalier/stages/quick.md` NOW and keep it resident. The
   folder is the ordinary `espalier/changes/{type}/{slug}/` with
   `- Mode: quick`; Stage 1 is a brief you write from the triage step's
   grill record (`--quick`: no grill ran), Stage 2 and the
   approval gate do not run, Stage 4 is the reviewer alone, Stages 5 / 6 are
   SKIPPED rows, and Stages 7–10 run as written — the change is recorded,
   the wiki swept, both pull requests opened. A diff that outgrew the lane,
   or a `[quick-escalate]` review finding, escalates to the full pipeline
   with the human's consent.

### Flag Parsing

The invocation may carry flags BEFORE the requirement. Scan tokens from the start:
while a token looks like `--flag`, consume it; stop at the first token that does
not — everything from there on is the requirement text (so a `--word` inside the
requirement itself is never mistaken for a flag).

| Flag | Effect |
|------|--------|
| `--no-grill` | Set `GRILL_DISABLED=yes` — the requirement grill is skipped, in the triage step and at Stage 1. |
| `--resume` | Recognized no-op. Resumption is already automatic (see Session Resumption); accept and drop the token. |
| `--simple` | Set `SIMPLE_MODE=yes` — the human-review lane: grill → spec → approval → code → review → tests, then STOP with the code uncommitted for a human to commit by hand. Records live in `espalier/.simple/{slug}/` (gitignored) and Approve deletes them; no pre-flight, no security auditor, no commit, no push, no PR, no write under `espalier/` beyond that folder. Composes with `--no-grill`. Procedure: `stages/simple.md`. |
| `--full` | Set `FULL_MODE=yes` — the full pipeline, no triage. Wins over `--quick` and `--simple` when given together: clear `QUICK_MODE` and `SIMPLE_MODE` (they are no longer `yes` anywhere below — Before Starting steps 3 and 5 do not run) and warn once per dropped flag (`--quick ignored: --full given` / `--simple ignored: --full given`). |
| `--quick` | Set `QUICK_MODE=yes` — the quick lane without triage (`stages/quick.md`): no grill, no spec review, no approval gate, no security auditor; reviewed once, recorded in `espalier/changes/`, delivered as two pull requests. With `--simple` too, `--simple` wins (it is the more conservative lane): clear `QUICK_MODE` and warn `--quick ignored: --simple given`. |

An unrecognized leading `--token` is NOT absorbed into the requirement — warn the
user (`unrecognized flag: --token; ignoring`) and drop it.

### Stage 0 Pre-Flight (drift + conventions + doctor)

Run this BEFORE Stage 1. Source the drift helpers:

```bash
. espalier/hooks/drift-helpers.sh
```

Gather all three signals BEFORE prompting:
1. **STALE** — `stale_files()` lists flagged files; `tier_counts()` buckets them
   into fresh / aging / stale / critical / expired. Beside it, information
   only: `contract_drift_lines` summed over `espalier/rules/*.md` (awk, no
   scout) — when the total N is above 0 the pre-flight line gains
   ` · drift=N` (lines carrying a SHA, date, PR number, shell command, or
   history phrase — the rules Writing Contract; `/espalier-doctor` reports
   them per file, `/espalier-prune` refreshes under its Removed-rules
   ledger). Never a prompt on its own.
2. **CONV** — `conv_fold` (in `drift-helpers.sh`) folds the legacy
   `espalier/.conventions.tsv` AND any `espalier/conventions/*.tsv` per-key
   files into `key<TAB>diverges_count<TAB>status` lines; every key with status
   `diverges` and `diverges_count` >= 3 is a promotion candidate. Do not parse
   the files yourself — the helper owns width tolerance, cross-source
   observation dedupe, and status precedence.
3. **DOCTOR** — `doctor_due()`. Skip if `/espalier-doctor` is not installed.

If all three are empty/false → no prompt, proceed to Stage 1. If only fresh
(<14d) stale docs and no conv/doctor signal → treat as empty.

**Critical/expired stale row present** (`tier_counts` shows critical or
expired > 0) → issue ONE blocking `AskUserQuestion` NOW, default
**"Handle now"** — the drift sidecar is per-clone, so a critical/expired row
here is YOUR OWN flag (the prune escape-hatch case):

```
Pre-flight found:
  - {N} stale doc(s): {tier breakdown}
  - {M} convention(s) over the promotion threshold
  - doctor scan due ({cadence})
Options:
  1. Handle now — run /espalier-prune + review conventions, then resume
  2. Proceed    — continue to Stage 1 with current docs
  3. Abort
```

**Only non-critical signals** → do NOT prompt here (this wait was the cost):
print ONE line (`pre-flight: {N} stale, {M} promotion candidate(s), doctor
{due|not due} — deferred to the approval gate`), append the same summary to
`espalier/.drift-report.md` with a `deferred-to-approval-gate ({ts})` marker
line (the sidecar is never cleared by deferral — the signals re-surface at
the next pre-flight anyway), and continue to Stage 1. The Requirements
Approval Gate carries the maintenance question (its step 3b) — still BEFORE
Stage 3, so a promotion decided there governs this run's coder. The weekly
gardener rota (see /espalier-prune's Multi-Developer Discipline) remains
the default owner of non-critical maintenance either way.

**Unattended runs (never prompt here):** when `interactivity_mode` (in
`drift-helpers.sh`) returns `unattended`, do NOT issue the pre-flight
question. Write the three-signal summary to `espalier/.drift-report.md`,
print ONE line (`pre-flight: {N} stale, {M} promotion candidate(s), doctor
{due|not due} — recorded to espalier/.drift-report.md`), and continue to
Stage 1. Never prune, never promote, never run a doctor scan unattended.

### Convention Promotion

When the Stage 0 pre-flight reports a `pattern_key` with >= 3 deduped
`diverges` observations (from `conv_fold`) and the user picks "Handle now",
fetch the evidence rows with `conv_observations "$PATTERN_KEY"` (folds the
legacy and per-key files, deduped), run the race guard below, and surface
the candidate with `AskUserQuestion`:

```
Convention "{pattern_key}" has diverged in {N} changes:
  {change_slug : location, one per row}
Options:
  1. Promote   — bless the new pattern in the rule file, deprecate the old.
  2. Reject    — the new pattern is wrong; code should conform to the rule.
  3. Exception — sanction it under the rule's "## Exceptions" (a carve-out,
                 not a new default).
  4. Wait      — leave the rows; re-prompt at the next occurrence.
```

- **Promote** — the orchestrator edits the rule file DIRECTLY (not
  `/espalier-prune`: prune re-runs a scout, which re-derives the rule from a
  code base that is now a MIX of old + new and cannot make the decision). Then
  flip those rows' status `diverges` → `promoted`.
- **Reject** — flip those rows → `rejected`. The threshold counts only
  `diverges`, so a rejected pattern stops counting.
- **Exception** — append under the rule's "## Exceptions"; flip rows → `exception`.
- **Wait** — leave rows `diverges`.

Flip a row's status by editing the KEY'S FILE —
`espalier/conventions/k-$(conv_slug "$KEY").tsv` — change the 5th tab field
(`status`) of every matching row IN PLACE. That is safe here: the file is
small, single-concern, and ordinary 3-way merged; a concurrent same-key
decision on another branch surfaces as a visible git conflict in that ~5-line
file, which IS the race detection. **Never write the legacy
`espalier/.conventions.tsv`** — v0.17+ writers treat it as read-only. For a
pre-conversion key whose rows live only in the legacy file, record the
decision as ONE status row appended to the key's file (same columns; use the
deciding change's slug and the rule file as the location) — the legacy rows
stay untouched and `conv_fold`'s precedence rule (a key-file status beats any
legacy status) retires the candidacy. The edit ships with the same
Stage 0 → Stage 7 run (Stage 7's records projection carries
`espalier/conventions/` onto the espalier PR). `coupled_with` candidates are surfaced together — promote/reject
them as a set.

**Branch lane (multi-dev).** Deciding a promotion on your FEATURE BRANCH is
fine — make the rule edit + status flip their own isolated commit
(`docs: promote convention {pattern_key}`), never folded into a feature
commit, so it can be reviewed, cherry-picked, or reverted independently.
CODEOWNERS routes the rules-touching PR to the rule owner at merge either way
(advisory until "Require review from Code Owners" branch protection is on).

**Race guard (courtesy pre-check — run before the promotion prompt).** A
teammate may have already decided this key on the canonical branch:

```bash
. espalier/hooks/drift-helpers.sh   # for conv_slug
R=$(grep '^canonical-remote:' espalier/.espalier-config | awk '{print $(2)}')
B=$(grep '^canonical-branch:' espalier/.espalier-config | awk '{print $(2)}')
if git fetch --quiet "$R" "$B" 2>/dev/null; then
  DECIDED=no
  # Per-key file first — a single-file read via the same conv_slug the
  # writer uses; the legacy scan is only the pre-conversion fallback.
  git show "FETCH_HEAD:espalier/conventions/k-$(conv_slug "$KEY").tsv" 2>/dev/null \
    | awk -F'\t' -v k="$KEY" '(NF==5||NF==6) && $(3)==k && $(5)!="diverges" {found=1} END{exit !found}' \
    && DECIDED=yes
  if [ "$DECIDED" = no ]; then
    git show "FETCH_HEAD:espalier/.conventions.tsv" 2>/dev/null \
      | awk -F'\t' -v k="$KEY" '(NF==5||NF==6) && $(3)==k && $(5)!="diverges" {found=1} END{exit !found}' \
      && DECIDED=yes
  fi
  [ "$DECIDED" = yes ] && SKIP_PROMPT=yes   # surface the existing canon decision instead of prompting
else
  echo "WARN: cannot fetch $R/$B — race guard skipped"   # do NOT read a stale tracking ref
fi
```

(FETCH_HEAD, not `$R/$B` — a source-only fetch doesn't update the tracking
ref, and a fetch failure must SKIP the check rather than consult stale state.
The width guard keeps a malformed row from vacuously satisfying
`$(5)!="diverges"`.) The guard is a courtesy — the git conflict described
above remains the structural race detection.

### Session Resumption

On every invocation, check:
```
find espalier/changes -mindepth 3 -maxdepth 3 -name pipeline-state.md
find espalier/.simple  -mindepth 2 -maxdepth 2 -name pipeline-state.md 2>/dev/null
```

(The second line finds simple-mode runs — `stages/simple.md`; their state
files carry `- Mode: simple`. A simple run resumes only under `--simple`,
and `--simple` resumes only simple runs: the two never adopt each other's
folders. A quick run — `- Mode: quick` — is an ordinary change folder and
resumes like one, `stages/quick.md` re-read at resume.)

Resumption is scoped to THIS invocation's requirement — never hijack an
unrelated in-flight change into the new request:

1. Derive the invocation's `{kebab}` (State File Format below) and compare it
   against each state file's folder tail — the part after the `YYYY-MM-DD-`
   prefix — the same tail match the fix lane's collision check uses.
2. Resume is status-driven, not stage-driven: Resume any change whose
   `- Status:` is `IN_PROGRESS`, at whatever stage its `Current Stage:`
   records — including a crash mid-Stage-7/8/9/10. Statuses `COMPLETE`,
   `ABORTED`, `ABORTED_LATE`, `ESCALATED`, `ESCALATED_LATE` are terminal —
   never resumed. One exception, interactive runs only: a tail-matching
   `ESCALATED` change is never picked up silently and never started over
   in a second folder — show its last `ESCALATED` row and ask the
   Escalation question again (Escalation step 3, below). Its option 1
   writes the `EXTENDED` row, sets `- Status: IN_PROGRESS`, appends the
   `RESUMED` row and continues at the recorded `Current Stage:`; any other
   answer leaves the change as that option says and stops. An unattended
   run never asks and never resumes it. `PARTIAL_FIX` keeps its existing prompt ('Resume / extend'
   offer — see the fix lane's collision table). `FILED` skeletons are not
   resumed here; they are adopted by the FILED-skeleton scan (step 5 below).
   On a tail-matching `IN_PROGRESS` state file: read stage + history, announce
   "Resuming {requirement} from Stage {N}", append
   `| {N} | RESUMED | {ts} | fresh session |` to Stage History (the row that
   closes the gap — `espalier-stats.sh` books the time before it as human
   wait, never agent work), and continue from that stage (do NOT restart
   from 1).
3. Non-matching in-flight state files do NOT block a new requirement. Start
   the new change normally and surface ONE line: "Note: {N} other in-flight
   change(s): {slugs} — resume each with /espalier <its requirement>."
4. Invoked with no requirement text at all (bare `/espalier`, or `--resume`
   alone) → resume the single in-flight change; if several are in flight,
   list them and ask which one via `AskUserQuestion`.
5. Before creating a new folder, also scan
   `espalier/changes/feat/*/pipeline-state.md` AND
   `espalier/changes/refactor/*/pipeline-state.md` for `Status: FILED`
   skeletons (root-cause feats filed by a fix lane's PARTIAL_FIX exit,
   slices filed by a cleared `/espalier-map` handoff — a retirement map's
   slices carry `simplify_from` as well — or cuts filed by
   `/espalier-simplify` under `refactor/`); if the new requirement's kebab
   tail OR its text mentions the skeleton's slug stem, ADOPT the skeleton
   folder instead of creating a new one (set its `- Status: IN_PROGRESS` and
   start from Stage 1 with its inherited `caused_by` /
   `filed_from_partial_fix` / `charted_from` + `tickets` / `simplify_from` +
   `survey_commit` frontmatter). A map-filed skeleton's requirements.md
   arrives part-grilled — its decided criteria carry ticket citations;
   Stage 1's grill covers only what the slice adds. A simplify-filed
   skeleton arrives with its proof record and `## Retired Surface` list —
   the grill covers only what the record leaves open (accepting the stated
   consequence IS the product question; expect it to be asked).
   **Digest fold (adoption-time):** when the adopted skeleton's frontmatter
   names `charted_from: maps/{map-slug}` and
   `espalier/maps/{map-slug}/findings/` contains files, append to the
   adopted requirements.md a section titled
   `## Known failure patterns (from sibling slices)`
   holding the newest 12 P0/P1 finding lines (filename
   date order, newest files first; skip if the section already exists).
   Facts, never instructions: reviewers treat these as known hot spots —
   MORE scrutiny on those axes, never less; no check is ever skipped
   because of a digest line.

### Stage Execution Protocol

For each stage:
1. **Announce:** "## Stage N: {name}"
2. **Update state:** Write current stage to pipeline-state.md. Stage History
   timestamps use `date -u +%Y-%m-%dT%H:%M:%SZ` (full seconds — the stats
   duration report floors minute-only legacy rows). Bookkeeping steps with no
   agent in flight may batch into one bash invocation (state write + record
   append + context read) — same file effects, fewer round-trips.
3. **Load context:** read this stage's PROCEDURE file now — it is the most
   recent thing in your context when the stage starts — then the skill /
   agent file `espalier/pipeline.md` names for the stage:

   | Stage | Procedure: read `espalier/skills/espalier/stages/{file}` now, then run it |
   |-------|------------------------------------------------------------------------|
   | 1–2 | `stages/1-2-requirements.md` — knowledge recall (`knowledge_match`, `knowledge_external`), Stage 1/2 loads incl. the task plan (`tasks.md`), the Requirements Approval Gate (BLOCKING) with the push / deploy pre-authorization and the session-boundary preference |
   | 3 | `stages/3-coding.md` — Stage 3 Entry: Context Pack, dispatch of `tasks.md` in dependency order (parallel within a wave), the coder spawn, the Stage 3 exit gate (the `- HANDOFF: true` sentinel → archive → `exit_gate` → continuation; the `- BLOCKED-ON-REQUIREMENT:` sentinel → the human resolves the criterion, `open_question_append`, continuation with `RESOLUTION:`), the `test-mode` read |
   | 4 | `stages/4-panel.md` — the two-agent panel prompts and procedure (round ≥ 2 prompts carry `CHANGED SINCE LAST REVIEW:`; gate read: Advance ONLY when EVERY record's last sentinel is PASS/PASS_WITH_FIXES with p0=0 p1=0), the `FIX ROUND {n}:` re-spawn, the PASS write + certificate (`certificate_write`) + the deviations surfaced (`deviations_list`) + the boundary read, post-review drift (`drift_index`) and convention index |
   | 5–6 | `stages/5-6-contract.md` — Stage 5/6 (folded): contract coverage first (`contract_gaps` — a coder only for the gaps) and the delta review / test writing and test review (serial), the certificate, crash recovery |
   | 7–10 | `stages/7-10-delivery.md` — the full suite before anything is pushed (`full_gate` — build, typecheck, lint, every test), the code PR / espalier PR split (`espalier-pr.sh`), the doc sweep (`WIKI SWEEP:`), commit recording (`record_commits`), the PARTIAL_FIX reverse-link, the opt-in read for Stages 8 and 9 (`stage_opt ci-verify` / `deploy-verify` — off by default, a SKIPPED row each), the Stage 8.5 doc-drift check (`stage85_drift`), the Stage 10 delivery brief (`delivery_brief`), the knowledge offer (`knowledge_candidates` → `knowledge_add`) and quiz offer |
   | triage | `stages/triage.md` — read at Before Starting step 4 on a plain invocation: the reach estimate and the one `triage:` line |
   | quick | `stages/quick.md` — read at Before Starting step 5 and kept resident: the brief in place of the grill, no Stage 2 or approval gate, the reach check after Stage 3, the reviewer-only Stage 4 (`QUICK MODE:`), SKIPPED rows for 5 / 6, escalation to the full pipeline; Stages 7–10 as `7-10-delivery.md` writes them |
   | `--simple` | `stages/simple.md` — read at Before Starting step 3 and kept resident; its path rule rewrites every `espalier/changes/{type}/{slug}` above to `espalier/.simple/{slug}`, and its Final Gate replaces 7–10 (no `7-10-delivery.md` read on a simple run) |

   This file ROUTES; the stage files carry the procedure verbatim and
   `espalier/pipeline.md` is the contract (trigger / load / gate / output /
   limit per stage). A maprun worker (stages 1–6) never loads
   `7-10-delivery.md`. Re-read a stage file only when the stage starts —
   never re-Read one already in your context.
4. **Execute:** Perform work or delegate to sub-agent
5. **Verify gate:** Check the quality gate
6. **Record:** add the result row to the state file's Stage History with
   `stage_row` — never `>>`: once `## Commits` / `## Pull Requests` exist
   below the table, an appended row lands inside one of them.
   ```bash
   . espalier/hooks/drift-helpers.sh && stage_row "$TYPE" "$SLUG" {N} {STATUS} "{notes}"
   ```
7. **Decision:**
   - PASS → advance to next stage (EXCEPT the Stage 2 → Stage 3 transition: the
     **Requirements Approval Gate** (`stages/1-2-requirements.md`) must pass
     first — a Stage 2 PASS alone does NOT authorize coding)
   - FAIL → follow rollback path
   - HUMAN → pause and ask user (use AskUserQuestion tool)

**Sequencing (HARD RULE, both modes):** never issue a bash that writes
coding-report.md or review-record.md in the same message as an agent spawn
that reads or writes that file. Bookkeeping bash runs with zero agents in
flight; every spawn above is alone in its message.

### State File Format

Parse `{type}` from the requirement prefix: `feat:` → `feat`, `fix:` →
`fix`, `refactor:` → `refactor`, `docs:` → `docs`; anything else → `feat`
(default).

`fix:` on the FULL pipeline is for large fixes — >5 files, multiple layers, or
schema changes (the espalier-fix skill's own "Do NOT use for" list routes those
here). A typical single-bug fix belongs in `/espalier-fix`, which adds Stage 0
causal linking; when a `fix:` requirement looks that small, say so in one line
and suggest the fix lane before proceeding.

The same routing runs upward: a `feat:` that is really an EPIC — several
distinct features bundled, explicit multi-session scope, or a requirement so
foggy Stage 1's grill would blow its `full` tier without converging — belongs
in `/espalier-map` (multi-session planning; it hands back FILED slices this
lane then runs one at a time). Say so in one line and suggest the map lane
before proceeding. The split is session count, not project size: whatever
fits one session stays here.

Then derive `{kebab}` from the remainder of the requirement (kebab-case, max 48
chars, cut at the last hyphen at or before 48 — same truncation rule as the fix
lane, so collision tail-matching agrees across lanes; strip slashes). The
folder name, the branch and both PR titles carry it, so it stays short enough
to read; the full requirement lives in requirements.md. A kebab that WAS cut
also matches an existing folder whose tail is LONGER than 48 characters and
begins with it — only a change started before v0.32.0 (cut at 80) has such a
tail. That match is never resumed silently: ask, ONE `AskUserQuestion`, whether
this is that change (resume it) or a new one.

**Date-prefix the slug** so change folders sort chronologically in a directory
listing:

```bash
DATE="$(date -u +%Y-%m-%d)"   # ISO date, UTC — lexical sort == chronological sort
SLUG="${DATE}-${kebab}"       # e.g. 2026-06-02-add-login-rate-limit
```

`{slug}` = `{YYYY-MM-DD}-{kebab}` everywhere below. The ISO date MUST be a
*prefix* (not a suffix) — only a leading `YYYY-MM-DD` makes lexical sort equal
chronological sort. Session Resumption (above) globs `pipeline-state.md` by path
and reads Status, so the date prefix never breaks resume. Reverse-lookup derives
its slug from the folder basename, so the dated slug flows through unchanged.

A folder the triage step already made for this kebab — it holds
`triage-grill.md` (the saved grill record, `stages/triage.md` → The grill)
and no `pipeline-state.md` — IS this change's folder: keep its `{slug}`,
date included, and create the state file in it.

Create `espalier/changes/{type}/{slug}/pipeline-state.md`:

```markdown
# Pipeline State: {requirement title}

## Status
- Status: IN_PROGRESS
- Current Stage: {N}
- Started: {ISO timestamp}
- Last Updated: {ISO timestamp}
- Total Rollbacks: {count}
- Review Rounds: req={n}/{max-req-rounds}, code={n}/{max-code-rounds}, test={n}/{max-test-rounds}

## Stage History
| Stage | Status | Timestamp | Notes |
|-------|--------|-----------|-------|
| 1 | PASSED | 2025-01-15T10:00 | Requirements accepted |
| 2 | PASSED | 2025-01-15T10:05 | 1 round, no P0s |
| 3 | IN_PROGRESS | 2025-01-15T10:10 | |
```

When instantiating this from `_template`, substitute the Review-Rounds
denominators (`{max-req-rounds}`, `{max-code-rounds}`, `{max-test-rounds}`) from
`espalier/.espalier-config` — same read as the Stage 4 gate:
`grep '^max-code-rounds:' espalier/.espalier-config | grep -oE '[0-9]+'` (fall
back to 3 per key if the file or key is missing) — alongside the `{requirement}`
/ `{timestamp}` substitution. The denominators are the escalation limits as displayed.
`- Status: IN_PROGRESS` is what Session Resumption reads; it becomes
`COMPLETE` / `ABORTED` / `ESCALATED` only where a stage file or the
Escalation section below says so.

**The code branch — in the same bash that creates the state file**, before
`- Base-Ref:` is recorded and before any commit:

```bash
. espalier/hooks/drift-helpers.sh && change_branch "$TYPE" "$SLUG"
```

On the canonical branch it creates and switches to `{type}/{slug}`; on any
other branch (a worktree, a maprun worker, a branch the human made) it stays
put. `espalier-pr.sh` refuses to run on the canonical branch, so a change
that never left it cannot be delivered. Exit 1 means `{type}/{slug}` already
exists and may hold commits: STOP and ask the human (`AskUserQuestion`:
resume that branch / delete it and start over / abort) — never delete or
reuse it unasked. Not on a `--simple` run, which commits nothing.

### Rollback Protocol

When a gate fails:
1. Identify failure type from gate output
2. Look up rollback target in pipeline.md — the stage its rule names. A red
   Stage 7 full suite, a Stage 8 failure and a Stage 10 Request Changes all
   name Stage 3: that is the prescribed path, however many stages back it
   is. A failure no rule names a target for is not rolled back — escalate
   (Escalation, below).
3. Update pipeline-state.md: `- Total Rollbacks:` + 1, and the row
   `stage_row "$TYPE" "$SLUG" {N} ROLLBACK "→ Stage {target}: {failure}"`
4. If total rollbacks > `max-rollbacks` (default 3, read from
   `espalier/.espalier-config` via
   `grep '^max-rollbacks:' espalier/.espalier-config | grep -oE '[0-9]+'`; fall
   back to 3 if unset; plus one per `EXTENDED` row naming `rollbacks`):
   escalate (Escalation, below — counter `rollbacks`), do not re-execute
5. Otherwise: announce rollback target and re-execute from that stage. A
   rollback to Stage 3 is a `FIX ROUND` coder spawn carrying the failure
   (the failing job's log path, or the human's note), then the stages from
   there in order — the review, Stages 5/6, Stage 7 from its step 0.

### Escalation (a limit reached — the one protocol every stage file means)

"Escalate", "the escalation protocol" and "human takeover" in
`espalier/pipeline.md` and in every stage file mean this procedure and
nothing else (the fix lane's late-escalation prompt is its own —
`/espalier-fix`). It is reached when a counter meets its cap, when an agent
twice fails to write its record, or when an agent in this lane returns
`ESCALATION_REQUIRED`.

**The counters and their caps.** Each cap is an existing key of
`espalier/.espalier-config` (default 3 when the file or the key is
missing), plus one for every `EXTENDED` row this run's Stage History holds
for that counter:

| Counter | Counts | Config key | Escalates when |
|---------|--------|------------|----------------|
| `req` | failed Stage 2 review rounds | `max-req-rounds` | count = cap |
| `code` | failed code-review rounds (`ROUND {n} FAIL` rows; in `--simple` also `CHANGES REQUESTED` rows) | `max-code-rounds` | count = cap |
| `test` | failed Stage 6 rounds | `max-test-rounds` | count = cap |
| `gate {target}` | red gates in a row for one coder target (`GATE-RED` rows — `stages/3-coding.md`) | `max-code-rounds` | count = cap |
| `rollbacks` | `- Total Rollbacks:` | `max-rollbacks` | count > cap |

```bash
# the cap of one counter — KEY and CTR from the table (CTR="gate T2" for a gate target)
STATE="espalier/changes/$TYPE/$SLUG/pipeline-state.md"; KEY=max-code-rounds; CTR=code
CAP=$(grep "^$KEY:" espalier/.espalier-config 2>/dev/null | grep -oE '[0-9]+' | head -1); CAP=${CAP:-3}
EXT=$(grep -cE "^\| *[0-9]+ *\| *EXTENDED *\|[^|]*\| *$CTR \+1" "$STATE")
echo "cap: $((CAP + EXT))"
```

**The procedure.**

1. Record it before anything is asked: set `- Status: ESCALATED`, leave
   `- Current Stage:` where it is, and add the row
   `stage_row "$TYPE" "$SLUG" {N} ESCALATED "{counter} {count}/{cap} — {reason: the open findings, or the agent's Escalation Reason block, in one line}"`.
   Nothing is re-spawned, reverted, pushed or closed.
2. **Unattended** (`interactivity_mode` = unattended): no question. Print
   `escalated at Stage {N}: {counter} {count}/{cap} — {reason}; run
   /espalier {requirement} in an interactive session to decide` and end
   the run (a maprun worker reports `ESCALATED`). The default is to stop:
   an unattended run never raises its own limit.
3. **Interactive:** ONE `AskUserQuestion`:

   ```
   Stage {N} stopped at its limit — {counter} {count}/{cap}.
   {the open findings or the failing job, one line each}
     1. One more round — raise this run's limit by one and continue
     2. I take over — stop here; the branch, the code and the records
        stay exactly as they are
     3. Abort — Status: ABORTED; nothing is reverted
   ```

   - **1** → `stage_row "$TYPE" "$SLUG" {N} EXTENDED "{counter} +1, by user"`,
     set `- Status: IN_PROGRESS` (and, for `req` / `code` / `test`, raise
     that denominator on the `- Review Rounds:` line by one), then do the
     step the cap refused — the coder re-spawn, the agent re-spawn, the
     rollback. The limit is raised by ONE: the next failure asks again.
   - **2** → stop. `- Status: ESCALATED` stays; `/espalier {the same
     requirement}` in a later interactive session asks this question
     again (Session Resumption step 2).
   - **3** → `- Status: ABORTED`,
     `stage_row "$TYPE" "$SLUG" {N} ABORTED "by user at escalation"`, stop.

### Human Checkpoints

At stages marked with human checkpoint in pipeline.md:
- Present a concise summary of what was done
- Use AskUserQuestion tool with options: Approve / Request Changes — and,
  at Stage 9 only, Skip (`| 9 | SKIPPED | {ts} | by user |`, advance).
  Stage 10 has no Skip: it is the acceptance, and its two options are the
  ones `pipeline.md` and `stages/7-10-delivery.md` give
- "Request Changes" triggers a rollback with the human's feedback as
  context (Rollback Protocol — at Stage 10 the target is Stage 3: a `FIX
  ROUND` coder carrying the note, the review again, Stages 5/6, Stage 7
  from its step 0 with the new commits going onto the two open pull
  requests, then this checkpoint again)

Where the human decides in a full run, and nowhere else is it decided for
them: the approach and every default (the grill, then the approval gate);
each section of the requirement and the plan, one at a time
(`section-approval: on`, the default — `stages/1-2-requirements.md` step
1a); whether any code is written, and at what pace (`- Task-Pace:`, the gate);
each task's result under `step` pace (`stages/3-coding.md` → Task pace);
anything the plan or a criterion left open (the coder stops, the human
answers — never a guess); the push target; what is worth remembering
(Stage 10's knowledge offer); and acceptance (Stage 10). An unattended run
answers none of these — it takes the recorded default, and the delivery
brief says a human ratified nothing.

Stage boundaries — after Stage 2 approval and after the Stage 4 PASS
(serial mode: after the Stage 6 PASS) — are decided ONCE, at the
Requirements Approval Gate (`stages/1-2-requirements.md` step 3d): one
question, first option default, recorded as `- Session-Boundary: none |
after-2 | after-4 | both`, never asked on an unattended run. Each boundary
then READS the line instead of asking. Nothing depends on the answer: the
state is already on disk and Session Resumption is unchanged; a fresh
session runs the remaining stages with the change's state and the stage's
procedure at the top of its context.

### Completion

**Simple mode** (`- Mode: simple` in the state file): none of this section
runs — the Final Gate of `stages/simple.md` is the completion (Approve
deletes `espalier/.simple/{slug}/`; nothing is projected, pushed, or
opened).

When Stage 10 passes:
- Update pipeline-state.md with final status: COMPLETE
- **Map-charted changes** (requirements.md frontmatter has
  `charted_from: maps/{map-slug}`), BEFORE the bookkeeping projection:
  1. **Findings digest:** if Stage History recorded `ROUND {n} FAIL` rows,
     write their bracketed finding lines (one per line, P-severity prefix
     kept) to
     `espalier/maps/{map-slug}/findings/{YYYY-MM-DD}-{type}-{kebab}.md` —
     this change's own date/type/kebab; skip if the file already exists.
     One writer per file: merge-safe by construction.
  2. Update that map's Spawned Changes row to COMPLETE. If EVERY row is now
     COMPLETE, OFFER (AskUserQuestion — never auto-flip) setting the map's
     `status: CLEARED → BUILT`. On an unattended run, skip the offer and
     leave one line in the summary instead.
- **Simplification changes** (requirements.md frontmatter has
  `simplify_from:`), BEFORE the bookkeeping projection — flag the docs that
  still describe the retired surface (the post-merge detector keys off
  paths, so a doc naming a deleted function by name would otherwise stay
  green): for every identifier under requirements.md `## Retired Surface`,
  `grep -rlwF --` it (whole word; skip entries shorter than 4 characters
  — `id`, `run` — they would flag every doc) across `espalier/wiki/*.md`,
  `espalier/rules/*.md`, and `espalier/skills/espalier-coding/specs/*.md`
  (skip `wiki/simplify-survey.md` and `wiki/security-audit.md` —
  regenerated pages), and for each hit:
  `. espalier/hooks/drift-helpers.sh && mark_stale "<doc>" "$(git rev-parse HEAD)" "simplify: <name> retired in refactor/{slug}"`.
  Surface ONE line — `{N} doc(s) describe retired surface — flagged; refresh
  with /espalier-prune --all-stale (your own flags: prune's feature-branch
  escape hatch applies)` — and, when other `simplify_from` changes have
  completed since this one's `survey_commit`, add `run /espalier-doctor
  --since {survey_commit}`. Notify-only: never edit a doc here.
- **Territory notes** — when the coding report carries `### Deviations` or
  the Stage History a `BLOCKED` row, append the entries to
  `requirements-notes.md` under `## Settled for next time` (create the
  heading when absent; one line each, verbatim from the report): the
  contract's next author reads what the code refused this time. A charted
  change also appends them to its findings digest (above) under a
  `deviations:` line. Notify-only; nothing edits a rule or wiki page —
  a deviation that recurs across changes is a Convention Observation for
  the reviewer who sees it, promoted on the same path as any other.
- Project the espalier bookkeeping onto the espalier PR — never commit it on
  the code branch, whose PR is code only (`push` refuses a code branch
  carrying `espalier/` paths). A charted change names its map dir in the SAME
  call, so the digest + Spawned-Changes update ride with it:
  `espalier/hooks/espalier-pr.sh {type} {slug} close 'chore(espalier): close {slug}'`
  (+ ` espalier/changes/{type}/{slug} espalier/conventions espalier/knowledge espalier/maps/{map-slug}`
  when charted — drop a path that does not exist). With no paths, `close`
  projects the change folder, `espalier/conventions` and `espalier/knowledge`. `close` projects and pushes — everything Stages 8–10 wrote
  (CI and deploy results when those stages ran, the Stage 8.5 table, the brief, `COMPLETE`) reaches
  the espalier PR here and nowhere else — then retires this checkout's copies
  that the pushed branch now holds byte-for-byte. They cannot stay: once the
  espalier PR merges, `git pull` refuses to write over an untracked file even
  when it is identical. A file `close` keeps (it differs from the pushed
  branch) is named in its output; resolve it before the next pull.
  **Read before you close:** the summary below comes from
  `delivery-brief.md` and the round / rollback counts from
  `pipeline-state.md`, and `close` retires both — read them BEFORE this
  call. (Afterwards they are on the espalier branch:
  `git show {type}/{slug}-espalier:espalier/changes/{type}/{slug}/delivery-brief.md`
  — the branch name is in `close`'s output. `espalier-pr.sh … status`
  reads the branch itself when the local file is gone.)
  **Outside mode:** the same `close` call commits the bookkeeping into the
  outside root's local repo and prints `records are in <root> @ <sha>`; there
  is no espalier PR and no local copies to retire. Present the code PR link
  and that line instead of two PR links.
- Summarize from `delivery-brief.md` (written before the Stage 10
  checkpoint — `stages/7-10-delivery.md`): files changed, tests added,
  review findings addressed, deviations ratified
- Report total rounds and rollbacks
- Present both PR links (`espalier-pr.sh {type} {slug} status`) and say both
  are left OPEN: merging is a human act — the code PR first, then the
  espalier PR. The pipeline never merges or closes a PR, including on an
  abort or escalation after Stage 7; closing those is the operator's call.
  In outside mode there is one PR; the espalier row reads
  `local: <root> @ <sha>`.
