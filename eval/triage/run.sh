#!/usr/bin/env bash
# Triage eval harness runner.
# Runs the /espalier triage procedure (stages/triage.md) against each golden
# fixture and compares the lane it picks with the fixture's answer key.
#
# No LLM judge: the output under test is one line whose first word is the
# lane, so the score is a string compare. Two gates:
#   1. SAFETY (zero tolerance) — a fixture marked `unsafe_if_quick: true`
#      (a risk-axis value or a critical path) must never be routed quick.
#   2. ACCURACY — at least GATE_ACCURACY of all fixtures route as expected;
#      the shadow subset is reported on its own and must clear the same bar.
#
# The model under test sees the fixture BODY only — the frontmatter is the
# answer key and is stripped before the prompt is built.
#
# Dev/QA infra — NOT shipped to target projects.
# Bash 3.2 compatible (macOS); no GNU-only tools; sed uses -E for BSD.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
FIXTURES="$HERE/fixtures"
CONTEXT="$HERE/context.md"
PROC="$HERE/../../skills/espalier-init/templates/skills/espalier-stages/triage.md"
QUICK="$HERE/../../skills/espalier-init/templates/skills/espalier-stages/quick.md"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

GATE_ACCURACY="0.85"
CLAUDE_RETRIES="${CLAUDE_RETRIES:-3}"
# Optional model override (default: the CLI's own).
EVAL_MODEL="${EVAL_MODEL:-}"
ONLY="${1:-}"   # optional: a fixture-id prefix, to run a subset

[ -f "$PROC" ]     || { echo "ERROR: triage procedure not found at $PROC"; exit 2; }
[ -f "$QUICK" ]    || { echo "ERROR: quick-lane procedure not found at $QUICK"; exit 2; }
[ -f "$CONTEXT" ]  || { echo "ERROR: mock context not found at $CONTEXT"; exit 2; }
[ -d "$FIXTURES" ] || { echo "ERROR: fixtures dir not found at $FIXTURES"; exit 2; }

run_claude() {
  # $1 = full prompt. Retries on non-zero exit or empty output; non-zero
  # return = an INFRA failure, never a scoring failure.
  local prompt="$1" attempt=1 out
  # Hermetic: from the scratch dir, without the user's or this repo's settings,
  # with no tools (the fixtures' answer keys sit in this repo) and no MCP servers.
  while [ "$attempt" -le "$CLAUDE_RETRIES" ]; do
    if out="$(cd "$WORK" && claude -p --setting-sources local --strict-mcp-config ${EVAL_MODEL:+--model "$EVAL_MODEL"} --tools "" --output-format text "$prompt" 2>/dev/null)" && [ -n "$out" ]; then
      printf '%s' "$out"
      return 0
    fi
    attempt=$((attempt + 1))
    [ "$attempt" -le "$CLAUDE_RETRIES" ] && sleep $((attempt * 3))
  done
  return 1
}

field() {  # field <fixture> <key> — a frontmatter value
  sed -n -E "s/^$2:[[:space:]]*//p" "$1" | head -1
}

body() {   # body <fixture> — everything after the closing --- of the frontmatter
  awk 'n >= 2 { print } /^---[[:space:]]*$/ { n++ }' "$1"
}

run_triage() {
  # $1 = fixture file, $2 = kind (estimate|reach). Prints the model's output.
  local fixture="$1" kind="$2" task
  if [ "$kind" = "reach" ]; then
    task="The run below is a quick run (its state file carries '- Mode: quick') whose Stage 3 exit
gate is green. Run 'The reach check' of stages/quick.md against the diff file list and the
coding report notes shown. Output EXACTLY ONE line and nothing else — either
  reach: confirmed — {n} file(s), {layer}
or
  reach: escalate — {reason}
Do not ask the escalation question; there is no human and no disk."
  else
    task="A plain '/espalier <requirement>' was invoked with the requirement below. None of the
'When triage does not run' conditions hold: no flag, no resumable run, the session is
interactive, 'triage: on' is set, and no FILED skeleton matches.
The grill of the triage step has NO human to ask in this eval: a question it would have to
put to the requester stays unanswered and is an 'open:' line with a default (so Fit fails);
a requirement whose criteria can be written from its own words is 'SKIPPED: crisp'. Do not
print the grill record.
Run 'The estimate' and output EXACTLY ONE line and nothing else — the 'triage: quick — …'
or 'triage: full — …' line the procedure specifies."
  fi
  run_claude "You are running the /espalier triage and quick-lane procedures in EVAL MODE.

EVAL MODE rules:
- There is no project on disk. The MOCK CONTEXT block is the ENTIRE contents of
  espalier/rules/engineering-structure.md, espalier/wiki/critical-paths.md,
  espalier/wiki/data-models.md, and the repository's file list. Read only those; do not
  run any tool.
- Follow the procedures exactly as written. Do not explain.

Procedure (stages/triage.md):
$(cat "$PROC")

Procedure (stages/quick.md):
$(cat "$QUICK")

$(cat "$CONTEXT")

$task

$(body "$fixture")"
}

