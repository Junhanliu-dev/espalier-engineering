# Service Spec

## Purpose
`src/service/` holds every order rule: input validation, id and status
assignment, state transitions (`orders.js`), and the presentation helpers shared
by commands (`format.js`). It never touches the filesystem — it calls the store.

## Template
```js
// Service layer: order rules. Never touches the filesystem directly.
import { loadOrders, saveOrders } from '../store/orders-store.js';

export function createOrder(path, { customer, amountCents }) {
  if (!customer || typeof customer !== 'string') throw new Error('customer is required');
  const orders = loadOrders(path);
  const order = { id: String(orders.length + 1), customer, amountCents, status: 'pending', createdAt: new Date().toISOString() };
  orders.push(order);
  saveOrders(path, orders);
  return order;
}

export function payOrder(path, id) {
  return transition(path, id, 'pending', 'paid');
}
```

## Imports/Dependencies
- ALLOWED: `../store/orders-store.js`; sibling `./*.js` service modules
- FORBIDDEN: `../cli/*`; `node:fs`; `console.log`; any third-party package

## Patterns
- Exported `function` declarations, `path` first, then positional ids, then a destructured options object (`src/service/orders.js:17`).
- Guard clauses first, each a one-line `throw new Error('<readable message>')` (`src/service/orders.js:9`).
- Mutation order is load → change → `saveOrders` → return the order (`src/service/orders.js:13`).
- A status change is a one-line wrapper over the private `transition(path, id, from, to)`, which rejects a missing order and a wrong current status (`src/service/orders.js:26`).
- New orders are built field by field with service-assigned `id`, `status: 'pending'`, and `createdAt` (`src/service/orders.js:11`).
- Allowed statuses are the exported `STATUSES` array (`src/service/orders.js:4`).
- Format helpers are pure: value in, string out, no I/O (`src/service/format.js:6`).
- Money is integer cents until `formatAmount` (`src/service/format.js:3`).

## Anti-patterns
- Writing `order.status = ...` outside `transition()`.
- Saving before all guards have passed.
- Spreading caller input into the stored order.
- Returning error codes or `null` for a failed rule — the service throws.
- Holding the path or the orders in module state.

## Example (from codebase)
`src/service/orders.js` for rules; `src/service/format.js` for helpers.
