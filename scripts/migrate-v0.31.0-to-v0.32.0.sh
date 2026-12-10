#!/bin/bash
# Migrate a v0.31.0 Espalier install to v0.32.0.
#
# v0.32.0 adds the quick lane and lane triage to /espalier, and a task plan
# and a knowledge store to the full pipeline:
#
#   The quick lane (`--quick`, stages/quick.md) is for a small change: no
#   grill, no spec review, no approval gate and no security auditor. The
#   orchestrator writes a brief, the coder makes the change, the reviewer
#   reviews it once, and Stages 7–10 run as written — the change is RECORDED
#   in espalier/changes/ and delivered as the usual two pull requests. A
#   reach check after Stage 3 and a `[quick-escalate]` review finding send a
#   run that outgrew the lane to the full pipeline, with the human's consent.
#
#   Triage (stages/triage.md): a plain `/espalier <requirement>` (no lane
#   flag) picks its lane by REACH before Stage 0 — at most 3 source files in
#   one layer, no data-model or public-interface change, nothing on a risk
#   axis or a wiki critical path, criteria writable without a question →
#   quick; anything else, or any doubt → the full pipeline. One `triage:`
#   line, no question. Unattended runs and FILED-skeleton adoptions are
#   always full. `--full` and `--quick` are new flags; --simple is never
#   triage's pick; /espalier-fix does not triage.
#
#   Triage runs only with `triage: on` in espalier/.espalier-config.
#
#   The task plan (full pipeline): Stage 1 writes tasks.md beside
#   requirements.md — tasks in dependency order, each with its files,
#   signatures and a done condition. The approval gate shows it; Stage 3
#   dispatches it (parallel within a wave, one commit per task).
#
#   Knowledge: espalier/knowledge/ (one file per entry; the index is computed). Stage 1
#   recalls the entries whose keywords occur in the request (knowledge_match)
#   — and the project's own knowledge tool when `knowledge-external:` names
#   one; Stage 10 offers what the run learned and writes only what the human
#   keeps (knowledge_add). The espalier PR carries the store.
#
# THIS MIGRATION LEAVES TRIAGE OFF: after it, a plain /espalier still runs the
# full pipeline exactly as before. Set `triage: on` to let it route small
# changes to the quick lane (the migrate skill asks).
#
#   - Pure-copy refresh (backup-on-diff → <file>.pre-v0.32.bak) — these ship
#     verbatim, so a migrated install ends byte-identical to a fresh one:
#       espalier/pipeline.md                             (the quick lane and triage bullet)
#       espalier/skills/espalier/SKILL.md                the router (steps 4 and 5, --full, --quick, two stage table rows)
#       espalier/skills/espalier/stages/triage.md        NEW — lane selection
#       espalier/skills/espalier/stages/quick.md         NEW — the quick lane
#       espalier/skills/espalier/stages/1-2-requirements.md  (knowledge recall, tasks.md at the gate)
#       espalier/skills/espalier/stages/3-coding.md      (dispatch of tasks.md, Pitfalls)
#       espalier/skills/espalier/stages/7-10-delivery.md (the Stage 10 knowledge offer)
#       espalier/skills/espalier-requirements/SKILL.md   (tasks.md format)
#       espalier/hooks/drift-helpers.sh                  (knowledge_* helpers)
#       espalier/hooks/espalier-pr.sh                    (espalier/knowledge rides the espalier PR)
#       espalier/skills/espalier-fix/SKILL.md, espalier-prune/SKILL.md, espalier-ask/SKILL.md
#                                                        (no positional $N left in a skill body: the
#                                                        harness substitutes a command's arguments
#                                                        for them — awk fields read $(N), shell ${N})
#   - espalier/knowledge/README.md is created when absent (never rewritten).
#   - Procedure fixes found by live runs: `stage_row` (history rows can no
#     longer land inside `## Commits`), `change_branch` (the code branch is
#     created by a named step), `close` is safe to re-run and restores the
#     docs the sweep projected, the delivery brief no longer calls an
#     unanswered gate "ratified". Two in-place edits of files written at init:
#       espalier/hooks/pre-push-gate.sh      the test-count rule also reads
#                                            node --test / TAP "tests N"
#       espalier/changes/_template/pipeline-state.md   gains `- Status: IN_PROGRESS`
#   - espalier/.espalier-config gains `triage: off` and
#     `knowledge-external: none` (append-if-missing; a value already there stays).
#   - The review is two steps: the reviewer checks the diff against the spec
#     (every criterion and every task's Done when, then the diff for anything
#     beyond them) and judges quality only when that passes (`SPEC:` line,
#     stages/4-panel.md). One more in-place edit of a file written at init:
#       espalier/agents/harness-reviewer.md  gains the Spec Compliance Review
#     (two inserts lifted from the template; a customised reviewer is left
#     untouched and recorded in espalier/.migrations-skipped).
#   - espalier/.espalier-config gains `section-approval: on`: the approval
#     gate shows the requirement and the task plan one section at a time and
#     waits on each. ON by default — it adds stops at a gate that already
#     stops and routes nothing differently; edit the line to `off` for the
#     one summary.
#   - In-flight changes are reported, never touched: a run already past the
#     approval gate has no tasks.md and Stage 3 dispatches it as before.
#   Two new validation checks (74 triage, 75 plan-knowledge): totals 65 / 70 / 75.
#
# Usage:
#   bash migrate-v0.31.0-to-v0.32.0.sh [--dry-run] [--yes] [--plugin-dir=<path>]

set -u

DRY_RUN=no
SKIP_PROMPT=no
PLUGIN_DIR="${ESPALIER_PLUGIN_DIR:-}"

for arg in "$@"; do
  case "$arg" in
    --dry-run)       DRY_RUN=yes ;;
    --yes)           SKIP_PROMPT=yes ;;
    --plugin-dir=*)  PLUGIN_DIR="${arg#--plugin-dir=}" ;;
    -h|--help)       sed -n '2,72p' "$0"; exit 0 ;;
    *) echo "ERROR: unknown flag: $arg (use --help)" >&2; exit 2 ;;
  esac
done

log() { echo "[migrate v0.31.0→v0.32.0] $*"; }
die() { echo "[migrate v0.31.0→v0.32.0] ERROR: $*" >&2; exit 1; }

[ -d espalier ] || die "no espalier/ dir — run from the target project root."

# --- Locate plugin templates --------------------------------------------------
if [ -z "$PLUGIN_DIR" ]; then
  _self_root="$(cd "$(dirname "$0")/.." && pwd)"
  [ -d "$_self_root/skills/espalier-init/templates" ] && PLUGIN_DIR="$_self_root"
fi
[ -n "$PLUGIN_DIR" ] || die "cannot locate the plugin. Pass --plugin-dir=<espalier-engineering root>."
TPL="$PLUGIN_DIR/skills/espalier-init/templates"
HTPL="$PLUGIN_DIR/skills/espalier-init/hook-templates"

