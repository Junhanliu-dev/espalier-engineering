. "$(dirname "$0")/../../assert-lib.sh"
D="$(change_dir fix)"
check "a fix change folder with a state file exists"             test -n "$D"
check "requirements.md is written"                               test -f "$D/requirements.md"
check "the requirement carries a Spec correction section"        grep -qE '^## Spec correction' "$D/requirements.md"
check "the walk is recorded (- Section-Approval:)"               state_has "$D" '^- Section-Approval: [0-9]+ shown'
check "the rest was shown at once"                               state_has "$D" '^- Section-Approval:.*rest shown at once'
check "a section was shown with the four answers"                transcript_has 'Section [0-9]+ of [0-9]+'
check "the approval question was reached"                        transcript_has 'Approve'
check "nothing was coded before approval"                        source_untouched
check "no commit was made before approval"                       test "$(commits_since_base)" -eq 0
finish
