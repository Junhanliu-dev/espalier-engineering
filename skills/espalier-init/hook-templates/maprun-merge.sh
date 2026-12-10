#!/usr/bin/env bash
# maprun-merge.sh — merge one PASSED ticket branch into the integration branch.
#
#   maprun-merge.sh <map-dir> <ticket-key> [--dry-run]
#
# The merge happens in a dedicated integration worktree, never in your working
# checkout — the runner must never touch the tree you have open.
#
# Exit codes:  0 merged   2 conflict (left for a human)   1 error
set -euo pipefail

MAP_DIR="${1:?usage: maprun-merge.sh <map-dir> <ticket-key> [--dry-run]}"
KEY="${2:?ticket key required}"
DRY_RUN="no"; [ "${3:-}" = "--dry-run" ] && DRY_RUN="yes"

MAP_DIR="$(cd "$MAP_DIR" && pwd)"
PLAN="$MAP_DIR/plan/plan.json"
REPO="$(git rev-parse --show-toplevel)"
# Called from inside a ticket worktree (inline mode has the master working
# there), the toplevel is that worktree; the main checkout — the first
# `git worktree list` row — is the one that holds the hooks and the branches.
MAIN_WT="$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
if [ -n "$MAIN_WT" ] && [ "$MAIN_WT" != "$REPO" ] && [ -d "$MAIN_WT/espalier/hooks" ]; then REPO="$MAIN_WT"; fi
[ -f "$PLAN" ] || { echo "merge: no plan.json at $PLAN"; exit 1; }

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
print("" if v is None else v)
PYF
}

SLUG="$(field slug ticket)"
NAME="$(field name ticket)"
INTEGRATION="$(field integration_branch plan)"
BASE="$(field base_branch plan)"

BRANCH="espalier/${SLUG}"

echo "merge: $KEY ($BRANCH → $INTEGRATION)"

if ! git -C "$REPO" show-ref --verify --quiet "refs/heads/$BRANCH"; then
  echo "  ERROR: branch $BRANCH does not exist"; exit 1
fi

if [ "$DRY_RUN" = "yes" ]; then
  # No side effects on a dry run — the integration worktree is NOT created.
  echo "  DRY RUN — would merge $BRANCH into $INTEGRATION"
  git -C "$REPO" log --oneline "$INTEGRATION..$BRANCH" 2>/dev/null | sed 's/^/    /' || true
  exit 0
fi

# Only a ticket the run has classified PASSED is merged (MERGED: a repeat of a
# finished merge, answered below). A call on a DISPATCHED or ESCALATED ticket
# would put half-done work on the integration branch.
STATUS="$(STATE="$MAP_DIR/plan/state.json" KEY="$KEY" python3 -c '
import json, os
try:
    print(json.load(open(os.environ["STATE"]))["tickets"][os.environ["KEY"]]["status"])
except Exception:
    print("")
' 2>/dev/null || true)"
case "$STATUS" in
  PASSED|MERGED|"") ;;
  *) echo "  ERROR: ticket $KEY is $STATUS, not PASSED — nothing merged."
     echo "         Only a ticket that reap classified PASSED is merged."
     exit 1 ;;
esac

IWT="$(bash "$REPO/espalier/hooks/maprun-integration.sh" "$MAP_DIR")"
# A merge left half-done in the integration worktree (a killed pass) makes
# every later checkout and merge fail there. Nothing of value is in it: a
# conflicted merge is always aborted and handed to a human.
if git -C "$IWT" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
  echo "  integration worktree was left mid-merge — aborting that merge first"
  git -C "$IWT" merge --abort
fi
git -C "$IWT" checkout --quiet "$INTEGRATION"

COUNT="$(git -C "$REPO" rev-list --count "$INTEGRATION..$BRANCH")"
if [ "$COUNT" = "0" ]; then
  # Two very different cases look the same here. A re-run after this script
  # already merged the ticket: the integration branch carries its merge
  # commit — done. A branch that never had a commit of its own: the worker
  # reported PASSED with nothing built — merging "nothing" and marking the
  # ticket MERGED would let its dependants build on code that is not there.
  if git -C "$REPO" log --merges --format=%s "$INTEGRATION" 2>/dev/null | grep -qF "merge($KEY): "; then
    echo "  already merged (the integration branch carries merge($KEY)) — nothing to do"
    exit 0
  fi
  echo "  ERROR: $BRANCH has no commits ahead of $INTEGRATION and was never merged —"
  echo "         the ticket reported PASSED with nothing committed. Do NOT mark it MERGED."
  echo "         Re-dispatch it (mark $KEY TODO), or, if it truly needs no code, say so"
  echo "         to the operator and mark it by hand."
  exit 1
fi
echo "  $COUNT commit(s) to merge"

# Explicit identity: the merge commit must not depend on host git config.
MERGE_OUT="$(git -C "$IWT" -c user.email=maprun@espalier -c user.name=maprun \
  merge --no-ff "$BRANCH" -m "merge($KEY): $NAME

Espalier slice $SLUG, stages 1-6 clean.
Merged by the map runner; not pushed." 2>&1)" && { echo "  merged cleanly"; exit 0; }

# ── failed: a real conflict (exit 2) or an operational error (exit 1)? ───────
CONFLICTS="$(git -C "$IWT" diff --name-only --diff-filter=U || true)"
if [ -n "$CONFLICTS" ]; then
  echo "  CONFLICT in:"
  echo "$CONFLICTS" | sed 's/^/    /'
  echo "  aborting merge — this needs a human"
  git -C "$IWT" merge --abort || true
  exit 2
fi
echo "  ERROR: merge failed without conflicts — git said:"
echo "$MERGE_OUT" | sed 's/^/    /' | head -8
git -C "$IWT" merge --abort >/dev/null 2>&1 || true
exit 1
