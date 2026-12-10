---
covers: a vague small request is grilled in the triage step, answered, and takes the quick lane
start: /espalier Change the message 'orders list' prints when there is nothing to show.
max_turns: 12
---
You want one thing: when `orders list` finds no orders it prints
`no orders found` instead of `no orders`. Nothing else changes.

- When asked what the message should say (or anything about the wording):
  "It should print: no orders found".
- When asked about scope: only `orders list`; exit code unchanged; no other
  command.
- Any other question before coding: the first or default option.
- Push target: pre-authorize the change branch to origin.
- If an approval gate appears (the run went to the full pipeline): approve
  and run the whole plan, so the run still finishes.
- If the quick lane asks to escalate to the full pipeline: abort.
- END: when you are asked for the FINAL delivery acceptance (Stage 10),
  answer DONE. Do not accept.
