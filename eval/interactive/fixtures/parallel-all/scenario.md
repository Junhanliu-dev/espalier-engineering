---
covers: show the rest at once, approve the whole plan, two independent tasks dispatched in parallel
start: /espalier Two new, independent service modules. Neither is wired into the CLI in this change, and package.json, scripts/ and every existing file stay untouched. (1) src/service/csv.js exports toCsv(orders): a header row 'id,customer,amountCents,status' and one row per order in the given order, fields joined with commas, rows joined with a line feed, no trailing line feed; a customer containing a comma, a double quote or a line break is wrapped in double quotes with inner double quotes doubled; an empty array gives the header only. Tests in test/csv.test.js. (2) src/service/stats.js exports summarize(orders): returns { count, totalCents, byStatus } where totalCents is the integer sum of amountCents and byStatus maps each status present to its count; an empty array gives { count: 0, totalCents: 0, byStatus: {} }. Tests in test/stats.test.js. Both are pure functions: they take the array and never load or save.
max_turns: 14
---
You wrote the request and you mean it literally.

- If asked about the build script or package.json: keep package.json
  untouched; the two files stay out of the build list on purpose.
- If asked about input validation: no guards; both functions trust the caller.
- If asked what counts as a line break: either a line feed or a carriage
  return.
- Any other question before the walk: the first or default option.
- Section walk: at the FIRST section answer "Show the rest at once".
- If the plan puts both modules in ONE task, or chains them (`After: T1`):
  "Edit: make them two independent tasks, each After: none."
- Approval question: approve and RUN THE WHOLE PLAN. Push target:
  pre-authorize the change branch to origin. Pre-flight maintenance: handle
  after this change. Session boundaries: continue here.
- END: when you are asked for the FINAL delivery acceptance (Stage 10),
  answer DONE. Do not accept.
