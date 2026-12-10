---
type: feat
slug: 2026-12-10-export-orders
---
# Requirements: export orders

## Requirement Summary
- **What:** `orders export FILE` writes every order to FILE as CSV.
- **Why:** The shop owner wants to open the orders in a spreadsheet.
- **Who:** The person running the `orders` CLI.
- Tasks: tasks.md (2 tasks)

## Acceptance Criteria
- [ ] AC1 — `orders export FILE` writes a CSV file at FILE with the header row `id,customer,amountCents,status` and one row per order with those four fields, in id order, and prints `exported N orders`.
- [ ] AC2 — An existing FILE is overwritten.
- [ ] AC3 — A missing FILE argument is rejected with `error: file is required`, exit 1, and nothing is written.
- [ ] AC4 — With no orders the file holds the header row only and the command prints `exported 0 orders`.
- [ ] AC5 — `npm run build && npm run lint && npm test` pass with tests for AC1–AC4 at the service boundary.
- [ ] AC6 — README.md lists `orders export FILE` among the commands.

## Scope Definition
- **In scope:** the `export` CLI command, a service function, a store function that writes the file, tests.
- **Out of scope:** importing CSV; choosing a delimiter; exporting a filtered subset.
- **Files likely touched:** `src/service/orders.js`, `src/store/orders-store.js`, `src/cli/main.js`, `test/orders.test.js`
- **Layers involved:** cli, service, store

## Technical Considerations
- **Data model:** unchanged.
- **Interface:** new service export `exportOrders(path, file)`; new CLI command `orders export FILE`.
- **Layering:** the service never touches the filesystem; the file is written by the store.