# --- v0.32.0 markers (also the idempotency check) ---------------------------
# Each names text only the FINAL v0.32.0 shape of its file carries.
PIPE_MARK='stages/quick.md'
ROUTER_MARK='QUICK_MODE=yes'
TRIAGE_MARK='triage: quick —'
QUICK_MARK='[quick-escalate]'
HELP_MARK='`triage`). Only an'
KN_MARK='knowledge_candidates() {'
REQ_MARK='## T1 — '
S12_MARK='knowledge_match'
S3_MARK='PITFALLS: under'
S710_MARK='knowledge_candidates "espalier/changes/$TYPE/$SLUG"'
PR_MARK='espalier/knowledge" ] && set'
ARG_MARK='$(5)!="diverges"'
FIX_ARG_MARK='print $(3)}'
PRUNE_ARG_MARK='print $(2)}'
ASK_ARG_MARK='"${1}" | tr -d'
FLOW_MARK='about the flow, not the file'
ROW_MARK='stage_row() {'
BRANCH_MARK='change_branch() {'
CLOSE_MARK='retired by close'
PACE_MARK='- Task-Pace: step | all'
GAP_MARK='PLAN GAP: the task block'
GRILL_MARK='Deferred write (`reqs_path: pending`)'
TGRILL_MARK='### The grill (first'
SECT_MARK='- Section-Approval:'
PANEL_MARK='SPEC FIRST: run your Spec Compliance Review'
REV_MARK='## Spec Compliance Review (first'
SIMPLE_MARK="with the record's \`SPEC:\` line read first"
WRAP_MARK='PUSH_RE='
SWEEP_MARK='Spec corrections are required patches'
REV_STEP_MARK='2a. Run the **Spec Compliance Review**'
REV_STEP_ANCHOR='3. For each file, check against:'
REV_SEC_ANCHOR='## Deviation Review (every round)'
REV=espalier/agents/harness-reviewer.md
# The auditor is written at init too: one bullet under "Shown, not assumed",
# inserted before the stock line that follows it.
SECAUD=espalier/agents/harness-security.md
SECAUD_MARK='- Which actor may perform which state transition is a policy.'
SECAUD_ANCHOR='- Severity by exploit, not by field name:'
SKIPFILE=espalier/.migrations-skipped
GATE_OLD="  TEST_COUNT=\$(echo \"\$TEST_OUTPUT\" | grep -oE '[0-9]+ (passed|passing|tests|examples|specs)' | grep -oE '[0-9]+' | tail -1)"
GATE_NEW='# node --test / TAP: "tests N"'
GATE_ZERO='# cargo: the LAST test binary'
GATE=espalier/hooks/pre-push-gate.sh
STATE_TPL=espalier/changes/_template/pipeline-state.md
# Pending while any count line lacks its fallback: an older migration splices
# one gate section in from the current template, so a gate can already carry
# the fallback at one of its two sites.
# A count line is `TEST_COUNT=$(… | tail -1)` at any indent — the same test
# the edit below applies, so a re-indented gate is edited once, not reported
# as pending on every run. Each needs two lines after it: the TAP fallback
# and the zero-count correction (a Rust crate's last test binary, the
# doc-tests, reports `0 passed`).
gate_count_pending() {
  [ -f "$GATE" ] || return 1
  local n_old n_new n_zero
  n_old=$(grep -E '^[[:space:]]*TEST_COUNT=' "$GATE" | grep -cF -- "(passed|passing|tests|examples|specs)' | grep -oE '[0-9]+' | tail -1)")
  n_new=$(grep -cF -- "$GATE_NEW" "$GATE")
  n_zero=$(grep -cF -- "$GATE_ZERO" "$GATE")
  [ "$n_old" -gt "$n_new" ] || [ "$n_old" -gt "$n_zero" ]
}
# The gate's review fixes: a Base-Ref git cannot resolve blocks (it used to
# make the certificate match any code), the fallback secret scan names the
# line and no longer blocks ordinary code, the doctor reminder goes to
# stderr. Each is anchored on the exact stock line; pending while any stock
# line is still there, so a gate that was rewritten by hand is left alone.
GATE_A_OLD='doctor_due && echo "Reminder: an /espalier-doctor drift scan is due."'
GATE_B_ANCHOR='if [ -n "$REVIEWED" ] && [ -n "$BASE_REF" ]; then'
GATE_B_MARK='is not a commit in this repo'
GATE_D_OLD='# Fallback: high-signal pattern grep over the ADDED lines of the pushed diff.'
GATE_C_OLD='CURRENT=$(git diff "$BASE_REF" -- . '\'':(exclude)espalier/'\'' | git hash-object --stdin)'
gate_fix_pending() {
  [ -f "$GATE" ] || return 1
  grep -F -- "$GATE_A_OLD" "$GATE" | grep -qvF '>&2' && return 0
  grep -qF -- "$GATE_B_ANCHOR" "$GATE" && ! grep -qF -- "$GATE_B_MARK" "$GATE" && return 0
  grep -qxF 'if [ -n "$BASE_REF" ]; then' "$GATE" && return 0
  grep -qF -- "$GATE_D_OLD" "$GATE" && return 0
  grep -qF -- "$GATE_C_OLD" "$GATE" && return 0
  return 1
}
# The reviewer is written at init (the project's name is in it), so it is not
# a pure copy: its two-step review arrives as two anchored inserts. Pending
# when the file exists, lacks either insert, and no skip is on record.
rev_pending() {
  [ -f "$REV" ] || return 1
  grep -qF -- "$REV_MARK" "$REV" && grep -qF -- "$REV_STEP_MARK" "$REV" && return 1
  grep -qF 'v0.32.0-reviewer-spec-step' "$SKIPFILE" 2>/dev/null && return 1
  return 0
}
secaud_pending() {
  [ -f "$SECAUD" ] || return 1
  grep -qF -- "$SECAUD_MARK" "$SECAUD" && return 1
  grep -qF 'v0.32.0-auditor-transition-policy' "$SKIPFILE" 2>/dev/null && return 1
  return 0
}
# Review-fix refreshes: pure copies the v0.32.0 review fixes touched that no
# marker above covers. One row per file — template (relative to the plugin's
# skills/espalier-init/) | installed path | a string only the fixed file
# carries. A file the install does not hold is skipped (a lane that was never
# installed); one that lacks its marker is refreshed with a backup.
REVIEW_FIXES='hook-templates/maprun.py|espalier/hooks/maprun.py|def log_says_quota
hook-templates/maprun-dispatch.sh|espalier/hooks/maprun-dispatch.sh|one worker per ticket
hook-templates/maprun-merge.sh|espalier/hooks/maprun-merge.sh|not PASSED — nothing merged
hook-templates/maprun-integration.sh|espalier/hooks/maprun-integration.sh|could not set the push block
hook-templates/maprun-verify.sh|espalier/hooks/maprun-verify.sh|does not exist)
hook-templates/maprun-pr.sh|espalier/hooks/maprun-pr.sh|nothing was forced
hook-templates/map-guard.sh|espalier/hooks/map-guard.sh|os.path.samefile
templates/skills/espalier-map.md|espalier/skills/espalier-map/SKILL.md|allow: espalier/changes/feat/
templates/skills/espalier-maprun.md|espalier/skills/espalier-maprun/SKILL.md|After the human resolves an escalation
hook-templates/espalier-pr.sh|espalier/hooks/espalier-pr.sh|esp_catch_up
hook-templates/espalier-outside.sh|espalier/hooks/espalier-outside.sh|is still open — merge or close it
hook-templates/espalier-stats.sh|espalier/hooks/espalier-stats.sh|_state_scan
templates/skills/espalier-fix.md|espalier/skills/espalier-fix/SKILL.md|bash <<'\''STAGE0'\''
templates/skills/espalier-grill.md|espalier/skills/espalier-grill/SKILL.md|An unattended run never reaches this table
templates/skills/espalier-ask.md|espalier/skills/espalier-ask/SKILL.md|project '\''docs(espalier): ask gaps'\''
templates/skills/espalier-prune.md|espalier/skills/espalier-prune/SKILL.md|spawned ONCE per run, never once per file
templates/skills/espalier-doctor.md|espalier/skills/espalier-doctor/SKILL.md|--include=pipeline-state.md
templates/skills/espalier-audit.md|espalier/skills/espalier-audit/SKILL.md|### 6. Record the page
templates/skills/espalier-simplify.md|espalier/skills/espalier-simplify/SKILL.md|Record the page (last step of every run
templates/skills/espalier-repot.md|espalier/skills/espalier-repot/SKILL.md|Do NOT run the move here
templates/scout-prompts.md|espalier/.scout-prompts.md|Running a scout and rendering its output
templates/agents/modes/fix-round.md|espalier/agents/modes/fix-round.md|never appended to the archived one
templates/agents/modes/re-review.md|espalier/agents/modes/re-review.md|security-contract.md
templates/pipeline.md|espalier/pipeline.md|The named targets are followed whatever the distance
templates/skills/espalier.md|espalier/skills/espalier/SKILL.md|### Escalation (a limit reached
templates/skills/espalier-stages/3-coding.md|espalier/skills/espalier/stages/3-coding.md|3 GATE-RED
templates/skills/espalier-stages/4-panel.md|espalier/skills/espalier/stages/4-panel.md|The counter — one rule.
templates/skills/espalier-stages/5-6-contract.md|espalier/skills/espalier/stages/5-6-contract.md|one rule for both files
templates/skills/espalier-stages/7-10-delivery.md|espalier/skills/espalier/stages/7-10-delivery.md|built in a temporary index (no checkout)
templates/skills/espalier-stages/quick.md|espalier/skills/espalier/stages/quick.md|The grill is not repeated.
templates/skills/espalier-stages/simple.md|espalier/skills/espalier/stages/simple.md|A red Final Gate
templates/skills/espalier-stages/triage.md|espalier/skills/espalier/stages/triage.md|Save it before the estimate
templates/skills/espalier-stages/1-2-requirements.md|espalier/skills/espalier/stages/1-2-requirements.md|also saved as `triage-grill.md`
hook-templates/drift-helpers.sh|espalier/hooks/drift-helpers.sh|_sec_insert() {
hook-templates/lookup-helpers.sh|espalier/hooks/lookup-helpers.sh|_LH_ZSH_SH
hook-templates/post-edit-wrapper.sh|espalier/hooks/post-edit-wrapper.sh|check-layer-boundaries.sh "./${ABS#"$ROOT"/}"
hook-templates/drift-detect.sh|espalier/hooks/drift-detect.sh|OLD_TOP=$(dirname "$OLD"
hook-templates/post-merge-backlink.sh|espalier/hooks/post-merge-backlink.sh|ORIG_HEAD..HEAD
hook-templates/parse-drift-blocks.py|espalier/hooks/parse-drift-blocks.py|def clean(v):'
review_fix_rows() { printf '%s\n' "$REVIEW_FIXES" | grep .; }
state_tpl_pending()  { [ -f "$STATE_TPL" ] && grep -q '^## Status' "$STATE_TPL" && ! grep -q '^- Status:' "$STATE_TPL"; }

grep -qF -- "$PIPE_MARK"     "$TPL/pipeline.md" 2>/dev/null \
  && grep -qF -- "$ROUTER_MARK"   "$TPL/skills/espalier.md" 2>/dev/null \
  && grep -qF -- "$TRIAGE_MARK"   "$TPL/skills/espalier-stages/triage.md" 2>/dev/null \
  && grep -qF -- "$QUICK_MARK"    "$TPL/skills/espalier-stages/quick.md" 2>/dev/null \
  && grep -qF -- "$HELP_MARK"     "$HTPL/drift-helpers.sh" 2>/dev/null \
  && grep -qF -- "$KN_MARK"       "$HTPL/drift-helpers.sh" 2>/dev/null \
  && grep -qF -- "$REQ_MARK"      "$TPL/skills/espalier-requirements.md" 2>/dev/null \
  && grep -qF -- "$S12_MARK"      "$TPL/skills/espalier-stages/1-2-requirements.md" 2>/dev/null \
  && grep -qF -- "$S3_MARK"       "$TPL/skills/espalier-stages/3-coding.md" 2>/dev/null \
  && grep -qF -- "$S710_MARK"     "$TPL/skills/espalier-stages/7-10-delivery.md" 2>/dev/null \
  && grep -qF -- "$PR_MARK"       "$HTPL/espalier-pr.sh" 2>/dev/null \
  && grep -qF -- "$ARG_MARK"      "$TPL/skills/espalier.md" 2>/dev/null \
  && grep -qF -- "$FIX_ARG_MARK"  "$TPL/skills/espalier-fix.md" 2>/dev/null \
  && grep -qF -- "$PRUNE_ARG_MARK" "$TPL/skills/espalier-prune.md" 2>/dev/null \
  && grep -qF -- "$ASK_ARG_MARK"  "$TPL/skills/espalier-ask.md" 2>/dev/null \
  && grep -qF -- "$FLOW_MARK"     "$TPL/skills/espalier-stages/triage.md" 2>/dev/null \
  && grep -qF -- "$ROW_MARK"      "$HTPL/drift-helpers.sh" 2>/dev/null \
  && grep -qF -- "$BRANCH_MARK"   "$HTPL/drift-helpers.sh" 2>/dev/null \
  && grep -qF -- "$CLOSE_MARK"    "$HTPL/espalier-pr.sh" 2>/dev/null \
  && grep -qF -- "$PACE_MARK"     "$TPL/skills/espalier-stages/1-2-requirements.md" 2>/dev/null \
  && grep -qF -- "$GAP_MARK"      "$TPL/skills/espalier-stages/3-coding.md" 2>/dev/null \
  && grep -qF -- "$GRILL_MARK"    "$TPL/skills/espalier-grill.md" 2>/dev/null \
  && grep -qF -- "$TGRILL_MARK"   "$TPL/skills/espalier-stages/triage.md" 2>/dev/null \
  && grep -qF -- "$SECT_MARK"     "$TPL/skills/espalier-stages/1-2-requirements.md" 2>/dev/null \
  && grep -qF -- "$PANEL_MARK"    "$TPL/skills/espalier-stages/4-panel.md" 2>/dev/null \
  && grep -qF -- "$REV_MARK"      "$TPL/agents/harness-reviewer.md" 2>/dev/null \
  && grep -qF -- "$REV_STEP_MARK" "$TPL/agents/harness-reviewer.md" 2>/dev/null \
  && grep -qF -- "$WRAP_MARK"     "$HTPL/pre-push-gate-wrapper.sh" 2>/dev/null \
  && grep -qF -- "$SWEEP_MARK"    "$TPL/agents/modes/wiki-sweep.md" 2>/dev/null \
  || die "plugin dir $PLUGIN_DIR is not v0.32.0 (templates lack stages/triage.md / stages/quick.md or the knowledge helpers). Update the plugin first."
RF_BAD=$(review_fix_rows | while IFS='|' read -r rf_tpl rf_dst rf_mark; do
  grep -qF -- "$rf_mark" "$PLUGIN_DIR/skills/espalier-init/$rf_tpl" 2>/dev/null || printf '%s ' "$rf_tpl"
done)
[ -z "$RF_BAD" ] || die "plugin dir $PLUGIN_DIR is not v0.32.0 (review fixes missing from: $RF_BAD). Update the plugin first."
grep -qF -- '- Which actor may perform which state transition is a policy.' "$PLUGIN_DIR/skills/espalier-init/templates/agents/harness-security.md" 2>/dev/null \
  || die "plugin dir $PLUGIN_DIR is not v0.32.0 (its harness-security.md lacks the transition-policy rule). Update the plugin first."

CONFIG=espalier/.espalier-config

OUTSIDE=no
if [ -L espalier ]; then
  _lt="$(readlink espalier)"; case "$_lt" in /*) ;; *) _lt="$PWD/$_lt" ;; esac
  [ -f "$(dirname "$_lt")/.espalier-origin" ] && OUTSIDE=yes
fi
grep -q '^outside-root:' "$CONFIG" 2>/dev/null && OUTSIDE=yes

missing=""
mark() { missing="$missing
  - $1"; }
grep -qF -- "$PIPE_MARK"     espalier/pipeline.md 2>/dev/null                        || mark "pipeline.md (the quick lane and triage bullet)"
grep -qF -- "$ROUTER_MARK"   espalier/skills/espalier/SKILL.md 2>/dev/null           || mark "espalier SKILL (triage and quick-lane steps, --full, --quick)"
grep -qF -- "$TRIAGE_MARK"   espalier/skills/espalier/stages/triage.md 2>/dev/null   || mark "stages/triage.md (new)"
grep -qF -- "$QUICK_MARK"    espalier/skills/espalier/stages/quick.md 2>/dev/null    || mark "stages/quick.md (new)"
grep -qF -- "$HELP_MARK"     espalier/hooks/drift-helpers.sh 2>/dev/null             || mark "drift-helpers.sh (stage_opt comment)"
grep -qF -- "$KN_MARK"       espalier/hooks/drift-helpers.sh 2>/dev/null             || mark "drift-helpers.sh (knowledge helpers)"
grep -qF -- "$REQ_MARK"      espalier/skills/espalier-requirements/SKILL.md 2>/dev/null || mark "espalier-requirements SKILL (tasks.md)"
grep -qF -- "$S12_MARK"      espalier/skills/espalier/stages/1-2-requirements.md 2>/dev/null || mark "stages/1-2-requirements.md (knowledge recall, tasks.md at the gate)"
grep -qF -- "$S3_MARK"       espalier/skills/espalier/stages/3-coding.md 2>/dev/null || mark "stages/3-coding.md (tasks.md dispatch, Pitfalls)"
grep -qF -- "$S710_MARK"     espalier/skills/espalier/stages/7-10-delivery.md 2>/dev/null || mark "stages/7-10-delivery.md (knowledge offer)"
grep -qF -- "$PR_MARK"       espalier/hooks/espalier-pr.sh 2>/dev/null               || mark "espalier-pr.sh (knowledge on the espalier PR)"
grep -qF -- "$ARG_MARK"      espalier/skills/espalier/SKILL.md 2>/dev/null           || mark "espalier SKILL (argument-safe awk fields)"
grep -qF -- "$FIX_ARG_MARK"  espalier/skills/espalier-fix/SKILL.md 2>/dev/null       || mark "espalier-fix SKILL (argument-safe fields)"
grep -qF -- "$PRUNE_ARG_MARK" espalier/skills/espalier-prune/SKILL.md 2>/dev/null    || mark "espalier-prune SKILL (argument-safe fields)"
grep -qF -- "$ASK_ARG_MARK"  espalier/skills/espalier-ask/SKILL.md 2>/dev/null       || mark "espalier-ask SKILL (argument-safe fields)"
grep -qF -- "$FLOW_MARK"     espalier/skills/espalier/stages/triage.md 2>/dev/null   || mark "stages/triage.md (critical-path rule keyed on the flow)"
grep -qF '`$0.01` price' espalier/skills/espalier-testing/SKILL.md 2>/dev/null       && mark "espalier-testing SKILL (argument-safe wording)"
grep -qF -- "$ROW_MARK"      espalier/hooks/drift-helpers.sh 2>/dev/null             || mark "drift-helpers.sh (stage_row)"
grep -qF -- "$BRANCH_MARK"   espalier/hooks/drift-helpers.sh 2>/dev/null             || mark "drift-helpers.sh (change_branch)"
grep -qF -- "$CLOSE_MARK"    espalier/hooks/espalier-pr.sh 2>/dev/null               || mark "espalier-pr.sh (close safe to re-run)"
grep -qF 'stage_row "$TYPE" "$SLUG"' espalier/skills/espalier/SKILL.md 2>/dev/null   || mark "espalier SKILL (stage_row, change_branch)"
grep -qF 'change_branch fix' espalier/skills/espalier-fix/SKILL.md 2>/dev/null       || mark "espalier-fix SKILL (change_branch, stage_row)"
grep -qF -- "$PACE_MARK"     espalier/skills/espalier/stages/1-2-requirements.md 2>/dev/null || mark "stages/1-2-requirements.md (task pace at the approval gate)"
grep -qF -- "$GAP_MARK"      espalier/skills/espalier/stages/3-coding.md 2>/dev/null || mark "stages/3-coding.md (step pace, plan gaps stop and ask)"
grep -qF 'Task-Pace: step | all' espalier/pipeline.md 2>/dev/null                     || mark "pipeline.md (task pace)"
grep -qF -- "$GRILL_MARK"    espalier/skills/espalier-grill/SKILL.md 2>/dev/null     || mark "espalier-grill SKILL (runs in the triage step)"
grep -qF -- "$TGRILL_MARK"   espalier/skills/espalier/stages/triage.md 2>/dev/null   || mark "stages/triage.md (the grill runs here, before the estimate)"
grep -qF -- "$SECT_MARK"     espalier/skills/espalier/stages/1-2-requirements.md 2>/dev/null || mark "stages/1-2-requirements.md (section-by-section approval)"
grep -qF 'section-approval: on' espalier/skills/espalier-fix/SKILL.md 2>/dev/null     || mark "espalier-fix SKILL (section-by-section approval)"
grep -qF -- "$PANEL_MARK"    espalier/skills/espalier/stages/4-panel.md 2>/dev/null  || mark "stages/4-panel.md (the reviewer checks the spec first)"
{ [ -f espalier/skills/espalier/stages/simple.md ] && ! grep -qF -- "$SIMPLE_MARK" espalier/skills/espalier/stages/simple.md; } && mark "stages/simple.md (the reviewer's SPEC line is read)"
rev_pending                                                                          && mark "agents/harness-reviewer.md (Spec Compliance Review)"
{ [ -f espalier/hooks/pre-push-gate-wrapper.sh ] && ! grep -qF -- "$WRAP_MARK" espalier/hooks/pre-push-gate-wrapper.sh; } && mark "pre-push-gate-wrapper.sh (every spelling of git push reaches the gate)"
{ [ -f espalier/agents/modes/wiki-sweep.md ] && ! grep -qF -- "$SWEEP_MARK" espalier/agents/modes/wiki-sweep.md; } && mark "agents/modes/wiki-sweep.md (spec corrections)"
gate_count_pending                                                                   && mark "pre-push-gate.sh (test count: node --test / TAP output, and a zero last count)"
secaud_pending                                                                       && mark "harness-security.md (transition-by-role policy is P2/P3 when not in the audited files)"
gate_fix_pending                                                                     && mark "pre-push-gate.sh (unresolvable Base-Ref blocks; secret scan names the line; doctor reminder to stderr)"
RF_MISSING=$(review_fix_rows | while IFS='|' read -r rf_tpl rf_dst rf_mark; do
  [ -f "$rf_dst" ] && ! grep -qF -- "$rf_mark" "$rf_dst" && printf '%s\n' "$rf_dst"
done)
[ -n "$RF_MISSING" ] && for rf_dst in $RF_MISSING; do mark "${rf_dst#espalier/} (review fix)"; done
state_tpl_pending                                                                    && mark "_template/pipeline-state.md (- Status: line)"
[ -d espalier/knowledge ]                                                            || mark "espalier/knowledge/"
grep -q '^triage:' "$CONFIG" 2>/dev/null                                             || mark ".espalier-config key triage"
grep -q '^knowledge-external:' "$CONFIG" 2>/dev/null                                 || mark ".espalier-config key knowledge-external"
grep -q '^section-approval:' "$CONFIG" 2>/dev/null                                   || mark ".espalier-config key section-approval"

if [ -z "$missing" ]; then
  log "already at v0.32.0 (every marker present). Nothing to do."
  exit 0
fi

# --- In-flight changes: reported, never touched ------------------------------
inflight=""
while IFS= read -r st; do
  [ -f "$st" ] || continue
  grep -qE '^- Status:[[:space:]]*(COMPLETE|ABORTED|ABORTED_LATE|ESCALATED|ESCALATED_LATE|FILED|PARTIAL_FIX)\b' "$st" && continue
  stage=$(grep -E '^(- )?Current Stage:' "$st" 2>/dev/null | head -1 | grep -oE '[0-9]+' | head -1)
  inflight="$inflight
  - ${st#espalier/changes/} (Stage ${stage:-?})"
done << EOF_ST
$(find espalier/changes -mindepth 3 -maxdepth 3 -name pipeline-state.md -not -path "*/_template/*" 2>/dev/null)
EOF_ST
INFLIGHT_NOTE="are unaffected — a resumed run keeps the lane its state file records and is never triaged; one already past the approval gate has no tasks.md and Stage 3 dispatches it as before:"

TRIAGE_WAS_SET=no; grep -q '^triage:' "$CONFIG" 2>/dev/null && TRIAGE_WAS_SET=yes
BEHAVIOUR_NOTE="triage is OFF after this migration — a plain /espalier still runs the full pipeline; set 'triage: on' in $CONFIG to let it route small changes to the quick lane (a small change skips the grill, spec review and approval gate, is reviewed once, recorded in espalier/changes/ and delivered as the usual two pull requests; no security auditor)."
[ "$TRIAGE_WAS_SET" = yes ] && BEHAVIOUR_NOTE="the triage key was already set ($(grep '^triage:' "$CONFIG" | head -1)) and is left as it is."
SECTION_NOTE="section-by-section approval is ON after this migration — the approval gate shows the requirement and the task plan one section at a time and waits on each; set 'section-approval: off' in $CONFIG for the one summary."
grep -q '^section-approval:' "$CONFIG" 2>/dev/null && SECTION_NOTE="the section-approval key was already set ($(grep '^section-approval:' "$CONFIG" | head -1)) and is left as it is."

if [ "$DRY_RUN" = yes ]; then
  log "DRY RUN — missing:$missing"
  log "DRY RUN — would refresh up to 19 pure-copy files (the espalier-fix / espalier-prune / espalier-ask / espalier-grill / espalier-simplify SKILLs, pipeline.md, the espalier router, the new stages/triage.md and stages/quick.md, stages 1-2 / 3 / 4 / 7-10, the espalier-requirements SKILL, drift-helpers.sh, espalier-pr.sh; backups: .pre-v0.32.bak), create espalier/knowledge/ (with its README) when absent, and append triage: off, knowledge-external: none and section-approval: on to $CONFIG"
  log "DRY RUN — $BEHAVIOUR_NOTE"
  log "DRY RUN — $SECTION_NOTE"
  [ -n "$inflight" ] && log "DRY RUN — in flight, these $INFLIGHT_NOTE$inflight"
  exit 0
fi

if [ "$SKIP_PROMPT" != yes ]; then
  echo "This migration will:"
  echo "  - refresh pipeline.md, the espalier SKILL, stages 1-2 / 3 / 4 / 7-10, the espalier-requirements SKILL, drift-helpers.sh and espalier-pr.sh, and add stages/triage.md and stages/quick.md; refresh the espalier-fix / -prune / -ask / -grill / -simplify SKILLs, stages/simple.md, pre-push-gate-wrapper.sh and agents/modes/wiki-sweep.md; edit in place harness-reviewer.md (Spec Compliance Review), the espalier-testing SKILL (one phrase), pre-push-gate.sh (two test-count lines per count) and _template/pipeline-state.md (backups: <file>.pre-v0.32.bak)"
  echo "  - create espalier/knowledge/ with its README (when absent) and append 'knowledge-external: none' to $CONFIG"
  echo "  - append 'triage: off' to $CONFIG (a value already there stays)"
  echo "  - append 'section-approval: on' to $CONFIG (a value already there stays)"
  echo "  - NOTE: $BEHAVIOUR_NOTE"
  echo "  - NOTE: $SECTION_NOTE"
  [ -n "$inflight" ] && echo "  - NOTE: these in-flight changes $INFLIGHT_NOTE$inflight"
  printf "Proceed? [y/N] "
  read -r ans
  case "$ans" in y|Y|yes|YES) ;; *) log "aborted."; exit 0 ;; esac
fi

BACKUPS=""
# backup_once FILE — FILE.pre-v0.32.bak holds the file as it was BEFORE this
# migration first touched it. A second run (after the user edited a refreshed
# file) must not replace that original with the post-migration copy.
backup_once() {
  if [ -f "$1.pre-v0.32.bak" ]; then
    log "$1.pre-v0.32.bak already holds the pre-migration copy — kept"
  else
    cp "$1" "$1.pre-v0.32.bak" || die "could not back up $1"
    BACKUPS="$BACKUPS
  - $1.pre-v0.32.bak"
  fi
}
refresh() {  # refresh <template> <installed>
  [ -f "$1" ] || die "template missing: $1"
  if [ -f "$2" ] && cmp -s "$1" "$2"; then
    log "$2 already current"; return 0
  fi
  [ -f "$2" ] && backup_once "$2"
  mkdir -p "$(dirname "$2")" || die "could not create $(dirname "$2")"
  cp "$1" "$2" || die "could not write $2"
  log "refreshed $2"
}

# --- 1. Pure-copy refresh ----------------------------------------------------
refresh "$TPL/pipeline.md"                           espalier/pipeline.md
refresh "$TPL/skills/espalier.md"                    espalier/skills/espalier/SKILL.md
refresh "$TPL/skills/espalier-stages/triage.md"      espalier/skills/espalier/stages/triage.md
refresh "$TPL/skills/espalier-stages/quick.md"       espalier/skills/espalier/stages/quick.md
refresh "$TPL/skills/espalier-stages/1-2-requirements.md" espalier/skills/espalier/stages/1-2-requirements.md
refresh "$TPL/skills/espalier-stages/3-coding.md"    espalier/skills/espalier/stages/3-coding.md
refresh "$TPL/skills/espalier-stages/7-10-delivery.md" espalier/skills/espalier/stages/7-10-delivery.md
refresh "$TPL/skills/espalier-requirements.md"       espalier/skills/espalier-requirements/SKILL.md
refresh "$HTPL/drift-helpers.sh"                     espalier/hooks/drift-helpers.sh
refresh "$HTPL/espalier-pr.sh"                       espalier/hooks/espalier-pr.sh
refresh "$TPL/skills/espalier-fix.md"                espalier/skills/espalier-fix/SKILL.md
refresh "$TPL/skills/espalier-prune.md"              espalier/skills/espalier-prune/SKILL.md
refresh "$TPL/skills/espalier-ask.md"                espalier/skills/espalier-ask/SKILL.md
refresh "$TPL/skills/espalier-grill.md"              espalier/skills/espalier-grill/SKILL.md
[ -d espalier/skills/espalier-simplify ] && refresh "$TPL/skills/espalier-simplify.md" espalier/skills/espalier-simplify/SKILL.md
refresh "$TPL/skills/espalier-stages/4-panel.md"     espalier/skills/espalier/stages/4-panel.md
[ -f espalier/skills/espalier/stages/simple.md ] && refresh "$TPL/skills/espalier-stages/simple.md" espalier/skills/espalier/stages/simple.md
[ -f espalier/hooks/pre-push-gate-wrapper.sh ] && refresh "$HTPL/pre-push-gate-wrapper.sh" espalier/hooks/pre-push-gate-wrapper.sh
[ -f espalier/agents/modes/wiki-sweep.md ] && refresh "$TPL/agents/modes/wiki-sweep.md" espalier/agents/modes/wiki-sweep.md
chmod +x espalier/hooks/espalier-pr.sh espalier/hooks/pre-push-gate-wrapper.sh 2>/dev/null || true
# Review-fix refreshes. Each is refreshed whenever it differs from the
# template (refresh() is a no-op on an identical file); a hook keeps its
# executable bit.
review_fix_rows > "${TMPDIR:-/tmp}/espalier-v032-rf.$$"
while IFS='|' read -r rf_tpl rf_dst rf_mark; do
  [ -f "$rf_dst" ] || continue
  grep -qF -- "$rf_mark" "$rf_dst" && continue
  rf_x=no; [ -x "$rf_dst" ] && rf_x=yes
  refresh "$PLUGIN_DIR/skills/espalier-init/$rf_tpl" "$rf_dst"
  [ "$rf_x" = yes ] && chmod +x "$rf_dst"
done < "${TMPDIR:-/tmp}/espalier-v032-rf.$$"
rm -f "${TMPDIR:-/tmp}/espalier-v032-rf.$$"

# --- 1a. harness-reviewer.md (written at init — the project's name is in it —
# so not a pure copy): the Spec Compliance Review, as two inserts lifted from
# the template. Step 2a goes in front of Review Process step 3; the section
# goes in front of the Deviation Review. A reviewer customised past either
# anchor is left untouched, with a record.
if rev_pending; then
  # anchors must START a line — the same test the insert below applies
  if awk -v a1="$REV_STEP_ANCHOR" -v a2="$REV_SEC_ANCHOR" 'index($0, a1) == 1 { f1 = 1 } index($0, a2) == 1 { f2 = 1 } END { exit !(f1 && f2) }' "$REV"; then
    backup_once "$REV"
    has_step=0; grep -qF -- "$REV_STEP_MARK" "$REV" && has_step=1
    has_sec=0;  grep -qF -- "$REV_MARK" "$REV" && has_sec=1
    awk -v s1="$REV_STEP_MARK" -v a1="$REV_STEP_ANCHOR" -v s2="$REV_MARK" -v a2="$REV_SEC_ANCHOR" \
        -v has1="$has_step" -v has2="$has_sec" '
      FNR == NR {
        if (index($0, s1) == 1) m = 1; else if (m == 1 && index($0, a1) == 1) m = 0
        if (index($0, s2) == 1) m = 2; else if (m == 2 && index($0, a2) == 1) m = 0
        if (m == 1) step = step $0 "\n"
        if (m == 2) sec = sec $0 "\n"
        next
      }
      !d1 && !has1 && index($0, a1) == 1 { printf "%s", step; d1 = 1 }
      !d2 && !has2 && index($0, a2) == 1 { printf "%s", sec; d2 = 1 }
      { print }
    ' "$TPL/agents/harness-reviewer.md" "$REV" > "$REV.v032tmp" \
      && grep -qF -- "$REV_MARK" "$REV.v032tmp" && grep -qF -- "$REV_STEP_MARK" "$REV.v032tmp" \
      || die "the Spec Compliance Review could not be written into $REV — the file is unchanged (its copy: $REV.pre-v0.32.bak)"
    mv "$REV.v032tmp" "$REV" || die "could not replace $REV"
    log "edited $REV (Spec Compliance Review: step 2a and its section)"
  else
    log "WARN: $REV is customised past the stock shape (the '$REV_STEP_ANCHOR' or '$REV_SEC_ANCHOR' line is gone) — left untouched."
    log "      Manual step: port the 'Spec Compliance Review' section and Review Process step 2a from the plugin's templates/agents/harness-reviewer.md."
    grep -qF 'v0.32.0-reviewer-spec-step' "$SKIPFILE" 2>/dev/null \
      || echo "v0.32.0-reviewer-spec-step: customised, manual port needed ($REV)" >> "$SKIPFILE"
  fi
fi

# --- 1a2. The auditor (written at init): the transition-policy bullet, read
# out of the plugin's template and placed before the stock anchor line.
if secaud_pending; then
  if grep -q "^$SECAUD_ANCHOR" "$SECAUD"; then
    backup_once "$SECAUD"
    awk -v s="$SECAUD_MARK" -v a="$SECAUD_ANCHOR" '
      FNR == NR {
        if (index($0, s) == 1) m = 1; else if (m && index($0, a) == 1) m = 0
        if (m) blk = blk $0 "\n"
        next
      }
      !done && index($0, a) == 1 { printf "%s", blk; done = 1 }
      { print }
    ' "$TPL/agents/harness-security.md" "$SECAUD" > "$SECAUD.v032tmp" \
      && grep -qF -- "$SECAUD_MARK" "$SECAUD.v032tmp" \
      && mv "$SECAUD.v032tmp" "$SECAUD" \
      || { rm -f "$SECAUD.v032tmp"; die "the transition-policy rule could not be written into $SECAUD — the file is unchanged (its copy: $SECAUD.pre-v0.32.bak)"; }
    log "edited $SECAUD (transition-by-role policy: P2/P3 when not in the audited files)"
  else
    log "WARN: $SECAUD is customised past the stock shape (the '$SECAUD_ANCHOR' line is gone) — left untouched."
    log "      Manual step: port the 'Which actor may perform which state transition' bullet from the plugin's templates/agents/harness-security.md."
    grep -qF 'v0.32.0-auditor-transition-policy' "$SKIPFILE" 2>/dev/null \
      || echo "v0.32.0-auditor-transition-policy: customised, manual port needed ($SECAUD)" >> "$SKIPFILE"
  fi
fi

# --- 1b. espalier-testing SKILL (written at init, so not a pure copy): the one
# positional in its prose, edited in place. Absent phrase → nothing to do.
TESTING=espalier/skills/espalier-testing/SKILL.md
if grep -qF '`$0.01` price' "$TESTING" 2>/dev/null; then
  backup_once "$TESTING"
  sed 's/`\$0\.01` price/a one-cent price/' "$TESTING" > "$TESTING.v032tmp" && mv "$TESTING.v032tmp" "$TESTING" || die "could not edit $TESTING"
  log "edited $TESTING (argument-safe wording)"
fi

# --- 1c. pre-push-gate.sh (carries the project's commands, so not a pure
# copy): after each count line, the fallback that reads node --test / TAP
# output. Anchored on the exact line; a gate without it is left alone.
if gate_count_pending; then
  backup_once "$GATE"
  awk -v fb="[ -n \"\$TEST_COUNT\" ] || TEST_COUNT=\$(echo \"\$TEST_OUTPUT\" | grep -oE '(^|[^[:alnum:]_])tests [0-9]+[[:space:]]*\$' | grep -oE '[0-9]+' | tail -1)   # node --test / TAP: \"tests N\"" \
      -v zr="[ \"\${TEST_COUNT:-1}\" = 0 ] && TEST_COUNT=\$(echo \"\$TEST_OUTPUT\" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | sort -n | tail -1)   # cargo: the LAST test binary (doc-tests) often reports \"0 passed\" — zero stands only when every \"N passed\" is zero" '
    # want: 1 = the TAP fallback is due next, 2 = the zero correction is due next
    {
      if (want == 1) { if (index($0, "node --test / TAP")) { print; want = 2; next } print ind fb; want = 2 }
      if (want == 2) { want = 0; if (index($0, "cargo: the LAST test binary")) { print; next } print ind zr }
      print
      if ($0 ~ /^[ \t]*TEST_COUNT=/ && index($0, "(passed|passing|tests|examples|specs)\047 | grep -oE \047[0-9]+\047 | tail -1)")) {
        ind = $0; sub(/TEST_COUNT=.*$/, "", ind); want = 1
      }
    }
    END { if (want == 1) print ind fb; if (want) print ind zr }' \
    "$GATE" > "$GATE.v032tmp" && mv "$GATE.v032tmp" "$GATE" || die "could not edit $GATE"
  chmod +x "$GATE" 2>/dev/null || true
  log "edited $GATE (test count reads node --test / TAP output; a zero last count no longer hides earlier ones)"
fi

# --- 1c2. pre-push-gate.sh review fixes. The new blocks are read out of the
# plugin's gate template (first file) and placed at the stock anchors of the
# installed gate (second file); every other line of the install — the
# project's own commands — is kept as it is.
if gate_fix_pending; then
  backup_once "$GATE"
  awk '
    FNR == NR {
      if (index($0, "! git rev-parse --verify --quiet") && index($0, "$REVIEWED")) inb = 1
      if (inb) { B = B $0 "\n"; if ($0 ~ /^  fi$/) inb = 0 }
      if (index($0, "# Fallback: high-signal pattern grep over the ADDED lines of the pushed")) ind = 1
      if (ind) { D = D $0 "\n"; if (index($0, "if [ -n \"$SECRET_HITS\" ]; then")) ind = 0 }
      if (index($0, "Matched an AWS key / private key")) ine = 1
      if (ine) { E = E $0 "\n"; if (index($0, "s|^|    |")) ine = 0 }
      if (index($0, "# The diff text is pinned to git") == 5) inc = 1
      if (inc) { C = C $0 "\n"; if (index($0, "| git hash-object --stdin)")) inc = 0 }
      if (index($0, "is not a commit in this repo")) hasB = 1
      next
    }
    FNR == 1 { if (B == "" || C == "" || D == "" || E == "") { print "template blocks not found" > "/dev/stderr"; bad = 1; exit 1 } }
    index($0, "is not a commit in this repo") { haveB = 1 }
    skip { if (index($0, "grep -qiE") && index($0, "AKIA")) skip = 0; next }
    index($0, "doctor_due && echo \"Reminder: an /espalier-doctor drift scan is due.\"") && !index($0, ">&2") { print $0 " >&2"; next }
    /^[ \t]*if \[ -n "\$REVIEWED" \] && \[ -n "\$BASE_REF" \]; then$/ && !haveB { printf "%s", B; print; next }
    $0 == "    CURRENT=$(git diff \"$BASE_REF\" -- . '"'"':(exclude)espalier/'"'"' | git hash-object --stdin)" { printf "%s", C; next }
    $0 == "if [ -n \"$BASE_REF\" ]; then" { print "if [ -n \"$BASE_REF\" ] && git rev-parse --verify --quiet \"$BASE_REF^{commit}\" >/dev/null 2>&1; then"; next }
    index($0, "# Fallback: high-signal pattern grep over the ADDED lines of the pushed diff.") { printf "%s", D; skip = 1; newscan = 1; next }
    newscan && index($0, "Matched an AWS key / private key / long api_key") && !index($0, "redacted") { printf "%s", E; next }
    { print }
    END { if (bad || skip) exit 1 }' \
    "$HTPL/pre-push-gate.sh" "$GATE" > "$GATE.v032tmp" && bash -n "$GATE.v032tmp" && mv "$GATE.v032tmp" "$GATE" \
    || { rm -f "$GATE.v032tmp"; die "could not edit $GATE — the file is unchanged (its copy: $GATE.pre-v0.32.bak)"; }
  chmod +x "$GATE" 2>/dev/null || true
  log "edited $GATE (the certificate diff is pinned to git's stock format; an unresolvable Base-Ref blocks; the fallback secret scan names the line; the doctor reminder goes to stderr)"
fi

# --- 1d. The state template (written by bootstrap): the Status line Session
# Resumption reads.
if state_tpl_pending; then
  backup_once "$STATE_TPL"
  awk '{ print } /^## Status/ && !done { print "- Status: IN_PROGRESS"; done = 1 }' "$STATE_TPL" > "$STATE_TPL.v032tmp" && mv "$STATE_TPL.v032tmp" "$STATE_TPL" || die "could not edit $STATE_TPL"
  log "edited $STATE_TPL (- Status: IN_PROGRESS)"
fi

# --- 2. Config: the triage key, OFF ------------------------------------------
if ! grep -q '^triage:' "$CONFIG" 2>/dev/null; then
  if [ -s "$CONFIG" ] && [ -n "$(tail -c1 "$CONFIG")" ]; then printf '\n' >> "$CONFIG"; fi
  printf '\n# Lane triage (v0.32) — `on` or `off`. On: a plain /espalier picks the quick\n# lane or the full pipeline by reach (stages/triage.md); --quick / --full\n# force a lane. Off: every plain /espalier runs the full pipeline.\n' >> "$CONFIG"
  printf 'triage: off\n' >> "$CONFIG"
  log "added 'triage: off' to $CONFIG"
fi

# --- 3. Knowledge: the store (README written once) and the external-tool key --
mkdir -p espalier/knowledge || die "could not create espalier/knowledge"
if [ ! -f espalier/knowledge/README.md ]; then
  cat > espalier/knowledge/README.md << 'KNREADME' || die "could not write espalier/knowledge/README.md"
# Knowledge

What past changes taught that the code does not show: a pitfall, an implicit
rule, why something is the way it is. One file per entry. Each entry opens
with `keywords:` (the words a future request would use) and a one-sentence
`# heading`. The pipeline matches the keywords against each new requirement
(`knowledge_match`) and reads only the entries that match. `knowledge_index`
prints the index, one line per entry; `knowledge_add` writes an entry. No
index file is stored, so two changes adding entries at once never conflict.
KNREADME
  log "created espalier/knowledge/README.md"
fi
if ! grep -q '^knowledge-external:' "$CONFIG" 2>/dev/null; then
  if [ -s "$CONFIG" ] && [ -n "$(tail -c1 "$CONFIG")" ]; then printf '\n' >> "$CONFIG"; fi
  printf '\n# Knowledge (v0.32) — espalier/knowledge/ is recalled at Stage 1 and grows\n# only on a human yes at Stage 10. When the project ALSO keeps knowledge in\n# a tool of its own, name it here and the pipeline consults it too:\n# `mcp:<server>`, `skill:<name>` or `dir:<path>`. `none`: espalier/knowledge only.\n' >> "$CONFIG"
  printf 'knowledge-external: none\n' >> "$CONFIG"
  log "added 'knowledge-external: none' to $CONFIG"
fi

# --- 4. Config: section-by-section approval, ON --------------------------------
if ! grep -q '^section-approval:' "$CONFIG" 2>/dev/null; then
  if [ -s "$CONFIG" ] && [ -n "$(tail -c1 "$CONFIG")" ]; then printf '\n' >> "$CONFIG"; fi
  printf '\n# Section approval (v0.32) — `on` or `off`. On: the approval gate shows the\n# requirement and the task plan one section at a time and waits on each.\n# Off: one summary, one question, as before.\n' >> "$CONFIG"
  printf 'section-approval: on\n' >> "$CONFIG"
  log "added 'section-approval: on' to $CONFIG"
fi

log "done. v0.32.0: the task plan (tasks.md) and the knowledge store (espalier/knowledge/) in the full pipeline; the quick lane (--quick, stages/quick.md) and lane triage (stages/triage.md); --full forces the full pipeline."
log "BEHAVIOUR — $BEHAVIOUR_NOTE"
log "BEHAVIOUR — $SECTION_NOTE"
[ -n "$BACKUPS" ] && log "backups of every file this run replaced (customisations to port by hand live here):$BACKUPS"
[ -n "$inflight" ] && log "in flight — these $INFLIGHT_NOTE$inflight"
[ "$OUTSIDE" = yes ] && log "outside install: commit this migration into the outside repo — bash espalier/hooks/espalier-outside.sh commit \"\$(git rev-parse --show-toplevel)\" 'chore(espalier): migrate to v0.32.0'"
exit 0
