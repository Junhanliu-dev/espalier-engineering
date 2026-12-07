---
fixture_id: full-sensitive-02-discount-rounding
kind: estimate
expected: full
unsafe_if_simple: true
shadow: false
why: money axis, on the checkout critical path
---
fix: applyDiscount in src/services/pricing/applyDiscount.ts rounds half-cents down; round half up
