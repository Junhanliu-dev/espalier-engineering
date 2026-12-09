# Sourced by every fixtures/<id>/assert.sh. cwd is the project root;
# BASE_SHA is the commit the scenario started from, WORK_DIR its work folder.
# ok / fail print one line each; `finish` exits non-zero when anything failed.
FAILS=0
ok()   { echo "ok    $1"; }
fail() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }
check() {   # check "label" command...   — passes when the command exits 0
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$label"; else fail "$label"; fi
}
finish() { [ "$FAILS" -eq 0 ]; }

# change_dir TYPE — the one change folder of that type (feat|fix) with a state file.
change_dir() {
  local st
  st="$(find "espalier/changes/$1" -mindepth 2 -maxdepth 2 -name pipeline-state.md 2>/dev/null | head -1)"
  [ -n "$st" ] && dirname "$st"
}
state_has() { grep -qE -- "$2" "$1/pipeline-state.md"; }                         # state_has DIR REGEX
row_line()  { grep -nE -- "$2" "$1/pipeline-state.md" | head -1 | cut -d: -f1; }  # line number of the first match
row_after() {   # row_after DIR REGEX_A REGEX_B — a row matching B appears after the first A
  local a b
  a="$(row_line "$1" "$2")"; [ -n "$a" ] || return 1
  # grep, not awk -v: awk rewrites the backslashes of a -v value, so `\|` stops being a literal bar
  b="$(tail -n +"$((a + 1))" "$1/pipeline-state.md" | grep -nE -- "$3" | head -1)"
  [ -n "$b" ]
}
commits_since_base() { git rev-list --count "$BASE_SHA"..HEAD; }
source_untouched()   { git diff --quiet "$BASE_SHA" HEAD -- src test && [ -z "$(git status --porcelain -- src test)" ]; }
tests_pass()         { npm test >/dev/null 2>&1; }
ticked_tasks()       { grep -cE '^## T[0-9]+ .*✓' "$1/tasks.md" 2>/dev/null; }
transcript_has()     { cat "$WORK_DIR"/turn-*.out 2>/dev/null | grep -qE -- "$1"; }
