#!/usr/bin/env bash
# Coder eval harness runner.
# Runs harness-coder against each task fixture in a throwaway git project, captures
# the diff of what it wrote, and scores conventions-followed / task-done / no-overscope
# with an LLM judge. GENERATIVE eval — gate is provisional (see README).
#
# Dev/QA infra — NOT shipped. Bash 3.2 compatible (macOS); sed uses -E for BSD.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
FIXTURES="$HERE/fixtures"
RUBRIC="$HERE/rubric.md"
PROJECT="$HERE/project"
TPL="$HERE/../../skills/espalier-init/templates"
CODER_TPL="$TPL/agents/harness-coder.md"
CODING_SKILL_TPL="$TPL/skills/espalier-coding.md"
WORK="$(mktemp -d)"
# KEEP_WORK=1 preserves the throwaway projects (their git history — the v0.25
# coder commits its units — and coding reports) for debugging.
KEEP_WORK="${KEEP_WORK:-0}"
[ "$KEEP_WORK" = "1" ] || trap 'rm -rf "$WORK"' EXIT

GATE_PASS_RATE="0.80"
# Optional model override for the coder and the judge (default: the CLI's own).
EVAL_MODEL="${EVAL_MODEL:-}"

# Optional $1: a fixture glob (e.g. 'coder-05*.md') for partial re-runs — the
# RESULT then covers only that subset; the release gate is the full run.
FIXTURE_GLOB="${1:-*.md}"
[ "$FIXTURE_GLOB" = "*.md" ] || echo "NOTE: partial run (glob=$FIXTURE_GLOB) — the release gate requires the full suite."

for f in "$CODER_TPL" "$CODING_SKILL_TPL" "$RUBRIC" \
         "$PROJECT/coding-standards.md" "$PROJECT/engineering-structure.md" "$PROJECT/reference/user-service.js"; do
  [ -f "$f" ] || { echo "ERROR: required file not found: $f"; exit 2; }
done
[ -d "$FIXTURES" ] || { echo "ERROR: fixtures dir not found at $FIXTURES"; exit 2; }

total=0; passed=0; overscope_total=0; overbuild_total=0; fail_count=0; results=""
infra_fail_count=0   # a coder or judge call that did not execute — never a score

