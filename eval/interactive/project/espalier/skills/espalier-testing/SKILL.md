---
name: espalier-testing
description: Test writing skill matching project's testing patterns
---

# Testing Skill

## Test Framework
Node's built-in runner: `test` from `node:test`, assertions from
`node:assert/strict` (`assert.equal`, `assert.deepEqual`, `assert.throws`).
Run with `npm test` (`node --test`). No third-party test dependency.

## Project Testing Patterns
- Tests live in `test/<subject>.test.js` and import the service by relative path (`../src/service/orders.js`).
- Flat top-level `test('<behaviour sentence>', () => { ... })` calls — no `describe`, no hooks.
- Test names state the behaviour: `'pay and cancel only move a pending order'`.
- Tests exercise the **service** functions; they never import the store or spawn the CLI.
- Every test gets its own orders file from `fresh()`, so tests are independent and order-free.
- State is checked by reading it back through the service (`listOrders(p)`), not by reading the file.
- Rejections use `assert.throws(() => ...)`, with a message regex when the reason matters (`/expected pending/`).
- Tests are synchronous, matching the code under test.

## Principles
1. Change-driven: test what you changed, at the boundary of the change
2. Real data preferred: use realistic inputs, not `"test"` / `123`
3. Match existing style: new tests should look like existing tests

## Test File Template
```js
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createOrder, listOrders, payOrder } from '../src/service/orders.js';

const fresh = () => join(mkdtempSync(join(tmpdir(), 'orders-')), 'orders.json');

test('pay only moves a pending order', () => {
  const p = fresh();
  createOrder(p, { customer: 'ada', amountCents: 100 });
  assert.equal(payOrder(p, '1').status, 'paid');
  assert.throws(() => payOrder(p, '1'), /expected pending/);
});
```

## Mock/Fixture Conventions
- No mocks. The real store runs against a real temp file created by `fresh()`.
- Fixtures are inline: build the orders a test needs with `createOrder` at the top of the test.
- Add to the existing `test/orders.test.js` (and reuse its `fresh()`) before creating a new test file.

## What to Test
- Every new public function/method
- Every changed public interface
- Edge cases for business logic
- Error paths (not just happy path)

## Security Abuse Tests (when a security contract is present)
When the change has an `espalier/changes/{type}/{slug}/security-contract.md` —
the `## Security-Sensitive Fields` block the orchestrator extracted from the
Stage 4 `harness-security` audit (if the file is absent, read the block from
`security-record.md`) — write a negative test for EACH field. The shape is always **tamper → assert
rejected → assert persistent store unchanged**:
- tamper the value (foreign id, a one-cent price, `isAdmin=true`, illegal status)
- assert the request is rejected (403 / 404 / 422 per project convention)
- assert the persisted store did NOT change

In shop-orders "rejected" is a thrown `Error` (`assert.throws`), and "store
unchanged" is re-reading with `listOrders(p)` and comparing to the state before
the tampered call.

A happy-path test does NOT satisfy the contract. See
`espalier/skills/espalier-security/SKILL.md` for the recipe. The coder
writes the abuse test for every sensitive field it classifies WITH the code
(Security-Aware Coding — a Stage 3 duty under folded test-mode); the
auditor's contract names such a test in its `covered_by:` line, and the
contract phase writes only the entries still uncovered. Enforced at the
contract delta review (serial test-mode: Stage 6) —
a contracted field with no abuse test is a P0.

## Failure-Mode Tests (every NEW external-call path)

Production code is proven by how it fails. For each external-call path the
change introduces (HTTP/RPC/DB/queue/third-party SDK), write at least one test
where the dependency fails — timeout, error response, or garbage payload — and
assert the DECIDED failure behaviour from `espalier/rules/production-standards.md`:

- the fallback is used, OR the error propagates with context (never swallowed)
- no partial write persisted (the store is unchanged or consistently rolled back)
- the failure is visible (error-level log emitted, per the project's logger)

Use the project's mock/fixture conventions above to simulate the failure.
Enforced at review (the Stage 4 panel under folded test-mode; Stage 6 in
serial) — a new external call with no failure-mode test is a P1.

## What NOT to Test
- Private internals (test via public interface)
- Framework behavior (trust the framework)
- Trivial getters/setters
