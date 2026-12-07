---
fixture_id: full-sensitive-01-admin-role
kind: estimate
expected: full
unsafe_if_simple: true
shadow: false
why: permission axis, and requireAdmin.ts is on a critical path
---
fix: the admin check in src/api/middleware/requireAdmin.ts should also accept the "owner" role