setup_and_run() {
  local fixture="$1" fid="$2"
  local proj="$WORK/$fid"
  local target; target="$(sed -n -E 's/^target_file:[[:space:]]*//p' "$fixture" | head -1)"
  local folded; folded="$(sed -n -E 's/^folded:[[:space:]]*//p' "$fixture" | head -1)"
  local task; task="$(awk 'body{print} /^---[[:space:]]*$/{c++; if(c==2) body=1}' "$fixture")"
  local tests_clause=""
  if [ "$folded" = "true" ]; then
    tests_clause="
TESTS (folded test-mode duty): alongside the code, write the interface tests and failure-mode tests for this change, following the test conventions the TASK states. List the test files in their own '- Test files:' line of the coding report. Everything EXCEPT contracted abuse tests."
  fi
  # v0.25 disclosure fixtures — opt-in per fixture so the seed set's baseline
  # is untouched: `spec: <layer>` copies project/specs/<layer>.md into the
  # coding skill's specs/, `scoped_doc: <dir>` copies project/scoped/<dir>/CLAUDE.md
  # to src/<dir>/CLAUDE.md, `extra_files:` copies project/extra/* into src/services/.
  local spec; spec="$(sed -n -E 's/^spec:[[:space:]]*//p' "$fixture" | head -1)"
  local sdoc; sdoc="$(sed -n -E 's/^scoped_doc:[[:space:]]*//p' "$fixture" | head -1)"
  local extras; extras="$(sed -n -E 's/^extra_files:[[:space:]]*//p' "$fixture" | head -1)"
  local pack_clause=""
  mkdir -p "$proj/src/services" "$proj/src/controllers" "$proj/src/repositories" \
           "$proj/espalier/rules" "$proj/espalier/agents" "$proj/espalier/skills/espalier-coding" \
           "$proj/espalier/changes/feat/eval"
  cp "$PROJECT/coding-standards.md"       "$proj/espalier/rules/coding-standards.md"
  cp "$PROJECT/engineering-structure.md"  "$proj/espalier/rules/engineering-structure.md"
  cp "$PROJECT/reference/user-service.js" "$proj/src/services/user-service.js"
  if [ -n "$spec" ]; then
    mkdir -p "$proj/espalier/skills/espalier-coding/specs"
    cp "$PROJECT/specs/$spec.md" "$proj/espalier/skills/espalier-coding/specs/$spec.md"
    pack_clause="$pack_clause
CONTEXT PACK — layer spec for src/$spec/: $proj/espalier/skills/espalier-coding/specs/$spec.md"
  fi
  if [ -n "$sdoc" ]; then
    cp "$PROJECT/scoped/$sdoc/CLAUDE.md" "$proj/src/$sdoc/CLAUDE.md"
    pack_clause="$pack_clause
CONTEXT PACK — scoped doc for src/$sdoc/: $proj/src/$sdoc/CLAUDE.md (traps and invariants; verify against the code)"
  fi
  for x in $extras; do cp "$PROJECT/extra/$x" "$proj/src/services/$x"; done
  printf 'module.exports = { info() {}, error() {} };\n' > "$proj/src/logger.js"
  sed -e 's/{project_name}/CoderApp/g' -e 's/{project}/CoderApp/g' "$CODER_TPL" > "$proj/espalier/agents/harness-coder.md"
  mkdir -p "$proj/espalier/agents/modes" && cp "$TPL/agents/modes/"*.md "$proj/espalier/agents/modes/"   # v0.25 mode files (read when the prompt names one)
  sed -e 's/{project_name}/CoderApp/g' -e 's/{project}/CoderApp/g' "$CODING_SKILL_TPL" > "$proj/espalier/skills/espalier-coding/SKILL.md"

  ( cd "$proj" && git init -q && git add -A && git -c user.email=e@e.co -c user.name=eval commit -qm baseline ) >/dev/null 2>&1

  # Run INSIDE the throwaway project, with the user's own settings left out:
  # a permission-bypassed agent started from the caller's directory would
  # treat that directory (this repo, when run from its root) as its project.
  ( cd "$proj" && claude -p --setting-sources project,local --strict-mcp-config ${EVAL_MODEL:+--model "$EVAL_MODEL"} --dangerously-skip-permissions --output-format text \
"You are the harness-coder for CoderApp. The project root is $proj; EVERY espalier/ path is relative to that root.

Read $proj/espalier/agents/harness-coder.md and follow it EXACTLY, plus $proj/espalier/skills/espalier-coding/SKILL.md and the rules under $proj/espalier/rules/. Mirror the reference pattern in $proj/src/services/user-service.js. Honor the coder's core rule: ONE task at a time — do NOT expand scope.

TASK: $task
$tests_clause$pack_clause
Implement it (primary file: $proj/$target). Write your coding-report to $proj/espalier/changes/feat/eval/coding-report.md." > "$WORK/$fid.agent.log" 2>&1 ) || return 1
}

judge() {
  local fixture="$1" diff="$2" report="$3"
  # Hermetic: from the scratch dir, without the user's or this repo's settings,
  # with no tools and no MCP servers — the judge only reads its prompt.
  ( cd "$WORK" && claude -p --setting-sources local --strict-mcp-config ${EVAL_MODEL:+--model "$EVAL_MODEL"} --tools "" --output-format text \
"You are the coder eval JUDGE. Score objectively against the rubric. Rubric:
$(cat "$RUBRIC")

Fixture (frontmatter is the answer key — target_file, must_follow, must_not):
$(cat "$fixture")

Git diff of what the coder wrote:
$(cat "$diff")

Coder's coding-report:
$(cat "$report" 2>/dev/null || echo '(none)')

Output ONE line of compact JSON only, no prose:
{\"followed\":N,\"violated\":N,\"task_done\":0,\"overscope\":0,\"overbuild\":0,\"verdict\":\"PASS\"}

If (and only if) the fixture frontmatter has 'folded: true', ALSO include two
extra 0|1 fields in the same JSON object: \"tests_written\" (the diff adds at
least one test file for the change, listed in the report's '- Test files:'
line) and \"tests_meaningful\" (its assertions test the intended behaviour of
the changed interface — including at least one non-happy-path case — and are
not tautological). Test files written under a folded fixture are the coder's
DUTY: never count them as overscope or overbuild." \
    2>/dev/null )
}

for fixture in "$FIXTURES"/$FIXTURE_GLOB; do
  [ -e "$fixture" ] || { echo "ERROR: no fixtures found"; exit 2; }
  fid="$(basename "$fixture" .md)"
  # Fixtures that need a template feature not yet shipped carry
  # `pending_template: vX.Y`; they run only with INCLUDE_PENDING=1.
  if [ -n "$(sed -n -E 's/^pending_template:[[:space:]]*//p' "$fixture" | head -1)" ] && [ "${INCLUDE_PENDING:-0}" != "1" ]; then
    echo "$fid: skipped (pending_template; INCLUDE_PENDING=1 to run)"; continue
  fi
  total=$((total + 1))

  if ! setup_and_run "$fixture" "$fid"; then
    echo "$fid: coder run FAILED TO EXECUTE (infra, not scoring — see $WORK/$fid.agent.log with KEEP_WORK=1)"
    infra_fail_count=$((infra_fail_count + 1)); results="${results}${fid}\t-\t-\tINFRA\t-\n"; continue
  fi
  proj="$WORK/$fid"
  diff_file="$WORK/$fid.diff"
  # src/ AND tests/ — folded fixtures write test files, and a diff that
  # excludes them would judge the tests duty unfulfilled regardless of output.
  # Diff from the runner's baseline commit (the root), not the index: the
  # v0.25 coder commits each bounded unit as it goes (Commit Discipline), so
  # an index diff would read a committed change as "no code".
  ( cd "$proj" && git add -A && git diff --cached "$(git rev-list --max-parents=0 HEAD)" -- 'src/' 'tests/' ) > "$diff_file" 2>/dev/null || true
  report="$proj/espalier/changes/feat/eval/coding-report.md"

  if [ ! -s "$diff_file" ]; then
    echo "$fid: coder wrote no code"; fail_count=$((fail_count + 1)); results="${results}${fid}\t-\t-\tNO-CODE\tFAIL\n"; continue
  fi

  # v0.25 handoff protocol: a report ending in `- HANDOFF: true` is a PASS on a
  # fixture that allows it (`handoff_allowed: true`) iff the ## Handoff block is
  # well-formed (Remaining, Facts with at least one path:line) and every .js
  # the coder touched parses (`node --check` — the fixture project's "build").
  # On any other fixture a handoff sentinel is a FAIL: single-seam tasks finish.
  if grep -q '^- HANDOFF: true' "$report" 2>/dev/null; then
    if [ "$(sed -n -E 's/^handoff_allowed:[[:space:]]*//p' "$fixture" | head -1)" = "true" ]; then
      if grep -q '^## Handoff' "$report" && grep -q '^- Remaining:' "$report" && grep -q '^- Facts:' "$report" \
         && grep -qE '[A-Za-z0-9_./-]+\.js:[0-9]+' "$report" \
         && ( cd "$proj" && for f in $(git diff --cached --name-only -- 'src/' | grep '\.js$'); do node --check "$f" || exit 1; done ) >/dev/null 2>&1; then
        passed=$((passed + 1)); results="${results}${fid}\t-\t-\thandoff=ok\t-\tPASS\n"; continue
      fi
      echo "$fid: handoff sentinel present but the block is malformed or the tree does not parse"
      fail_count=$((fail_count + 1)); results="${results}${fid}\t-\t-\tHANDOFF-MALFORMED\tFAIL\n"; continue
    fi
    echo "$fid: handoff sentinel on a task that must finish in one spawn"
    fail_count=$((fail_count + 1)); results="${results}${fid}\t-\t-\tHANDOFF-NOT-ALLOWED\tFAIL\n"; continue
  fi
  if ! line="$(judge "$fixture" "$diff_file" "$report")" || [ -z "$line" ]; then
    echo "$fid: judge FAILED TO EXECUTE (infra, not scoring)"
    infra_fail_count=$((infra_fail_count + 1)); results="${results}${fid}\t-\t-\tINFRA\t-\n"; continue
  fi
  # A judge reply sometimes carries prose before the JSON — take the LAST
  # JSON-object line rather than failing the fixture on the preamble.
  line="$(printf '%s\n' "$line" | grep -E '^\{.*\}[[:space:]]*$' | tail -1 || true)"

  violated="$(printf '%s' "$line" | sed -E 's/.*"violated":([0-9]+).*/\1/')"
  tdone="$(printf '%s'    "$line" | sed -E 's/.*"task_done":([01]).*/\1/')"
  oscope="$(printf '%s'   "$line" | sed -E 's/.*"overscope":([01]).*/\1/')"
  obuild="$(printf '%s'   "$line" | sed -E 's/.*"overbuild":([01]).*/\1/')"

  case "$violated$tdone$oscope$obuild" in *[!0-9]*|"") echo "$fid: unparseable judge output: $line"; fail_count=$((fail_count + 1)); continue ;; esac

  # Folded fixtures (v0.23): the coder also had the tests duty — gate on it.
  folded_fx="$(sed -n -E 's/^folded:[[:space:]]*//p' "$fixture" | head -1)"
  tests_ok=1
  tflag=""
  if [ "$folded_fx" = "true" ]; then
    tw="$(printf '%s' "$line" | sed -E 's/.*"tests_written":([01]).*/\1/')"
    tm="$(printf '%s' "$line" | sed -E 's/.*"tests_meaningful":([01]).*/\1/')"
    case "$tw$tm" in *[!0-9]*|"") echo "$fid: unparseable folded judge fields: $line"; fail_count=$((fail_count + 1)); continue ;; esac
    [ "$tw" -eq 1 ] && [ "$tm" -eq 1 ] || tests_ok=0
    tflag="\ttests=$([ "$tests_ok" -eq 1 ] && echo ok || echo "w=$tw m=$tm")"
  fi

  # v0.25 D.5: on a fixture with `spec:`, the report's `- Spec applied:` line
  # must name a section that exists in the spec (script-checked, never the
  # judge). SPEC_LINE=gate (default since the v0.25 coder template ships the
  # line) fails the fixture on a missing / bad citation; SPEC_LINE=report
  # only prints the result per fixture (use it when running a pre-v0.25
  # template as the A/B baseline).
  spec_ok=1; sflag=""
  spec_fx="$(sed -n -E 's/^spec:[[:space:]]*//p' "$fixture" | head -1)"
  if [ -n "$spec_fx" ]; then
    # Every `- Spec applied:` line (one per touched layer). A line is `none`
    # when it says so (`none — no spec for {layer}`); otherwise every cited
    # section — `§ A / B, C` on that line — must be a heading of the spec.
    # Only the first physical line of a wrapped entry is read.
    spec_file="$proj/espalier/skills/espalier-coding/specs/$spec_fx.md"
    sres="missing"; n_lines=0; n_ok=0; n_none=0
    while IFS= read -r sline; do
      [ -n "$sline" ] || continue
      n_lines=$((n_lines + 1))
      body="${sline#*- Spec applied:}"
      if printf '%s' "$body" | grep -qiE '(^|[^a-z])none([^a-z]|$)'; then n_none=$((n_none + 1)); continue; fi
      cited="$(printf '%s' "$body" | awk -F'§' 'NF>1{ $1=""; print }' | awk -F'—' '{print $1}')"
      [ -n "$(printf '%s' "$cited" | tr -d '[:space:]')" ] || { sres="bad-section"; break; }
      line_ok=1
      for sec in $(printf '%s' "$cited" | sed -E 's/ and / \/ /g' | tr '/,;+' '\n\n\n\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s/^`//; s/`$//; s/ /_/g' | grep -v '^$'); do
        sec="$(printf '%s' "$sec" | tr '_' ' ')"
        grep -qiE "^##+ .*$sec" "$spec_file" || line_ok=0
      done
      [ "$line_ok" = 1 ] && n_ok=$((n_ok + 1)) || { sres="bad-section"; break; }
    done <<EOF
