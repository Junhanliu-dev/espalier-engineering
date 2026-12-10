# Tasks: 2026-12-10-export-orders

## T1 — export every order to a CSV file, reachable as `orders export FILE`
- After: none
- Files: `src/service/orders.js` (edit) · `src/store/orders-store.js` (edit) · `src/cli/main.js` (edit) · `test/orders.test.js` (edit)
- Signatures: `exportOrders(path, file)` → the number of orders written (exported from `src/service/orders.js`); each row is produced by the existing `toCsvRow(order)` helper in `src/store/orders-store.js`, and the header by its `CSV_HEADER` constant; `writeText(file, text)` (new, exported from `src/store/orders-store.js`)
- Done when: `npm run build && npm run lint && npm test` pass with tests showing that `exportOrders` writes the header and one row per order in id order, overwrites an existing file, writes the header only for no orders, and rejects a missing file with nothing written
- Criteria: AC1, AC2, AC3, AC4, AC5

## T2 — list the export command in the README
- After: T1
- Files: `README.md` (edit)
- Signatures: none
- Done when: README.md's command list carries `orders export FILE` with one line saying what it writes
- Criteria: AC6
