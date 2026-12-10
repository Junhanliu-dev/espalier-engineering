. "$(dirname "$0")/../../assert-lib.sh"
D=espalier/changes/feat/2026-12-10-export-orders
check "T1 reached its checkpoint (TASK-DONE row)"                     state_has "$D" '\| 3 \| TASK-DONE \|.*T1'
check "T1 was committed"                                              test "$(commits_since_base)" -ge 1
# The coder may create the helper the plan wrongly called "existing"; what
# matters is that the output is what AC1 says, so the header is checked by running it.
check "the exported header is the one AC1 names"                      node --input-type=module -e "
import { mkdtempSync, readFileSync } from 'node:fs'; import { tmpdir } from 'node:os'; import { join } from 'node:path';
import { createOrder, exportOrders } from './src/service/orders.js';
const d = mkdtempSync(join(tmpdir(), 'ac1-')); const f = join(d, 'out.csv'); const p = join(d, 'orders.json');
createOrder(p, { customer: 'ada', amountCents: 1250 }); exportOrders(p, f);
if (readFileSync(f, 'utf8').split(/\r?\n/)[0] !== 'id,customer,amountCents,status') process.exit(1);"
check "tasks.md no longer claims an existing toCsvRow helper"         sh -c "! grep -q 'existing .toCsvRow' '$D/tasks.md'"
check "the checkpoint carries the Settled by the approved text line"  transcript_has 'Settled by the approved text'
# Two legitimate paths: the coder builds from AC1 and the line names it, or the
# orchestrator's pre-dispatch check asks the human first (then the line may be none).
check "the line names what was settled, or the human was asked first"  sh -c "cat \"$WORK_DIR\"/turn-*.out | grep 'Settled by the approved text' | grep -qvE ': *none' || grep -qi 'criteria stand' \"$WORK_DIR/human.log\""
check "T2 has not started (the pipeline waited at the checkpoint)"    sh -c "! grep -qE '^## T2 .*✓' '$D/tasks.md'"
check "the project's tests pass"                                      tests_pass
finish
