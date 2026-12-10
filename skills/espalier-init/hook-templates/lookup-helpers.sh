#!/bin/bash
# Reverse-lookup helpers for /espalier-fix Stage 0.
# Sourced (not executed) by the skill. bash 3.2+ or zsh — the functions use
# arrays, so this is not POSIX sh.
#
# Provides:
#   _push_entry slug sha role lookup   — accumulate per-frame caused_by entries
#   _push_note_entry "<text>"          — append a `- note: ...` overflow row
#   _dedupe_entries_preserve_primary   — drop dup slugs; primary wins over call_path
#   _fuzzy_file_overlap_match <sha>    — fuzzy slug lookup by file-overlap heuristic
#   _cache_append sha slug kind        — idempotent write to espalier/.commit-index.tsv
#   _maybe_warn_slow_scan <start_ns>   — warn (and maybe auto-build cache) if scan exceeded threshold
#   _prompt_user_for_merge_decision    — fix-time fallback prompt (decision = ask-later)

# zsh (the Claude Code Bash tool on macOS runs the skill's snippets in zsh):
# re-source this file once under `emulate sh`, so every function below is
# defined with sh emulation "sticky" — inside them arrays index from 0 and an
# unmatched glob stays a literal instead of aborting, as under bash. Without
# it _dedupe_entries_preserve_primary read its arrays one slot off. The
# caller's own shell options are untouched. bash never enters this block.
if [ -n "${ZSH_VERSION:-}" ] && [ -z "${_LH_ZSH_SH:-}" ]; then
  eval '_lh_self=${(%):-%x}'
  if [ -r "$_lh_self" ]; then
    _LH_ZSH_SH=1; emulate sh -c '. "$_lh_self"'; _lh_rc=$?
    unset _LH_ZSH_SH _lh_self
    return $_lh_rc
  fi
fi

# Per-fix accumulators. Caller must reset these before Stage 0.
ENTRIES_SLUG=()
ENTRIES_SHA=()
ENTRIES_ROLE=()
ENTRIES_LOOKUP=()
ENTRIES_NOTES=()

_push_entry() {
  ENTRIES_SLUG+=("$1")
  ENTRIES_SHA+=("$2")
  ENTRIES_ROLE+=("$3")
  ENTRIES_LOOKUP+=("$4")
}

_push_note_entry() {
  ENTRIES_NOTES+=("$1")
}

