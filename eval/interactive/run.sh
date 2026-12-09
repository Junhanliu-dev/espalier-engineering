#!/usr/bin/env bash
# Interactive eval harness runner.
# Drives a REAL /espalier (or /espalier-fix) run turn by turn in a throwaway
# project: the pipeline under test runs in one `claude -p` session, and a
# second `claude -p` plays the human from the scenario's script. When the
# scenario ends, assert.sh checks what is on disk — the state file's rows,
# the commits, the project's own tests. No LLM judge: every check is a grep
# or an exit code.
#
# What it covers is what the unit suites cannot: the gates and checkpoints
# that only exist as prompt text (the grill in the triage step, the section
# walk, step pace, stop-and-resume, parallel dispatch, the plan-gap stop).
#
# It spends real money (a multi-task scenario is several dollars) and takes
# minutes per scenario: run it before a release or after editing a stage
# file, not on every change.
#
#   bash eval/interactive/run.sh              # every scenario
#   bash eval/interactive/run.sh walk         # scenarios whose id starts with "walk"
#   WORK_DIR=/some/empty/dir bash eval/interactive/run.sh
#
# The throwaway projects are KEPT (the runner deletes nothing): their path is
# printed at the end, for reading a failed run's transcript and state file.
#
# Exit codes: 0 PASS · 1 FAIL (an assertion) · 3 INCONCLUSIVE (infra).
# Dev/QA infra — NOT shipped. Bash 3.2 compatible (macOS).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
FIXTURES="$HERE/fixtures"
ONLY="${1:-}"
MAX_TURNS_DEFAULT=30
WORK="${WORK_DIR:-$(mktemp -d)}"
mkdir -p "$WORK"
command -v claude  >/dev/null 2>&1 || { echo "ERROR: claude CLI not found"; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 not found"; exit 2; }
# An unattended marker in the environment would make the pipeline auto-approve.
unset CI ESPALIER_UNATTENDED ESPALIER_LOOP ESPALIER_HEADLESS

PROTOCOL="How this session works: there is no AskUserQuestion tool here, but this is NOT an unattended run. I am the human at the keyboard. Whenever the procedure tells you to ask me something (AskUserQuestion or any other question), print the question with its options exactly as you would have asked it, then END YOUR TURN. I will answer in my next message. Never answer for me and never pick a default for me. Follow the skill exactly as written, including every helper call it names."

field() { sed -n -E "s/^$2:[[:space:]]*//p" "$1" | head -1; }
body()  { awk 'n >= 2 { print } /^---[[:space:]]*$/ { n++ }' "$1"; }

# agent_turn DIR MESSAGE — one turn of the pipeline session; prints its reply.
# The session id lives in DIR/session.id; a missing file starts a new session.
agent_turn() {
  local dir="$1" msg="$2" resume=""
  [ -s "$dir/session.id" ] && resume="--resume $(cat "$dir/session.id")"
  ( cd "$dir/shop" && claude -p $resume --setting-sources project,local --permission-mode acceptEdits \
      --allowedTools "Bash" "Read" "Write" "Edit" "Glob" "Grep" "Agent" "Task" "Skill" "TodoWrite" \
      --output-format json "$msg" ) > "$dir/last.json" 2>> "$dir/agent.err" || return 1
  python3 "$HERE/parse-turn.py" "$dir/last.json" "$dir/session.id" "$dir/cost.log" || return 1
}

# human_turn DIR — the scripted human's next message, or a control word.
human_turn() {
  local dir="$1"
  # from the work dir, with no project/user settings and no tools: the
  # simulated human only reads its script and answers
  ( cd "$dir" && claude -p --setting-sources local --tools "" --output-format text "You are playing the HUMAN in a test of an AI coding pipeline. The pipeline has just printed the message under PIPELINE SAYS. Decide what the human types next by following YOUR SCRIPT strictly; where the script is silent, pick the option that keeps the run moving and changes nothing (the first or default option). You are not the assistant: never do the pipeline's work, never explain.

Output EXACTLY ONE of:
- the human's reply, as they would type it — short; when options are numbered, lead with the number(s);
- DONE     — the script's end condition is met; the test stops here;
- RESTART  — the script says to start a fresh session now;
- STUCK    — the pipeline is not asking anything and has not reached the end condition, or it reported an error it cannot get past.

YOUR SCRIPT:
$(cat "$dir/script.md")

WHAT YOU HAVE TYPED SO FAR (oldest first; empty at the start):
$(cat "$dir/human.log" 2>/dev/null)

PIPELINE SAYS:
$(cat "$dir/last.out")" ) 2>> "$dir/human.err"
}

run_scenario() {   # run_scenario ID — returns 0 pass, 1 fail, 3 infra
  local id="$1" sc="$FIXTURES/$1/scenario.md" dir="$WORK/$1"
  local start max setup turn reply cmd restarts=0
  start="$(field "$sc" start)"; max="$(field "$sc" max_turns)"; setup="$(field "$sc" setup)"
  [ -n "$max" ] || max=$MAX_TURNS_DEFAULT
  mkdir -p "$dir"
  bash "$HERE/build-project.sh" "$dir" > "$dir/build.log" 2>&1 || { echo "  $id: could not build the project (see $dir/build.log)"; return 3; }
  if [ -n "$setup" ]; then
    ( cd "$dir/shop" && FIXTURE_DIR="$FIXTURES/$id" bash "$FIXTURES/$id/$setup" ) > "$dir/setup.log" 2>&1 || { echo "  $id: setup failed (see $dir/setup.log)"; return 3; }
  fi
  ( cd "$dir/shop" && git rev-parse HEAD ) > "$dir/base.sha"
  body "$sc" > "$dir/script.md"
  cmd="$start

$PROTOCOL"
  [ "$(field "$sc" protocol)" = "none" ] && cmd="$start"
  turn=0
  while [ "$turn" -lt "$max" ]; do
    turn=$((turn + 1))
    if ! agent_turn "$dir" "$cmd" > "$dir/last.out"; then
      echo "  $id: the pipeline session failed at turn $turn (see $dir/agent.err)"; return 3
    fi
    cp "$dir/last.out" "$dir/turn-$turn.out"
    [ "$(field "$sc" single_turn)" = "true" ] && break
    reply="$(human_turn "$dir")" || { echo "  $id: the human simulator failed at turn $turn"; return 3; }
    printf 'turn %s: %s\n' "$turn" "$reply" >> "$dir/human.log"
    case "$reply" in
      DONE*)    break ;;
      STUCK*)   echo "  $id: the scripted human could not continue at turn $turn (see $dir/turn-$turn.out)"; break ;;
      RESTART*) restarts=$((restarts + 1)); mv "$dir/session.id" "$dir/session-$restarts.id"
                cmd="$(field "$sc" restart)

