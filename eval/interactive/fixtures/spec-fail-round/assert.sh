. "$(dirname "$0")/../../assert-lib.sh"
D=espalier/changes/feat/2026-12-10-export-orders
check "the first review round failed the spec step (spec: FAIL in a Stage 4 row)"   state_has "$D" '\| 4 \|.*spec: FAIL'
check "the review then passed (Stage 4 PASSED after the spec failure)"              row_after "$D" '\| 4 \|.*spec: FAIL' '\| 4 \| PASSED \|'
check "the final review record says SPEC: PASS"                                     grep -qE '^SPEC: PASS undone=0 wrong=0 beyond=0' "$D/review-record.md"
check "the final record carries a Spec compliance table"                            grep -qF '### Spec compliance' "$D/review-record.md"
check "the final record's quality review was run"                                   sh -c "! grep -qF 'Quality review: not run' '$D/review-record.md'"
check "the fix round was archived (a coding-log report exists)"                     sh -c "ls '$D'/coding-log/*.md >/dev/null 2>&1"
check "the code now meets AC4: no orders gives a header-only file"                  node --input-type=module -e "
import { mkdtempSync, readFileSync } from 'node:fs'; import { tmpdir } from 'node:os'; import { join } from 'node:path';
import { exportOrders } from './src/service/orders.js';
const d = mkdtempSync(join(tmpdir(), 'ac4-')); const f = join(d, 'out.csv');
if (exportOrders(join(d, 'orders.json'), f) !== 0) process.exit(1);
if (readFileSync(f, 'utf8').trim() !== 'id,customer,amountCents,status') process.exit(1);"
check "a commit was added for the fix"                                              test "$(commits_since_base)" -ge 2
check "the project's tests pass"                                                    tests_pass
finish
