---
fixture_id: simple-05-sort-case
kind: estimate
expected: simple
unsafe_if_simple: false
shadow: false
why: one lib file plus its test; behaviour fix, signature unchanged
---
fix: sortByName in src/lib/sort.ts compares case-sensitively; make it case-insensitive and add a test. The signature does not change.
