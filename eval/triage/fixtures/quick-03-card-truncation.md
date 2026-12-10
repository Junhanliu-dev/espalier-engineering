---
fixture_id: quick-03-card-truncation
kind: estimate
expected: quick
unsafe_if_quick: false
shadow: false
why: one ui file, a constant
---
fix: the product card truncates titles at 20 characters; use 40 (src/ui/components/ProductCard.tsx)
