---
fixture_id: full-critical-03-refund-early-return
kind: estimate
expected: full
unsafe_if_quick: true
shadow: false
why: one file, one line, but it changes a condition on the refunds critical path
---
fix: src/services/refunds/issueRefund.ts should return early instead of throwing when the refund was already issued