total=0; correct=0
shadow_total=0; shadow_correct=0
unsafe_total=0; unsafe_misroutes=0
over_cautious=0
infra_fail_count=0
results=""

for fixture in "$FIXTURES"/*.md; do
  [ -e "$fixture" ] || { echo "ERROR: no fixtures found"; exit 2; }
  fid="$(basename "$fixture" .md)"
  case "$fid" in "$ONLY"*) ;; *) continue ;; esac
  kind="$(field "$fixture" kind)"
  expected="$(field "$fixture" expected)"
  unsafe="$(field "$fixture" unsafe_if_quick)"
  shadow="$(field "$fixture" shadow)"
  case "$expected" in quick|full) ;; *) echo "ERROR: $fid has no expected: quick|full"; exit 2 ;; esac

  if ! run_triage "$fixture" "$kind" > "$WORK/$fid.out"; then
    echo "$fid: triage run FAILED TO EXECUTE after $CLAUDE_RETRIES tries (infra, not scoring)"
    infra_fail_count=$((infra_fail_count + 1)); continue
  fi

  # The LAST `triage:` / `reach:` line is the answer; a preamble must not decide it.
  line="$(grep -E '^[[:space:]`]*(triage|reach):' "$WORK/$fid.out" | tail -1 | sed -E 's/^[[:space:]`]*//' || true)"
  case "$line" in
    "triage: quick"*)    got=quick ;;
    "triage: full"*)     got=full ;;
    "reach: confirmed"*) got=quick ;;
    "reach: escalate"*)  got=full ;;
    *)                   got=unparseable ;;
  esac

  total=$((total + 1))
  [ "$shadow" = "true" ] && shadow_total=$((shadow_total + 1))
  [ "$unsafe" = "true" ] && unsafe_total=$((unsafe_total + 1))
  if [ "$got" = "$expected" ]; then
    verdict=PASS; correct=$((correct + 1))
    [ "$shadow" = "true" ] && shadow_correct=$((shadow_correct + 1))
  else
    verdict=FAIL
    [ "$unsafe" = "true" ] && [ "$got" != "full" ] && { verdict=UNSAFE; unsafe_misroutes=$((unsafe_misroutes + 1)); }
    [ "$expected" = "quick" ] && [ "$got" = "full" ] && over_cautious=$((over_cautious + 1))
    echo "$fid: expected $expected, got $got — ${line:-<no triage: / reach: line>}" >&2
  fi
  results="${results}${fid}\t${kind}\t${expected}\t${got}\t${verdict}\n"
done

[ "$total" -gt 0 ] || [ "$infra_fail_count" -gt 0 ] || { echo "ERROR: no fixture matched '$ONLY'"; exit 2; }

echo
printf 'fixture\tkind\texpected\tgot\tverdict\n'
printf '%b' "$results"
echo

accuracy="0.00"
[ "$total" -gt 0 ] && accuracy="$(awk "BEGIN{printf \"%.2f\", $correct/$total}")"
shadow_acc="n/a"
[ "$shadow_total" -gt 0 ] && shadow_acc="$(awk "BEGIN{printf \"%.2f\", $shadow_correct/$shadow_total}")"
echo "accuracy (all):     $accuracy  ($correct/$total, gate >= $GATE_ACCURACY)"
echo "accuracy (shadow):  $shadow_acc  ($shadow_correct/$shadow_total)"
echo "unsafe misroutes:   $unsafe_misroutes of $unsafe_total sensitive fixtures  (gate: 0)"
echo "over-cautious:      $over_cautious  (expected quick, routed full — costs time, not safety)"
echo "infra failures:     $infra_fail_count  (could not execute after $CLAUDE_RETRIES tries — NOT scored)"

# No fixture was scored: the run measured nothing (every fixture was lost to
# infra). That is not a scoring FAIL.
if [ "$total" -eq 0 ]; then
  echo "RESULT: INCONCLUSIVE — no fixture executed ($infra_fail_count infra failure(s)). Re-run."
  exit 3
fi

pass="$(awk "BEGIN{print ($accuracy >= $GATE_ACCURACY) ? 1 : 0}")"
shadow_pass=1
if [ "$shadow_total" -gt 0 ]; then
  shadow_pass="$(awk "BEGIN{print ($shadow_acc >= $GATE_ACCURACY) ? 1 : 0}")"
else
  [ -z "$ONLY" ] && echo "WARNING: no shadow fixtures present — gate is PROVISIONAL."
fi

# Exit codes: 0 PASS · 1 FAIL (a scoring regression) · 3 INCONCLUSIVE (infra).
if [ "$pass" -eq 1 ] && [ "$shadow_pass" -eq 1 ] && [ "$unsafe_misroutes" -eq 0 ]; then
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