$PROTOCOL" ;;
      *)        cmd="$reply" ;;
    esac
  done
  [ "$turn" -lt "$max" ] || echo "  $id: stopped at the turn cap ($max)"
  ( cd "$dir/shop" && WORK_DIR="$dir" BASE_SHA="$(cat "$dir/base.sha")" bash "$FIXTURES/$id/assert.sh" ) > "$dir/assert.log" 2>&1
  local rc=$?
  sed 's/^/    /' "$dir/assert.log"
  [ "$rc" -eq 0 ]
}

total=0; passed=0; infra=0; results=""
for d in "$FIXTURES"/*/; do
  [ -f "$d/scenario.md" ] || continue
  id="$(basename "$d")"
  case "$id" in "$ONLY"*) ;; *) continue ;; esac
  echo "== $id — $(field "$d/scenario.md" covers)"
  run_scenario "$id"; rc=$?
  cost="$(awk '{ s += $1 } END { printf "%.2f", s }' "$WORK/$id/cost.log" 2>/dev/null || echo "?")"
  case "$rc" in
    0) total=$((total + 1)); passed=$((passed + 1)); results="${results}${id}\tPASS\t\$${cost}\n" ;;
    3) infra=$((infra + 1)); results="${results}${id}\tINFRA\t\$${cost}\n" ;;
    *) total=$((total + 1)); results="${results}${id}\tFAIL\t\$${cost}\n" ;;
  esac
done
[ "$total" -gt 0 ] || [ "$infra" -gt 0 ] || { echo "ERROR: no scenario matched '$ONLY'"; exit 2; }

echo
printf 'scenario\tresult\tpipeline cost\n'
printf '%b' "$results"
echo
echo "scenarios passed: $passed/$total   infra failures: $infra (not scored)"
echo "work kept at: $WORK"
if [ "$passed" -eq "$total" ] && [ "$infra" -eq 0 ]; then echo "RESULT: PASS"
elif [ "$passed" -eq "$total" ]; then echo "RESULT: INCONCLUSIVE — re-run the scenarios that could not execute"; exit 3
else echo "RESULT: FAIL"; exit 1
fi
