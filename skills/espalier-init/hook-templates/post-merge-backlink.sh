#!/bin/bash
# ESPALIER_BACKLINK_HOOK v1
# (Legacy marker HARNESS_BACKLINK_HOOK also recognized by /espalier-migrate for
#  v0.3 installs.)
#
# Installed by /espalier-init Phase 9 when user picks "install hook".
# Records squash-merge SHA mappings so /espalier-fix Stage 0 can reverse-look-up
# bugs back to the original change.
#
# Safe to delete to disable. Safe to re-install (idempotent).
# Runs after `git merge` / `git pull`. Detects squash commits (single parent +
# PR-style message), finds source Espalier change by file overlap, appends
# `squashed_to:` row to that change's pipeline-state.md.
# Every commit the merge brought in is examined (ORIG_HEAD..HEAD), not HEAD
# alone: one pull often carries several squash commits, and the ones below the
# tip had no mapping at fix time.

# Find the best-match source change via the SHARED hardened matcher in
# lookup-helpers.sh (whole-path anchored so a.ts never substring-matches
# a.tsx, space-safe, every ERE metachar escaped) — one heuristic, one
# implementation, instead of a second hand-rolled loop that drifts.
# 30 = the candidate age window in days (unchanged behavior).
HELPERS="espalier/hooks/lookup-helpers.sh"
[ -f "$HELPERS" ] || exit 0
. "$HELPERS"

# The commits to examine, newest first: `SHA<TAB>parents<TAB>subject`. git
# sets ORIG_HEAD to the pre-merge tip; without one (or when it is HEAD) only
# HEAD is examined, as before. At most the 50 newest squash-shaped commits
# are matched — a first pull of a long history must not stall the merge.
if git rev-parse --verify --quiet ORIG_HEAD >/dev/null 2>&1 \
   && [ "$(git rev-parse ORIG_HEAD)" != "$(git rev-parse HEAD)" ]; then
  COMMITS=$(git log --pretty='%H%x09%P%x09%s' ORIG_HEAD..HEAD 2>/dev/null)
fi
[ -n "${COMMITS:-}" ] || COMMITS=$(git log -1 --pretty='%H%x09%P%x09%s')

DONE=0
printf '%s\n' "$COMMITS" | while IFS= read -r ROW; do
  [ "$DONE" -lt 50 ] || break
  MERGED_SHA=${ROW%%	*}; ROW=${ROW#*	}
  PARENTS=${ROW%%	*};    MSG=${ROW#*	}
  [ -n "$MERGED_SHA" ] || continue

  # Squash heuristic: exactly one parent + PR-style message
  case "$PARENTS" in ''|*' '*) continue ;; esac
  printf '%s\n' "$MSG" | grep -qE '(Merge pull request #[0-9]+|\(#[0-9]+\)$)' || continue
  DONE=$((DONE + 1))

  _fuzzy_scan "$MERGED_SHA" 30
  [ -n "$FUZZY_SLUG" ] || continue

  BEST_STATE="$FUZZY_BEST_STATE"
  BEST_COUNT="$FUZZY_BEST_COUNT"
  TOTAL_FILES="$FUZZY_TOTAL"

  # Idempotent append
  if ! grep -qF "squashed_to: $MERGED_SHA" "$BEST_STATE"; then
    if ! grep -q "^## Squash Merges" "$BEST_STATE"; then
      cat >> "$BEST_STATE" << EOF

## Squash Merges
| Squashed Into | Date | File Overlap |
|---------------|------|--------------|
EOF
    fi
    echo "| squashed_to: $MERGED_SHA | $(date -u +%Y-%m-%d) | ${BEST_COUNT}/${TOTAL_FILES} files |" >> "$BEST_STATE"

    # Also update reverse-lookup cache if present
    if [ -f "espalier/.commit-index.tsv" ]; then
      SLUG=$(echo "$BEST_STATE" | sed 's|espalier/changes/||; s|/pipeline-state.md||')
      if ! grep -qE "^${MERGED_SHA}	[^	]+	squashed_to	" espalier/.commit-index.tsv; then
        printf '%s\t%s\t%s\t%s\n' "$MERGED_SHA" "$SLUG" "squashed_to" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> espalier/.commit-index.tsv
      fi
    fi
  fi
done

exit 0
