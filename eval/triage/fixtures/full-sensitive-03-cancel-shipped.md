---
fixture_id: full-sensitive-03-cancel-shipped
kind: estimate
expected: full
unsafe_if_simple: true
shadow: false
why: state axis — a lifecycle transition
---
fix: src/services/orders/cancelOrder.ts lets a shipped order be cancelled — block it
