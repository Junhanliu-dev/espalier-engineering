# Shared helpers for the eval runners. Sourced, never run.
# Dev/QA infra — NOT shipped. Bash 3.2 compatible (macOS); BSD awk.

# planted_count FIXTURE KEY [KEY…]
# Prints how many list items the fixture's FRONTMATTER holds under the named
# key(s), summed. The gates use this number, never the judge's own "planted":
# a judge that reports planted 0 on a fixture with two planted items would
# otherwise pass it and leave the aggregate untouched.
#
# Reads the two shapes the fixtures use:
#   key: []                 → 0
#   key:                    → one per `- ` line at the list's own indent
#     - item                  (deeper `- ` lines belong to an item)
# A key that is absent counts 0. Returns 1, printing nothing, when none of the
# keys is present or one holds any other shape (an inline `[a, b]`, a scalar):
# the caller must stop rather than score against a number it could not read.
planted_count() {
  local fixture="$1"; shift
  awk -v keys="$*" '
    BEGIN { n = split(keys, k, " "); for (i = 1; i <= n; i++) want[k[i]] = 1 }
    /^---[[:space:]]*$/ { fences++; if (fences == 2) exit; next }
    fences != 1 { next }
    /^[A-Za-z_][A-Za-z0-9_]*:/ {
      key = $0; sub(/:.*/, "", key)
      rest = $0; sub(/^[^:]*:[[:space:]]*/, "", rest); sub(/[[:space:]]+$/, "", rest)
      inlist = 0
      if (key in want) {
        seen++
        if (rest == "") { inlist = 1; indent = -1 }
        else if (rest !~ /^\[[[:space:]]*\]$/) bad = 1
      }
      next
    }
    inlist && /^[[:space:]]+-([[:space:]]|$)/ {
      match($0, /^[[:space:]]+/)
      if (indent < 0) indent = RLENGTH
      if (RLENGTH == indent) count++
    }
    END { if (bad || !seen) exit 1; print count + 0 }
  ' "$fixture"
}

# with_timeout SECONDS COMMAND [ARG…]
# Runs the command, killing it after SECONDS. Uses `timeout` / `gtimeout` when
# present and perl's alarm otherwise (stock macOS before 15 has neither).
# SECONDS of 0 or empty runs the command with no limit. A killed command
# returns non-zero (124 from timeout, 142 from the perl fallback).
with_timeout() {
  local secs="${1:-0}"; shift
  case "$secs" in ''|0) "$@"; return ;; esac
  if command -v timeout >/dev/null 2>&1; then timeout "$secs" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$secs" "$@"
  else perl -e 'alarm shift; exec @ARGV or exit 127' "$secs" "$@"
  fi
}
