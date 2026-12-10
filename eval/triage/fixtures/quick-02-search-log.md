---
fixture_id: quick-02-search-log
kind: estimate
expected: quick
unsafe_if_quick: false
shadow: false
why: one services file, a log line; search is not a critical path
---
feat: add a debug log line when searchProducts returns zero results (src/services/search/searchProducts.ts)
