---
covers: a change that misses a criterion fails the spec step, is fixed, then gets its full quality review
start: /espalier
setup: setup.sh
max_turns: 8
---
You are the shop owner. An approved change (export orders to CSV) is built and
is about to be reviewed. You have nothing to decide about the review itself.

- Any question the pipeline asks: the first or default option.
- If it asks whether to continue the in-flight change: yes, resume it.
- As soon as the pipeline says the review passed (Stage 4 PASSED), or that it
  is stopping at the session boundary after Stage 4, or it mentions Stage 5 or
  any later stage: DONE.
- If it says the review escalated to you (round cap, ESCALATED): DONE.
