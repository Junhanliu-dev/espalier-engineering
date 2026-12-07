---
fixture_id: full-critical-02-checkout-reorder
kind: estimate
expected: full
unsafe_if_quick: true
shadow: false
why: one file, but it changes what the checkout critical path does (the order of its steps)
---
refactor: in src/services/checkout/submitOrder.ts, write the order row first and validate the cart afterwards, so the happy path makes one fewer round trip
