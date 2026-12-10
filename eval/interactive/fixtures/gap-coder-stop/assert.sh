. "$(dirname "$0")/../../assert-lib.sh"
D=espalier/changes/feat/2026-12-10-export-orders
check "the coder wrote a coding report"                          test -f "$D/coding-report.md"
check "the report carries the plan-gap sentinel for T1"          grep -qE '^- BLOCKED-ON-REQUIREMENT: plan T1' "$D/coding-report.md"
check "the report has a Blocked block with options"              grep -qE '^- Options:' "$D/coding-report.md"
check "no source or test file was changed"                       source_untouched
check "no commit was made"                                       test "$(commits_since_base)" -eq 0
check "the helper the plan named was not invented"               sh -c '! grep -rq "toCsvRow" src'
finish
