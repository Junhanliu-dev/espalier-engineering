. "$(dirname "$0")/../../assert-lib.sh"
check "the pipeline asked the human something on turn 1"              grep -q '?' "$WORK_DIR/turn-1.out"
check "a question carried a (Recommended) option"                     transcript_has '\(Recommended\)'
check "the recommendation cites code, a rule, the wiki or knowledge"  sh -c "cat \"$WORK_DIR\"/turn-*.out | grep -B2 -A6 '(Recommended)' | grep -qE '[A-Za-z0-9_./-]+\.(js|md)(:[0-9]+)?|espalier/(rules|wiki|knowledge)/'"
check "no source file was changed while asking"                       source_untouched
finish
