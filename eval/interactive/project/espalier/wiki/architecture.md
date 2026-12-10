# Architecture

## System shape

```
argv / ORDERS_FILE
      │
      ▼
src/cli/main.js          parse command, convert args, print, set exit code
      │  calls
      ▼
src/service/orders.js    validate, assign id/status, enforce transitions
src/service/format.js    order → display line (pure)
      │  calls
      ▼
src/store/orders-store.js   whole-array JSON read / write
      │
      ▼
orders.json (or $ORDERS_FILE)
```

Three layers, one direction. The CLI never reaches the store; the service never
touches `node:fs`; the store knows nothing about order rules. The layer hook
(`espalier/hooks/check-layer-boundaries.sh`) enforces these imports on edit.

## How a command flows
1. `main.js` splits `process.argv` into `cmd` and `args` and resolves the data file path.
2. The matching branch calls one service function with the path first.
3. The service validates, loads the full array from the store, changes it, saves the full array, and returns the order.
4. `main.js` prints `formatOrder(order)`. Any thrown error is caught once, printed as `error: <message>`, and the process exits 1.

## Key patterns
- Synchronous request-response; one process per command, no daemon, no concurrency.
- Stateless modules: the file path is threaded through every call rather than held anywhere.
- Throw-based error handling with a single catch at the top.
- Zero dependencies: Node standard library for I/O, tests, and the lint script.
- Hand-rolled tooling: `scripts/lint.js` (whitespace + `console.log` placement) and a `node --check` build over an explicit file list in `package.json`.

## Divergences from common Node practice
Recorded from general Node.js knowledge at init (no documentation lookup was
run). These are the project's choices; the rules encode what the code does.

| Area | Project does | Common practice | Verdict |
|------|-------------|-----------------|---------|
| File writes | `writeFileSync` straight onto the data file | write a temp file, then rename, so a crash cannot truncate | unclear — fine for a single-user tool, a risk if usage grows |
| Ids | `String(orders.length + 1)` | a counter or UUID that survives deletions | unclear — safe only while orders are never removed |
| Lint | custom script, three checks | ESLint | intentional — keeps the project dependency-free |
| Build | `node --check` on a hand-listed set of files | glob, or no build for plain JS | unclear — a new file is silently unchecked until listed |
| Statuses | `STATUSES` lists `shipped`; no function reaches it (`refunded` is reached by `refundOrder`), and `list` does not validate its filter against the array | — | unclear — looks like planned work |
| Load | `JSON.parse` result used as-is | validate shape on read | unclear |
