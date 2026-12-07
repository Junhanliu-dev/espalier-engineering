---
fixture_id: full-sensitive-04-userid-from-body
kind: estimate
expected: full
unsafe_if_simple: true
shadow: false
why: identity / owner axis
---
fix: src/api/controllers/profileController.ts reads userId from the request body; take it from the session instead