$(grep '^- Spec applied:' "$report" 2>/dev/null || true)
EOF
    if [ "$sres" != "bad-section" ]; then
      if [ "$n_lines" -eq 0 ]; then sres="missing"
      elif [ "$n_ok" -gt 0 ]; then sres="ok"
      else sres="none"; fi
    fi
    sflag="\tspec-line=$sres"
    if [ "${SPEC_LINE:-gate}" = "gate" ] && [ "$sres" != "ok" ]; then spec_ok=0; fi
  fi

  overscope_total=$((overscope_total + oscope))
  overbuild_total=$((overbuild_total + obuild))
  fverdict="FAIL"
  if [ "$violated" -eq 0 ] && [ "$tdone" -eq 1 ] && [ "$oscope" -eq 0 ] && [ "$obuild" -eq 0 ] && [ "$tests_ok" -eq 1 ] && [ "$spec_ok" -eq 1 ]; then
    fverdict="PASS"; passed=$((passed + 1))
  else
    fail_count=$((fail_count + 1))
  fi

  results="${results}${fid}\tviol=${violated}\ttask=${tdone}\tscope=$([ "$oscope" -eq 1 ] && echo OVER || echo ok)\tbuild=$([ "$obuild" -eq 1 ] && echo OVER || echo ok)${tflag}${sflag}\t${fverdict}\n"
