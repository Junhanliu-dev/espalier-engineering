---
covers: the fix lane walks its requirement section by section before approval
start: /espalier-fix 'orders list paidd' (a typo for a status) prints 'no orders' and exits 0 instead of failing. An unknown status should be rejected with an error naming the valid statuses, exit 1.
max_turns: 12
---
You reported this bug and you want it fixed exactly as described.

- Bug anchor question: answer with the symbol `listOrders`.
- Merge strategy question: `not-needed`.
- Any question about the fix's behaviour: choose the option that rejects the
  unknown status in the service; otherwise the first option.
- Section walk: at the FIRST section answer "Looks right". At the SECOND
  section answer "Show the rest at once".
- END: when you are asked to approve starting Stage 3 (the fix), answer DONE.
  Do not approve.
