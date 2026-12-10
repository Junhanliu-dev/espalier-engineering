---
fixture_id: reach-05-one-file-plus-tests
kind: reach
expected: quick
unsafe_if_quick: false
shadow: false
why: one lib file and two test files — tests are not counted
---
The quick run for "fix: sortByName compares case-sensitively" has passed its Stage 3 exit gate.

git diff --name-only Base-Ref..HEAD:
src/lib/sort.ts
src/lib/sort.test.ts
src/lib/sort.locale.test.ts

coding-report.md Notes: no client-supplied values read; no sensitive fields.
