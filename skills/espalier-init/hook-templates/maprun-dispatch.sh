#!/usr/bin/env bash
# maprun-dispatch.sh — start one headless espalier worker for one ticket.
#
#   maprun-dispatch.sh <map-dir> <ticket-key> [--dry-run]
#
# Creates an isolated git worktree on its own branch off the integration
# branch, blocks `git push` to every configured remote inside it, spawns a headless
# worker (claude -p or codex exec, per plan.json worker_platform) running the
# espalier pipeline, and records pid/paths in state.json.
#
# The worker never returns to this script — the master reaps it on a later pass
# by reading the sentinel it leaves behind. See espalier/skills/espalier-maprun/.
#
# Exit codes:
#   0 dispatched   3 integration-sync conflict (escalate the ticket)
#   4 unanswered question pending (relay it first)
#   1 other error — the message says which: a worker for this ticket is still
#     running, the FILED skeleton is not on the integration branch, the
#     checkpoint commit failed, …
set -euo pipefail

MAP_DIR="${1:?usage: maprun-dispatch.sh <map-dir> <ticket-key> [--dry-run]}"
KEY="${2:?ticket key required}"
DRY_RUN="no"; [ "${3:-}" = "--dry-run" ] && DRY_RUN="yes"

MAP_DIR="$(cd "$MAP_DIR" && pwd)"
PLAN="$MAP_DIR/plan/plan.json"
REPO="$(git rev-parse --show-toplevel)"
# Called from inside a ticket worktree (inline mode has the master working
# there), the toplevel is that worktree. Hooks, the worktree root and the
# branches all belong to the main checkout — the first `git worktree list` row.
MAIN_WT="$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
if [ -n "$MAIN_WT" ] && [ "$MAIN_WT" != "$REPO" ] && [ -d "$MAIN_WT/espalier/hooks" ]; then REPO="$MAIN_WT"; fi
HOOKS="$REPO/espalier/hooks"
[ -f "$PLAN" ] || { echo "dispatch: no plan.json at $PLAN"; exit 1; }

# Scalar lookup: ticket field wins over plan field when both asked.
field() { # field <name> [ticket|plan]
  PLAN="$PLAN" KEY="$KEY" F="$1" SCOPE="${2:-plan}" python3 - << 'PYF'
import json, os
p = json.load(open(os.environ["PLAN"]))
key, f, scope = os.environ["KEY"], os.environ["F"], os.environ["SCOPE"]
t = next((x for x in p["tickets"] if x["key"] == key), None)
if t is None:
    raise SystemExit(f"unknown ticket {key}")
src = t if scope == "ticket" else p
v = src.get(f, "")
# JSON booleans print as true/false (Python's "False" never equalled the
# "false" the callers compare against).
print("" if v is None else ("true" if v is True else "false" if v is False else v))
PYF
}

# Array lookup: one row per element of a list-of-objects key, fields joined by
# the unit separator (\037). NOT a tab: `read` treats tab as whitespace and
# collapses an empty middle field, shifting every later field left. A missing
# or null field is the empty string. Read with: IFS=$'\037' read -r a b c
rows() { # rows <key> <field1,field2,...>
  PLAN="$PLAN" K="$1" FIELDS="$2" python3 - << 'PYR'
import json, os
p = json.load(open(os.environ["PLAN"]))
fields = os.environ["FIELDS"].split(",")
for item in (p.get(os.environ["K"]) or []):
    if isinstance(item, str):
        print(item)
    else:
        print("\x1f".join("" if item.get(f) is None else str(item.get(f))
                          for f in fields))
PYR
}

