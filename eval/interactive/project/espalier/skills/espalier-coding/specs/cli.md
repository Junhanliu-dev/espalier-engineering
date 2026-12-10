# CLI Spec

## Purpose
`src/cli/main.js` is the `orders` executable. It reads `process.argv`, picks a
command, calls one service function, and prints the result. It holds no rules.

## Template
```js
#!/usr/bin/env node
// CLI layer: parses arguments, calls the service layer, prints. No rules here.
import { createOrder } from '../service/orders.js';
import { formatOrder } from '../service/format.js';

const DATA = process.env.ORDERS_FILE || 'orders.json';
const [cmd, ...args] = process.argv.slice(2);

try {
  if (cmd === 'add') {
    const order = createOrder(DATA, { customer: args[0], amountCents: Number(args[1]) });
    console.log(formatOrder(order));
  } else {
    console.log('usage: orders <add CUSTOMER CENTS | ...>');
    process.exitCode = cmd ? 1 : 0;
  }
} catch (err) {
  console.error(`error: ${err.message}`);
  process.exitCode = 1;
}
```

## Imports/Dependencies
- ALLOWED: `../service/*.js`; Node globals (`process`, `console`)
- FORBIDDEN: `../store/*.js`; `node:fs`; any third-party package

## Patterns
- One `else if (cmd === '<name>')` branch per command, inside the single `try` (`src/cli/main.js:17`).
- The branch converts argument strings to the service's types and nothing more — `Number(args[1])`, not a range check (`src/cli/main.js:11`).
- `DATA` is passed as the first argument of every service call (`src/cli/main.js:18`).
- Orders are printed with `formatOrder`, one per line (`src/cli/main.js:16`).
- Every command appears in the usage line; an unknown command prints usage and exits 1, no command prints usage and exits 0 (`src/cli/main.js:22`).
- Failure is `process.exitCode = 1` after an `error: <message>` line on stderr (`src/cli/main.js:26`).

## Anti-patterns
- Validating input or checking order status here — that is the service's job.
- Importing the store, or reading the orders file directly.
- A second `try`/`catch`, or `process.exit()`.
- Building an order's display string inline instead of using `src/service/format.js`.

## Example (from codebase)
`src/cli/main.js` — the whole file is the reference.
