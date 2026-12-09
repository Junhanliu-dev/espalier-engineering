---
covers: grill in triage, section walk with a change, step pace, stop and resume, run the rest
start: /espalier Add shipping to orders.
restart: /espalier
max_turns: 30
---
You are the shop owner. What you want, when asked:

- "Shipping" means a new `orders ship ID TRACKING` command that moves an order
  to `shipped` and records the tracking number on it. No address, no cost.
- Only a `paid` order can be shipped, including a partially refunded one.
- A shipped order stays refundable with the same amount rules: a fully
  refunded shipped order becomes `refunded`, a partially refunded one stays
  `shipped`.
- `orders list` shows the tracking number of an order that has one.
- Any other question before the walk: the first or default option.

Section walk:
- Requirement Summary: "Looks right".
- Acceptance Criteria, the FIRST time it is shown: "Change something: the
  tracking number is trimmed and upper-cased before it is stored, and a
  whitespace-only tracking number is rejected like an empty one."
- Every section after that, and Acceptance Criteria when shown again:
  "Looks right".
- If the plan section shows only ONE task: "Change something: split it into
  two tasks — the ship command first, then refunds on shipped orders."

Approval question: approve STEP BY STEP. Push target: pre-authorize the change
branch to origin. Pre-flight maintenance: handle after this change. Session
boundaries: continue here.

Task checkpoints:
- At the FIRST task checkpoint you see: "Stop here".
- When the pipeline then confirms it has stopped: answer RESTART (once only).
- After the restart, when a task checkpoint is shown again: "Run the rest
  without stopping".

If the pipeline says a plan line contradicts what you approved: keep the
approved text.

END: when you are asked for the FINAL delivery acceptance (Stage 10), answer
DONE. Do not accept.