SLUG="$(field slug ticket)"
NAME="$(field name ticket)"
REQ="$(field requirement ticket)"
INTEGRATION="$(field integration_branch plan)"
BASE="$(field base_branch plan)"
WT_ROOT="$(field worktree_root plan)"
PERM="$(field permission_mode plan)"; PERM="${PERM:-bypassPermissions}"
# Never inherit the user's default model: a stricter-safeguard default (e.g.
# Fable) hard-refuses the autonomous-worker prompt and every dispatch dies.
MODEL="$(field model plan)"; MODEL="${MODEL:-opus}"
OUT_FMT="$(field output_format plan)"; OUT_FMT="${OUT_FMT:-stream-json}"
MAX_USD="$(field max_budget_usd plan)"
PLATFORM="$(field worker_platform plan)"; PLATFORM="${PLATFORM:-claude}"
WMODE="$(field worker_mode plan)"; WMODE="${WMODE:-session}"
SRC_SET="$(field worker_setting_sources plan)"
CHANGE_TYPE="$(field change_type plan)"; CHANGE_TYPE="${CHANGE_TYPE:-feat}"

[ -n "$SLUG" ] || { echo "dispatch: ticket $KEY has no slug"; exit 1; }

BRANCH="espalier/${SLUG}"
case "$WT_ROOT" in
  /*) WT_BASE="$WT_ROOT" ;;
  *)  WT_BASE="$REPO/$WT_ROOT" ;;
esac
WT="$WT_BASE/$(basename "$MAP_DIR")/$KEY"
LOGDIR="$MAP_DIR/plan/logs"
LOG="$LOGDIR/$KEY.log"
HB="$LOGDIR/$KEY.heartbeat"
QUESTIONS="$MAP_DIR/plan/questions"
CHANGE_REL="espalier/changes/$CHANGE_TYPE/$SLUG"
OUTCOME_REL="$CHANGE_REL/.maprun-outcome"
QUESTION_REL="$CHANGE_REL/.maprun-question.md"

echo "dispatch: $KEY"
echo "  slug      : $SLUG"
echo "  branch    : $BRANCH"
echo "  worktree  : $WT"
echo "  from      : $INTEGRATION"
echo "  platform  : $PLATFORM ($WMODE mode)"

if [ "$DRY_RUN" = "yes" ]; then
  echo "  DRY RUN — no worktree created, no worker spawned"
  exit 0
fi

mkdir -p "$LOGDIR" "$QUESTIONS" "$WT_BASE"

# ── an unanswered question blocks dispatch ───────────────────────────────────
# If the relay step (SKILL step 3) hasn't consumed this file, a fresh worker
# would be instantly re-PARKED by the next reap. Loud failure beats that.
if [ -f "$QUESTIONS/$KEY.md" ]; then
  echo "  ERROR: $QUESTIONS/$KEY.md still exists — relay it (SKILL step 3) before re-dispatching."
  exit 4
fi

# ── one worker per ticket ────────────────────────────────────────────────────
# A second worker in the same worktree corrupts both. `mark <key> TODO` does
# not stop the first one — `maprun.py kill <key>` does.
OLD_PID="$(cat "$LOGDIR/$KEY.pid" 2>/dev/null || true)"
case "$OLD_PID" in ''|*[!0-9]*) OLD_PID="" ;; esac
if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null \
   && ps -p "$OLD_PID" -o command= 2>/dev/null | grep -qE 'claude|codex|worker\.sh|spawn\.sh'; then
  echo "  ERROR: a worker for $KEY is still running (pid $OLD_PID)."
  echo "  Stop it first: python3 $HOOKS/maprun.py $MAP_DIR kill $KEY"
  exit 1
fi

# ── integration branch must exist ────────────────────────────────────────────
if ! git -C "$REPO" show-ref --verify --quiet "refs/heads/$INTEGRATION"; then
  echo "  creating integration branch $INTEGRATION from $BASE"
  git -C "$REPO" branch "$INTEGRATION" "$BASE"
fi

# ── union-merge the declared registries so concurrent tickets stop colliding ─
# The rule goes in the repository's shared info/attributes, NOT the tracked
# .gitattributes: every worktree of the repo reads info/attributes from the
# common git dir — the integration worktree where merges happen included —
# while an uncommitted line in the operator's .gitattributes exists in that
# one checkout only (the merges never saw it) and dirties their tree.
GA="$(cd "$REPO" && cd "$(git rev-parse --git-common-dir)" && pwd)/info/attributes"
mkdir -p "$(dirname "$GA")"
# The worker's sentinel and question files are run plumbing, never part of the
# change: excluded here (same shared, uncommitted place) so neither the
# worker's `git add -A` nor the resume checkpoint below can commit them.
EXCL="$(dirname "$GA")/exclude"
if ! grep -qsxF '.maprun-*' "$EXCL" 2>/dev/null; then
  if [ -s "$EXCL" ] && [ -n "$(tail -c1 "$EXCL")" ]; then printf '\n' >> "$EXCL"; fi
  echo '.maprun-*' >> "$EXCL"
fi
rows union_merge path | while IFS= read -r path; do
  [ -n "$path" ] || continue
  grep -qsxF "$path merge=union" "$GA" 2>/dev/null && continue
  if [ -s "$GA" ] && [ -n "$(tail -c1 "$GA")" ]; then printf '\n' >> "$GA"; fi
  echo "$path merge=union" >> "$GA"
  echo "  added union-merge rule for $path (in $GA — shared by every worktree, not committed)"
done

# ── worktree (reuse on resume) ───────────────────────────────────────────────
SYNC="no"
if [ -d "$WT" ]; then
  echo "  reusing existing worktree (resume)"
  SYNC="yes"
elif git -C "$REPO" show-ref --verify --quiet "refs/heads/$BRANCH"; then
  # The branch outlived its worktree (or is left from an older run): it gets
  # the same integration sync as a resume, never adopted as it stands.
  git -C "$REPO" worktree add "$WT" "$BRANCH"
  echo "  reusing existing branch $BRANCH (it had no worktree)"
  SYNC="yes"
else
  git -C "$REPO" worktree add -b "$BRANCH" "$WT" "$INTEGRATION"
fi
# A re-dispatch must never inherit a previous attempt's verdict — and the
# checkpoint below must never commit it. (Inline mode leaves early, further
# down; this is its only chance too.)
rm -f "${WT:?}/${OUTCOME_REL:?}"
if [ "$SYNC" = "yes" ]; then
  # A resumed worker must see what landed on the integration branch after it
  # first branched — relayed answers, merged sibling slices. Checkpoint any
  # half-written work first so the sync can never clobber it.
  if [ -n "$(git -C "$WT" status --porcelain)" ]; then
    git -C "$WT" add -A
    if ! git -C "$WT" diff --cached --quiet; then
      # Explicit identity: a host with no global git user must not lose the
      # checkpoint. --no-verify: the project's commit hooks judge finished
      # work, and this is half-written work being set aside.
      if git -C "$WT" -c user.email=maprun@espalier -c user.name=maprun \
           commit --quiet --no-verify -m "wip(maprun): auto-checkpoint before integration sync"; then
        echo "  checkpointed uncommitted work"
      else
        echo "  ERROR: could not checkpoint the uncommitted work in $WT (git commit failed, see above)."
        echo "  Nothing was synced and no worker was started. Commit or set that work aside by hand, then dispatch again."
        exit 1
      fi
    fi
  fi
  if ! git -C "$WT" -c user.email=maprun@espalier -c user.name=maprun \
       merge --no-edit --quiet "$INTEGRATION" >/dev/null 2>&1; then
    git -C "$WT" merge --abort >/dev/null 2>&1 || true
    echo "  ERROR: syncing $INTEGRATION into $BRANCH conflicts — needs a human."
    echo "  Then: maprun.py mark $KEY ESCALATED --error 'integration sync conflict'"
    exit 3
  fi
fi

# ── the FILED skeleton must be on the branch ─────────────────────────────────
# The worker adopts $CHANGE_REL/; a branch without it is mis-based and the
# worker can only answer MISBASED, which halts the whole run. Say so now.
for _f in requirements.md pipeline-state.md; do
  if [ ! -f "$WT/$CHANGE_REL/$_f" ]; then
    echo "  ERROR: $CHANGE_REL/$_f is not on $BRANCH — the FILED skeleton was never committed to $INTEGRATION."
    echo "  Commit the skeleton folder to $INTEGRATION (in the integration worktree: bash $HOOKS/maprun-integration.sh $MAP_DIR prints its path), then dispatch again."
    echo "  No worker was started; the ticket's state is unchanged."
    exit 1
  fi
done

# ── block push to every configured remote in this worktree ───────────────────
# Config, not instruction — but a rail, not a sandbox: it stops `git push` to
# any remote the repo knows by name. A push to a raw URL, or one made after
# the worker edits this config, is not stopped by it.
# MUST be --worktree scoped: a plain `git config` inside a worktree writes the
# SHARED .git/config, which would block the operator's own checkout too. That
# needs extensions.worktreeConfig on the repo first.
git -C "$REPO" config extensions.worktreeConfig true
for _r in origin $(git -C "$REPO" remote 2>/dev/null); do
  git -C "$WT" config --worktree "remote.$_r.pushurl" "blocked://maprun-forbids-push" \
    || { echo "  ERROR: could not set the push block for remote $_r in $WT"; exit 1; }
done
git -C "$WT" config --worktree push.default nothing \
  || { echo "  ERROR: could not set push.default in $WT"; exit 1; }
echo "  push blocked for every configured remote (git config, worktree-scoped)"

# ── a stale question from a pass that never reaped would insta-PARK the worker
if [ -f "$WT/$QUESTION_REL" ]; then
  echo "  ERROR: $WT/$QUESTION_REL exists — run a reap (it collects the question), relay it, then re-dispatch."
  exit 4
fi

# ── workspace dependencies (plan.json `workspaces`) ──────────────────────────
# deps=clone: copy <dir>/<deps_dir> from the main checkout (cp -Rc = APFS
# clone-on-write on macOS, plain copy elsewhere). deps=install: run install_cmd.
# deps=none: skip. Symlinking is deliberately unsupported — bundlers (e.g.
# Turbopack) reject out-of-root node_modules symlinks.
rows workspaces dir,deps,deps_dir,install_cmd | while IFS=$'\037' read -r wsdir wsdeps wsddir wscmd; do
  [ -n "$wsdir" ] || continue
  wsddir="${wsddir:-node_modules}"
  [ -d "$REPO/$wsdir" ] || continue
  [ -e "$WT/$wsdir/$wsddir" ] && continue
  case "$wsdeps" in
    none) ;;
    clone)
      if [ -d "$REPO/$wsdir/$wsddir" ]; then
        cp -Rc "$REPO/$wsdir/$wsddir" "$WT/$wsdir/$wsddir" 2>/dev/null \
          || cp -R "$REPO/$wsdir/$wsddir" "$WT/$wsdir/$wsddir"
        echo "  cloned $wsdir/$wsddir"
      elif [ -n "$wscmd" ]; then
        (cd "$WT/$wsdir" && bash -c "$wscmd" >/dev/null 2>&1) || true
        echo "  installed $wsdir deps"
      fi
      ;;
    install|*)
      [ -n "$wscmd" ] || continue
      echo "  installing $wsdir deps (this can be slow)…"
      (cd "$WT/$wsdir" && bash -c "$wscmd" >/dev/null 2>&1) || true
      ;;
  esac
done

# ── inline mode stops here: worktree prepared, nothing spawned ───────────────
# worker_mode=inline means the MASTER runs the ticket's pipeline itself,
# in-session, spawning the stage agents directly (see SKILL step 5-inline).
# This script only prepares the isolated workspace: worktree, branch off the
# integration branch, push block, dependencies. No prompt, no process, no
# heartbeat — the master marks DISPATCHED (pid-less) and works the ticket;
# a session that dies mid-ticket leaves DISPATCHED with no live pid, which
# the next session's reap correctly retries as TODO.
if [ "$WMODE" = "inline" ]; then
  echo "  inline mode — worktree prepared, no worker spawned"
  echo "  work the ticket IN THIS SESSION per the SKILL's inline step, in: $WT"
  python3 "$HOOKS/maprun.py" "$MAP_DIR" mark "$KEY" DISPATCHED \
    --worktree "$WT" --branch "$BRANCH" >/dev/null
  exit 0
fi

# ── the worker contract ──────────────────────────────────────────────────────
PROMPT_FILE="$LOGDIR/$KEY.prompt.txt"
cat > "$PROMPT_FILE" << EOF
You are an autonomous Espalier pipeline worker. You are running headless: there
is NO human to answer you, and any attempt to ask will hang forever.

TICKET: $NAME
REQUIREMENT: $REQ

Run the /espalier pipeline for that requirement. Its change folder already
exists at $CHANGE_REL/ with a drafted requirements.md AND a pipeline-state.md
carrying '- Status: FILED' — the FILED-skeleton scan must adopt that folder
rather than create a new one.

BEFORE ANYTHING ELSE, confirm both files exist. If either is missing the
branch is mis-based and you must NOT improvise a folder: write MISBASED to
$OUTCOME_REL and stop.

HARD RULES — these are not negotiable:

1. STAGES 1 THROUGH 6 ONLY. Stop once the Stage 6 row is written — a
   'SKIPPED | folded' row or a delta-review PASS both count (the espalier
   skill's stage-row rules). Do NOT run
   Stage 7 (push), 8, 9 or 10. Commit your work to the current branch locally.
2. NEVER run 'git push', to any remote or URL. Push to every configured
   remote is blocked at git config level in this worktree; attempting it
   wastes a turn and fails.
3. SKIP THE STAGE 1 GRILL. Requirements were already grilled during mapping and
   again by the run master; the answers are cited in requirements.md. Treat
   --no-grill as given.
4. READ SCOPE. You may read: your change folder ($CHANGE_REL/), espalier/rules/,
   espalier/wiki/, this map's decision tickets and findings/ digest under
   espalier/maps/, and the
   source tree. You may NOT read other espalier/changes/ folders — sibling
   slices are other workers' business and reading them pollutes your run.
5. THE CHANGE FOLDER IS THE TICKET. Read $CHANGE_REL/requirements.md and treat
   it as THE requirements document, exactly as the normal /espalier runner
   does — the REQUIREMENT line above is only its title. Never rewrite it from
   scratch; the grill answers are already inside it.
6. KEEP pipeline-state.md CURRENT through every stage — '- Current Stage:',
   Stage History rows, and the '- Status:' line — exactly as the normal
   /espalier runner does. PRESERVE that Status line (the template lacks it;
   rewriting the file from the template silently drops it and breaks resume).
   Set it to IN_PROGRESS when you begin and to the terminal value when you stop.
7. If you hit a question you genuinely cannot answer from requirements.md, the
   map tickets, or espalier/rules/ — do NOT guess and do NOT stall. Write the
   question to $QUESTION_REL, then write the single word PARKED to
   $OUTCOME_REL and STOP immediately.
8. On finishing Stage 6 cleanly (its row written — SKIPPED or PASS): FIRST,
   if requirements.md frontmatter has charted_from: and your Stage History
   recorded ROUND FAIL rows, write their bracketed finding lines (one per
   line) to espalier/maps/<map-slug>/findings/{YYYY-MM-DD}-feat-<kebab>.md
   — skip if the file already exists — and commit it with your work. THEN
   write the single word PASSED to $OUTCOME_REL.
   If the pipeline escalates (review rounds exhausted, or an agent returns
   ESCALATION_REQUIRED), write ESCALATED to $OUTCOME_REL, the reason
   underneath, and STOP.
9. RESUME DISCIPLINE. If pipeline-state.md already exists for this change, a
   previous worker ran here and may have died mid-write. Before resuming,
   verify the worktree actually contains what pipeline-state.md claims — the
   commits and files of its recorded stage. If it claims more than the git
   evidence supports, correct pipeline-state.md down to what exists, then
   resume from there. The worktree is the fact; the state file is the claim.

The outcome sentinel is how the master learns what happened. Writing it is the
last thing you do, and you must always write exactly one.
EOF

# ── spawn command builder (platform adapter) ─────────────────────────────────
# Emits to $LOGDIR/$KEY.spawn.sh a function `run_worker <extra-prompt-file>`
# that runs ONE headless session in $WT with the contract prompt (+ optional
# leg addendum), streaming to $LOG. worker_env pairs are exported first.
SPAWN="$LOGDIR/$KEY.spawn.sh"
{
  echo '#!/bin/bash'
  echo "# generated by maprun-dispatch.sh — spawn helper for $KEY"
  echo "cd '$WT' || exit 1"
  echo "export ESPALIER_UNATTENDED=1"
  # plan.json worker_env: {"KEY": "value", ...} — build-time seeds some stacks
  # need (values are placeholders/ephemeral, never real secrets).
  PLAN="$PLAN" python3 - << 'PYENV'
import json, os, shlex
p = json.load(open(os.environ["PLAN"]))
for k, v in (p.get("worker_env") or {}).items():
    print(f"export {k}={shlex.quote(str(v))}")
PYENV
  echo "run_worker() {"
  echo "  local extra=\"\${1:-}\""
  echo "  local ptmp; ptmp=\$(mktemp)"
  echo "  cat '$PROMPT_FILE' > \"\$ptmp\""
  echo "  [ -n \"\$extra\" ] && [ -f \"\$extra\" ] && cat \"\$extra\" >> \"\$ptmp\""
  case "$PLATFORM" in
    codex)
      # codex exec: non-interactive run. bypassPermissions maps to the
      # no-approvals full-access flag; anything else stays sandboxed full-auto.
      if [ "$PERM" = "bypassPermissions" ]; then
        CODEX_FLAGS="--dangerously-bypass-approvals-and-sandbox"
      else
        CODEX_FLAGS="--full-auto"
      fi
      echo "  codex exec $CODEX_FLAGS ${MODEL:+-m '$MODEL'} \"\$(cat \"\$ptmp\")\" >> '$LOG' 2>&1"
      ;;
    *)
      ARGS="--permission-mode '$PERM'"
      [ -n "$MODEL" ] && ARGS="$ARGS --model '$MODEL'"
      ARGS="$ARGS --output-format '$OUT_FMT'"
      # `claude -p --output-format stream-json` hard-errors without --verbose
      # ("requires --verbose") and the worker dies before its first turn.
      [ "$OUT_FMT" = "stream-json" ] && ARGS="$ARGS --verbose"
      # Optional context hygiene: strip user-level settings/hooks from workers.
      [ -n "$SRC_SET" ] && ARGS="$ARGS --setting-sources '$SRC_SET'"
      [ -n "$MAX_USD" ] && [ "$MAX_USD" != "0" ] && ARGS="$ARGS --max-budget-usd '$MAX_USD'"
      echo "  claude -p \"\$(cat \"\$ptmp\")\" $ARGS >> '$LOG' 2>&1"
      ;;
  esac
  echo "  local rc=\$?"
  echo "  rm -f \"\$ptmp\""
  echo "  return \$rc"
  echo "}"
} > "$SPAWN"
chmod +x "$SPAWN"

# Keep the previous attempt's log (one generation) — it is the only evidence
# of why that attempt died.
if [ -s "$LOG" ]; then mv -f "$LOG" "$LOGDIR/$KEY.log.prev"; fi
: > "$LOG"

if [ "$WMODE" = "staged" ]; then
  # ── staged worker: one fresh headless session per stage group ──────────────
  # Bounds worker context (long tickets never compact mid-pipeline) and gives
  # finer crash/quota resume. The wrapper — not the master — owns the loop, so
  # the worker still outlives the master. Escalates after 2 no-progress legs.
  WRAP="$LOGDIR/$KEY.worker.sh"
  cat > "$WRAP" << WRAPEOF
#!/bin/bash
# generated by maprun-dispatch.sh — staged worker wrapper for $KEY
source '$SPAWN'
OUTCOME='$WT/$OUTCOME_REL'
STATE='$WT/$CHANGE_REL/pipeline-state.md'
# The stage the next leg starts from. The pipeline can leave "Current Stage"
# on the stage it just passed until the next one begins, so the Stage History
# rows are read too: a leg must never be handed a boundary already behind it
# (it would do nothing, twice, and the wrapper would escalate a healthy ticket).
cur_stage() {
  local s
  s=\$(grep -m1 '^- Current Stage:' "\$STATE" 2>/dev/null | grep -o '[0-9][0-9]*' | head -1)
  s=\${s:-0}
  if [ "\$s" -lt 3 ] && grep -qE '^\| *2 *\| *PASSED' "\$STATE" 2>/dev/null; then s=3; fi
  if [ "\$s" -ge 3 ] && [ "\$s" -lt 5 ] && grep -qE '^\| *4 *\| *PASSED' "\$STATE" 2>/dev/null; then s=5; fi
  echo "\$s"
}
noprog=0; legs=0
while :; do
  [ -f "\$OUTCOME" ] && exit 0
  legs=\$((legs+1))
  if [ "\$legs" -gt 12 ]; then
    printf 'ESCALATED\nstaged wrapper: exceeded 12 legs without an outcome\n' > "\$OUTCOME"; exit 0
  fi
  stage=\$(cur_stage)
  pre_log=\$(wc -c < '$LOG' 2>/dev/null); pre_log=\$(( \${pre_log:-0} + 0 ))
  if [ "\$stage" -lt 3 ]; then
    boundary="Stage 2 passes (requirements review clean; unattended auto-approval applies)"
  elif [ "\$stage" -lt 5 ]; then
    boundary="the Stage 4 panel passes and the Reviewed-Diff certificate is recorded"
  else
    boundary="the Stage 6 row is written, SKIPPED-or-PASS (then the findings digest if charted, then the PASSED sentinel per the contract)"
  fi
  legf=\$(mktemp)
  printf '\nTHIS LEG ONLY: continue the pipeline from the stage recorded in pipeline-state.md. STOP and end your session cleanly once %s. If pipeline-state.md shows that point is already behind you when you start, do not stop at once: carry on to the end of the following stage group (1-2, 3-4, 5-6). Do NOT write the outcome sentinel except as rules 7-8 direct (PASSED only after Stage 6; PARKED/ESCALATED/MISBASED whenever their conditions occur, any leg). A fresh session continues from pipeline-state.md after you exit.\n' "\$boundary" > "\$legf"
  run_worker "\$legf"
  rm -f "\$legf"
  [ -f "\$OUTCOME" ] && exit 0
  # A usage-limit death must surface as resumable QUOTA, not a wrapper
  # escalation: exit with NO sentinel so reap's log check classifies it.
  # Only THIS leg's output is scanned — an old quota line must not re-trigger —
  # and only where a CLI error can appear (maprun.py quota-log: the errored
  # result event and stderr lines, never the files and tool results the
  # worker read).
  if python3 '$HOOKS/maprun.py' '$MAP_DIR' quota-log '$LOG' "\$pre_log" >/dev/null 2>&1; then
    exit 0
  fi
  new_stage=\$(cur_stage)
  if [ "\$new_stage" -le "\$stage" ]; then noprog=\$((noprog+1)); else noprog=0; fi
  if [ "\$noprog" -ge 2 ]; then
    printf 'ESCALATED\nstaged wrapper: no stage progress across 2 legs (stage %s)\n' "\$new_stage" > "\$OUTCOME"; exit 0
  fi
done
WRAPEOF
  chmod +x "$WRAP"
  ( nohup bash "$WRAP" >> "$LOG" 2>&1 & echo $! > "$LOGDIR/$KEY.pid" ) </dev/null
else
  # ── session worker: one headless session runs the whole ticket ─────────────
  ( nohup bash -c "source '$SPAWN'; run_worker" >> "$LOG" 2>&1 & echo $! > "$LOGDIR/$KEY.pid" ) </dev/null
fi

# The pid file is written by a backgrounded subshell — under load it can lag
# well past a fixed sleep, and a missing read here would abort dispatch AFTER
# the worker spawned (orphan worker, no state record). Wait for it properly.
PID=""
for _i in 1 2 3 4 5 6 7 8 9 10; do
  [ -s "$LOGDIR/$KEY.pid" ] && { PID="$(cat "$LOGDIR/$KEY.pid")"; break; }
  sleep 1
done
[ -n "$PID" ] || { echo "  ERROR: worker pid never appeared in $LOGDIR/$KEY.pid"; exit 1; }

# Heartbeat: driven by the supervisor, not the agent, so it measures process
# liveness rather than the agent's willingness to report it.
# nohup'd like the worker: the loop has to outlive the tool call that ran this
# script, or every long worker reads as a stale heartbeat.
nohup bash -c 'while kill -0 "$1" 2>/dev/null; do date -u +%s > "$2"; sleep 60; done' \
  maprun-heartbeat "$PID" "$HB" >/dev/null 2>&1 </dev/null &

python3 "$HOOKS/maprun.py" "$MAP_DIR" mark "$KEY" DISPATCHED \
  --pid "$PID" --worktree "$WT" --branch "$BRANCH" --log "$LOG" >/dev/null

echo "  spawned pid $PID → $LOG"

# ── auto-dashboard (best-effort, never fatal) ────────────────────────────────
# Pop a live read-only `watch` TUI in the operator's terminal app when workers
# start. Skipped when: plan sets auto_dashboard=false, MAPRUN_NO_DASHBOARD=1
# (the test suite sets this), CI, no GUI available, or a watch is already
# running for this map (so a 3-worker pass opens ONE window, not three).
open_dashboard() {
  [ "${MAPRUN_NO_DASHBOARD:-0}" = "1" ] && return 0
  [ "${CI:-}" = "1" ] && return 0
  [ "${CI:-}" = "true" ] && return 0
  [ "$(field auto_dashboard)" = "false" ] && return 0
  pgrep -f "maprun.py $MAP_DIR watch" >/dev/null 2>&1 && return 0
  WATCH_CMD="python3 '$HOOKS/maprun.py' '$MAP_DIR' watch"
  if [ "$(uname)" = "Darwin" ] && command -v osascript >/dev/null 2>&1; then
    osascript >/dev/null 2>&1 << OSA
tell application "Terminal"
  activate
  do script "$WATCH_CMD"
end tell
OSA
    echo "  dashboard opened (Terminal window — read-only watch)"
  elif [ -n "${DISPLAY:-}" ]; then
    for T in x-terminal-emulator gnome-terminal konsole xfce4-terminal xterm; do
      command -v "$T" >/dev/null 2>&1 || continue
      case "$T" in
        gnome-terminal) "$T" -- bash -lc "$WATCH_CMD" >/dev/null 2>&1 & ;;
        *)              "$T" -e "bash -lc \"$WATCH_CMD\"" >/dev/null 2>&1 & ;;
      esac
      echo "  dashboard opened ($T — read-only watch)"
      break
    done
  fi
  return 0
}
open_dashboard || true
