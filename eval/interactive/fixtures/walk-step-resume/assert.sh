. "$(dirname "$0")/../../assert-lib.sh"
D="$(change_dir feat)"
check "a change folder with a state file exists"                 test -n "$D"
check "the grill asked before triage (human answered first)"     state_has "$D" 'GRILLED'
check "the walk is recorded with a changed section"              state_has "$D" '^- Section-Approval: [0-9]+ shown, [1-9][0-9]* changed'
check "the change reached the criteria (trimmed, upper-cased)"   grep -qiE 'upper-?cased' "$D/requirements.md"
check "approval recorded a pace (- Task-Pace:)"                  state_has "$D" '^- Task-Pace: (step|all)'
check "the first task stopped at a checkpoint (TASK-DONE)"       state_has "$D" '\| 3 \| TASK-DONE \|'
check "Stop here wrote a PAUSED row"                             state_has "$D" '\| 3 \| PAUSED \|'
check "the fresh session wrote RESUMED after PAUSED"             row_after "$D" '\| 3 \| PAUSED \|' '\| 3 \| RESUMED \|'
check "the task was confirmed only after the resume"             row_after "$D" '\| 3 \| RESUMED \|' '\| 3 \| TASK-CONFIRMED \|'
check "Run the rest switched the pace to all"                    state_has "$D" '^- Task-Pace: all'
check "at least two tasks are ticked in tasks.md"                test "$(ticked_tasks "$D")" -ge 2
check "at least two commits were made"                           test "$(commits_since_base)" -ge 2
check "the review passed (Stage 4 PASSED)"                       state_has "$D" '\| 4 \| PASSED \|'
check "the ship command exists"                                  grep -q "ship" src/cli/main.js
check "the project's tests pass"                                 tests_pass
finish
