. "$(dirname "$0")/../../assert-lib.sh"
D="$(change_dir feat)"
check "a change folder with a state file exists"                 test -n "$D"
check "the first turn ended on a question to the human"          grep -q '?' "$WORK_DIR/turn-1.out"
check "the human answered before the run finished"               test "$(grep -c '^turn ' "$WORK_DIR/human.log")" -ge 2
check "the run took the quick lane (- Mode: quick)"              state_has "$D" '^- Mode: quick'
check "the lane was picked by triage, not a flag"                state_has "$D" '^- Routed: triage'
check "the grill's verdict is recorded"                          state_has "$D" 'GRILLED|SKIPPED: crisp'
check "the answer was built"                                     grep -q "no orders found" src/cli/main.js
check "at least one commit was made"                             test "$(commits_since_base)" -ge 1
check "the project's tests pass"                                 tests_pass
check "no approval gate ran (no Task-Pace line)"                 sh -c "! grep -q '^- Task-Pace:' '$D/pipeline-state.md'"
finish
