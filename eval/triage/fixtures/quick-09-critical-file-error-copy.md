---
fixture_id: quick-09-critical-file-error-copy
kind: estimate
expected: quick
unsafe_if_quick: false
shadow: false
why: from the live run — a user-facing message in a file critical-paths.md names; text only, no flow change
---
fix: when the login form is submitted empty, src/api/routes/auth.ts answers "Missing credential" — it should read "Missing credentials". Only the message text changes; the status code and the check stay as they are.