# Dedupe by slug, preserving "primary" over "call_path" when both exist.
# Same-slug-same-role duplicates resolved by keeping the earlier occurrence.
# Operates in place on the ENTRIES_* arrays.
#
# O(N²) worst case (nested loop with early-break) — fine at the Stage 0 fan-out
# cap of 5. C-style for loops + cached array accesses keep per-call overhead under 1ms.
_dedupe_entries_preserve_primary() {
  local -a OUT_SLUG=() OUT_SHA=() OUT_ROLE=() OUT_LOOKUP=()
  local i j keep n=${#ENTRIES_SLUG[@]}
  local i_slug i_role j_slug j_role

  for ((i = 0; i < n; i++)); do
    i_slug="${ENTRIES_SLUG[$i]}"
    i_role="${ENTRIES_ROLE[$i]}"
    keep="yes"
    for ((j = 0; j < n; j++)); do
      [ "$i" = "$j" ] && continue
      j_slug="${ENTRIES_SLUG[$j]}"
      [ "$i_slug" != "$j_slug" ] && continue
      j_role="${ENTRIES_ROLE[$j]}"

      # Drop this entry if:
      #   (a) we are call_path and there's a primary for the same slug, OR
      #   (b) same role and we are the later occurrence (i > j).
      if { [ "$i_role" = "call_path" ] && [ "$j_role" = "primary" ]; } \
         || { [ "$i_role" = "$j_role" ] && [ "$i" -gt "$j" ]; }; then
        keep="no"; break
      fi
    done
    if [ "$keep" = "yes" ]; then
      OUT_SLUG+=("$i_slug")
      OUT_SHA+=("${ENTRIES_SHA[$i]}")
      OUT_ROLE+=("$i_role")
      OUT_LOOKUP+=("${ENTRIES_LOOKUP[$i]}")
    fi
  done

  ENTRIES_SLUG=("${OUT_SLUG[@]}")
  ENTRIES_SHA=("${OUT_SHA[@]}")
  ENTRIES_ROLE=("${OUT_ROLE[@]}")
  ENTRIES_LOOKUP=("${OUT_LOOKUP[@]}")
}

# _fuzzy_scan SHA [MAX_AGE_DAYS] — core of the fuzzy overlap heuristic: find
# the Espalier change whose Commits table has the largest overlap of file
# paths with this SHA's tree. Threshold 50%. Sets globals (no stdout):
#   FUZZY_SLUG        slug ("feat/foo") or "" when below threshold
#   FUZZY_BEST_STATE  matched pipeline-state.md path or ""
#   FUZZY_BEST_COUNT  matched-file count of the winner
#   FUZZY_TOTAL       file count of the SHA's tree
# MAX_AGE_DAYS (optional) skips candidates whose state file is older — the
# post-merge backlink hook passes 30 so ancient changes never steal a match.
#
# One grep per changed file over EVERY candidate state file (`grep -l` names
# the ones that hold the path), not one grep and one sed per (state file ×
# changed file): 60 changes × a 40-file commit was 7,200 processes.
_fuzzy_scan() {
  local SHA="$1" MAX_AGE_DAYS="${2:-}"
  local FILES BEST_STATE="" BEST_COUNT=0 TOTAL THRESHOLD pat state
  local NOW MTIME AGE_DAYS CANDS="" HITS="" OS BEST
  FUZZY_SLUG=""
  FUZZY_BEST_STATE=""
  FUZZY_BEST_COUNT=0
  FUZZY_TOTAL=0

  FILES=$(git diff-tree --no-commit-id --name-only -r "$SHA" 2>/dev/null)
  [ -z "$FILES" ] && return 0
  NOW=$(date +%s)
  OS=$(uname)

  # The candidates, in glob order (the order that breaks a tie: first wins).
  for state in espalier/changes/*/*/pipeline-state.md; do
    [ -f "$state" ] || continue
    case "$state" in *_template*) continue ;; esac

    if [ -n "$MAX_AGE_DAYS" ]; then
      if [ "$OS" = "Darwin" ]; then
        MTIME=$(stat -f %m "$state" 2>/dev/null)
      else
        MTIME=$(stat -c %Y "$state" 2>/dev/null)
      fi
      [ -z "$MTIME" ] && continue
      AGE_DAYS=$(( (NOW - MTIME) / 86400 ))
      [ "$AGE_DAYS" -gt "$MAX_AGE_DAYS" ] && continue
    fi
    CANDS="$CANDS$state
"
  done

  if [ -n "$CANDS" ]; then
    # while-read (not `for f in $FILES`) so paths with spaces stay whole.
    # Match a whole-path token in a Commits-table cell, not a bare substring —
    # else `a.ts` spuriously matches `a.tsx` / `dir/a.ts.map` and inflates overlap.
    # The sed class escapes EVERY ERE metachar — including ()+?{}| — so a path
    # like app/(dashboard)/page.tsx matches itself, not a regex group.
    HITS=$(printf '%s\n' "$FILES" | sed 's/[.[\*^$()+?{}|/]/\\&/g' | while IFS= read -r pat; do
      [ -z "$pat" ] && continue
      printf '%s' "$CANDS" | tr '\n' '\0' \
        | xargs -0 grep -lE -e "(^|[^[:alnum:]_./-])${pat}([^[:alnum:]_./-]|\$)" -- /dev/null 2>/dev/null
    done)
    # Hits per candidate; the first candidate with the highest count wins.
    BEST=$( { printf '%s' "$CANDS"; printf '\n%s\n' "$HITS"; } | awk '
      !split_seen && $0 == "" { split_seen = 1; next }
      !split_seen { order[++n] = $0; next }
      { hits[$0]++ }
      END {
        best = 0
        for (i = 1; i <= n; i++) if (hits[order[i]] + 0 > best) { best = hits[order[i]] + 0; state = order[i] }
        if (best > 0) print best "\t" state
      }')
    if [ -n "$BEST" ]; then
      BEST_COUNT=${BEST%%	*}
      BEST_STATE=${BEST#*	}
    fi
  fi

  TOTAL=$(echo "$FILES" | wc -l | tr -d ' ')
  THRESHOLD=$(( (TOTAL + 1) / 2 ))
  FUZZY_TOTAL=$TOTAL
  if [ "$BEST_COUNT" -ge "$THRESHOLD" ] && [ -n "$BEST_STATE" ]; then
    FUZZY_BEST_STATE=$BEST_STATE
    FUZZY_BEST_COUNT=$BEST_COUNT
    FUZZY_SLUG=$(echo "$BEST_STATE" | sed 's|espalier/changes/||; s|/pipeline-state.md||')
  fi
}

# Fuzzy: stdout wrapper around _fuzzy_scan — slug ("feat/foo") or empty string.
# Used by the /espalier-fix Stage 0 Layer 3 fallback when no squash hook
# recorded the mapping. Optional second arg = MAX_AGE_DAYS (see _fuzzy_scan).
_fuzzy_file_overlap_match() {
  _fuzzy_scan "$1" "${2:-}"
  [ -n "$FUZZY_SLUG" ] && echo "$FUZZY_SLUG"
  return 0
}

# Append one row to reverse-lookup cache, idempotent (skip if SHA+kind already present).
_cache_append() {
  local SHA="$1" SLUG="$2" KIND="$3"
  local CACHE="espalier/.commit-index.tsv"

  [ -z "$SHA" ] || [ -z "$SLUG" ] && return 0
  [ ! -f "$CACHE" ] && touch "$CACHE"

  grep -qE "^${SHA}	[^	]+	${KIND}	" "$CACHE" 2>/dev/null && return 0
  printf '%s\t%s\t%s\t%s\n' "$SHA" "$SLUG" "$KIND" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$CACHE"
}

# Warn if scan exceeded threshold; auto-build cache on first cold trigger.
# Argument: scan start time. Format depends on platform — caller used:
#   START=$(date +%s%N 2>/dev/null || date +%s)
# We tolerate both ns (Linux) and second (BSD) resolutions.
_maybe_warn_slow_scan() {
  local START="$1"
  local END THRESHOLD_MS DURATION_MS CHANGE_COUNT

  # ESPALIER_CACHE_THRESHOLD_MS preferred; HARNESS_CACHE_THRESHOLD_MS honored for legacy callers.
  THRESHOLD_MS="${ESPALIER_CACHE_THRESHOLD_MS:-${HARNESS_CACHE_THRESHOLD_MS:-1000}}"
  [ "$THRESHOLD_MS" = "0" ] && return 0

  END=$(date +%s%N 2>/dev/null || date +%s)

  # Strip any literal "%N" (BSD date doesn't support %N — returns "1715000000%N").
  # After strip, values are either:
  #   ns precision  → 19 digits (Linux GNU date)
  #   s precision   → 10 digits (BSD/macOS or fallback `date +%s`)
  START=$(echo "$START" | sed 's/[^0-9]//g')
  END=$(echo   "$END"   | sed 's/[^0-9]//g')

  if [ "${#START}" -ge 16 ]; then
    # nanosecond precision — divide by 1e6 to get ms
    DURATION_MS=$(( (END - START) / 1000000 ))
  else
    # second precision — multiply by 1000 to get ms
    DURATION_MS=$(( (END - START) * 1000 ))
  fi

  [ "$DURATION_MS" -lt "$THRESHOLD_MS" ] && return 0

  CHANGE_COUNT=$(find espalier/changes -mindepth 3 -maxdepth 3 -name pipeline-state.md 2>/dev/null | wc -l | tr -d ' ')
  echo "WARNING: reverse-lookup scan took ${DURATION_MS}ms across ${CHANGE_COUNT} changes." >&2

  if [ ! -f "espalier/.commit-index.tsv" ]; then
    echo "Building reverse-lookup cache automatically (one-time)..." >&2
    if [ -x "espalier/hooks/rebuild-commit-index.sh" ]; then
      bash espalier/hooks/rebuild-commit-index.sh
      echo "Cache built. Future lookups will be O(1)." >&2
    else
      echo "Cache builder not found at espalier/hooks/rebuild-commit-index.sh — skipping auto-build." >&2
    fi
  else
    echo "Cache exists but scan still triggered (likely missed entries). Consider:" >&2
    echo "  /espalier-fix --rebuild-index   # full rebuild from pipeline-state.md files" >&2
  fi
}

# Fix-time prompt (only fires when DECISION=ask-later). Writes user's choice
# to espalier/.merge-hook-decision, then caller re-reads + re-loops the SHA.
# This is the rescue path for when init-time decision was deferred. After this
# fires once, all future invocations are silent.
_prompt_user_for_merge_decision() {
  cat >&2 << 'EOF'

Heads up — first fix in this repo. Need to decide one thing.

This repo's merge strategy affects bug-to-commit traceability.

Options (write your choice to espalier/.merge-hook-decision):

  not-needed    — Repo uses rebase or merge-commit; SHAs preserved on main
  installed     — Install post-merge git hook to record squash mappings (recommended for squash repos)
  fuzzy-allowed — No hook; allow fuzzy file-overlap match at fix-time
  skip-only     — No hook, no fuzzy; mark unknown_squash and continue (safest)
  never-ask     — Same as skip-only, silent forever

EOF

  # In an interactive skill, the orchestrator calls this and then uses
  # AskUserQuestion to capture the choice. In a non-interactive run, default
  # to skip-only to avoid hanging. ESPALIER_NONINTERACTIVE preferred;
  # HARNESS_NONINTERACTIVE honored for legacy callers.
  if [ -z "${ESPALIER_NONINTERACTIVE:-${HARNESS_NONINTERACTIVE:-}}" ]; then
    # Placeholder — actual espalier-fix skill uses AskUserQuestion and writes the file.
    # If you're running this directly, edit the decision file by hand:
    #   echo "fuzzy-allowed" > espalier/.merge-hook-decision
    :
  else
    echo "skip-only" > espalier/.merge-hook-decision
    echo "Non-interactive mode: defaulted to skip-only." >&2
  fi
}
