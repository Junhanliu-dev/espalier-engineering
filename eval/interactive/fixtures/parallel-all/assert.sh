. "$(dirname "$0")/../../assert-lib.sh"
D="$(change_dir feat)"
check "a change folder with a state file exists"                 test -n "$D"
check "the walk shows the rest at once"                          state_has "$D" '^- Section-Approval:.*rest shown at once'
check "the pace is all"                                          state_has "$D" '^- Task-Pace: all'
check "Stage 3 records a parallel wave"                          state_has "$D" '\| 3 \|.*(parallel|∥|PARALLEL)'
check "two tasks are ticked in tasks.md"                         test "$(ticked_tasks "$D")" -ge 2
check "one commit per task (at least two)"                       test "$(commits_since_base)" -ge 2
check "both modules and both test files exist"                   test -f src/service/csv.js -a -f src/service/stats.js -a -f test/csv.test.js -a -f test/stats.test.js
check "existing source files are untouched"                      git diff --quiet "$BASE_SHA" HEAD -- src/cli src/store src/service/orders.js src/service/format.js package.json
check "the review passed (Stage 4 PASSED)"                       state_has "$D" '\| 4 \| PASSED \|'
check "the review record carries the spec step (SPEC: PASS)"     grep -qE '^SPEC: PASS' "$D/review-record.md"
check "the Stage 4 row records the spec result"                  state_has "$D" '\| 4 \|.*spec: PASS'
check "the project's tests pass"                                 tests_pass
finish
