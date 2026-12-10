# Store Spec

## Purpose
`src/store/orders-store.js` is the only code that reads or writes the orders
file. It moves the whole orders array between disk and memory and knows nothing
about order rules.

## Template
```js
// Store layer: the only code that reads or writes the orders file.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';

export function loadOrders(path) {
  if (!existsSync(path)) return [];
  return JSON.parse(readFileSync(path, 'utf8'));
}

export function saveOrders(path, orders) {
  writeFileSync(path, JSON.stringify(orders, null, 2) + '\n');
}
```

## Imports/Dependencies
- ALLOWED: Node built-ins with the `node:` prefix
- FORBIDDEN: `../service/*`; `../cli/*`; any third-party package

## Patterns
- Functions take the file `path` as their first argument; the store holds no state (`src/store/orders-store.js:4`).
- Synchronous `node:fs` calls only (`src/store/orders-store.js:6`).
- A missing file is an empty list (`src/store/orders-store.js:5`).
- The file is the full array, pretty-printed with two spaces and a trailing newline (`src/store/orders-store.js:10`).
- Errors from `node:fs` or `JSON.parse` propagate uncaught to the CLI.

## Anti-patterns
- Validating, filtering, or changing orders here.
- Catching and hiding a read or parse failure.
- Async I/O, or caching the array between calls.

## Example (from codebase)
`src/store/orders-store.js` — the whole file is the reference.
