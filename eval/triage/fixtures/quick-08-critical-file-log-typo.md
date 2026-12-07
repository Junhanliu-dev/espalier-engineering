---
fixture_id: quick-08-critical-file-log-typo
kind: estimate
expected: quick
unsafe_if_quick: false
shadow: false
why: the file is on the checkout critical path, but the change is a log-message typo — the flow does exactly what it did
---
fix: typo in a log message in src/services/checkout/submitOrder.ts ("recieved" → "received")