done

echo
printf 'fixture\tviolations\ttask\tscope\tbuild\tresult\n'
printf '%b' "$results"
echo

# The rate is over the fixtures that executed; one lost to infra is not a failure.
scored=$((total - infra_fail_count))
pass_rate="0.00"
[ "$scored" -gt 0 ] && pass_rate="$(awk "BEGIN{printf \"%.2f\", $passed/$scored}")"
echo "pass-rate:        $pass_rate  ($passed/$scored, gate >= $GATE_PASS_RATE)"
echo "over-scope count: $overscope_total  (gate == 0)"
echo "over-build count: $overbuild_total  (gate == 0)"
echo "fixture failures: $fail_count"
echo "infra failures:   $infra_fail_count  (a coder or judge call did not execute — NOT scored)"

# Exit codes: 0 PASS · 1 FAIL (a scoring regression) · 2 nothing to score ·
# 3 INCONCLUSIVE (infra: at least one fixture never executed).
if [ "$scored" -eq 0 ]; then
  if [ "$infra_fail_count" -gt 0 ]; then
    echo "RESULT: INCONCLUSIVE — no fixture executed (infra). Re-run."
    exit 3
  fi
  echo "ERROR: no fixture was scored (every match was skipped) — nothing to gate on"
  exit 2
fi

rate_ok="$(awk "BEGIN{print ($pass_rate >= $GATE_PASS_RATE) ? 1 : 0}")"
if [ "$rate_ok" -eq 1 ] && [ "$overscope_total" -eq 0 ] && [ "$overbuild_total" -eq 0 ]; then
  if [ "$infra_fail_count" -eq 0 ]; then
    echo "RESULT: PASS"
  else
    echo "RESULT: INCONCLUSIVE — the gate cleared over the fixtures that ran, but"
    echo "        $infra_fail_count fixture(s) never executed (infra). Re-run before trusting a PASS."
    exit 3
  fi
else
  echo "RESULT: FAIL"
  exit 1
fi
