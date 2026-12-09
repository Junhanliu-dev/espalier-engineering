# Critical Paths

## Entry point
One: the `orders` binary, `src/cli/main.js` (`package.json` `bin`).

```
orders add CUSTOMER CENTS | list [STATUS] | pay ID | cancel ID | refund ID [CENTS]
```

## Primary flows

### Create an order — `orders add ada 1250`
`src/cli/main.js` → `createOrder` (`src/service/orders.js`) → `loadOrders` /
`saveOrders` (`src/store/orders-store.js`) → `formatOrder` (`src/service/format.js`).
The CLI converts `CENTS` with `Number()`; the service rejects a missing customer
and any amount that is not a positive integer, then assigns `id`, `status:
'pending'`, and `createdAt`, appends, and saves.

### Pay / cancel — `orders pay 1`, `orders cancel 1`
`src/cli/main.js` → `payOrder` / `cancelOrder` → `transition()` → store.
`transition` loads all orders, finds by string id, throws if missing or not in
the expected current status (`pending` for both), sets the new status, saves.

### Refund — `orders refund 1`, `orders refund 1 500`
`src/cli/main.js` → `refundOrder` → `transition()` → store. The CLI converts
`CENTS` with `Number()` when it is given; the service rejects an amount that is
not a positive integer, requires the order to be `paid`, and rejects an amount
above what is still refundable. With no amount it refunds the remainder.
`refundedCents` accumulates; the order becomes `refunded` when it equals
`amountCents` and otherwise stays `paid`.

### List — `orders list [STATUS]`
`src/cli/main.js` → `listOrders` → `loadOrders`. Returns every order, or those
whose status equals the filter. Prints `no orders` when empty. Read-only.

### Failure
Any throw from the service or store lands in the single catch in `main.js`:
`error: <message>` on stderr, exit code 1. An unknown command prints usage and
exits 1.

## Modification hotspots
The history is too short to rank files by churn; these are the places a change lands by construction.
- `src/service/orders.js` — every new rule, field, or transition.
- `src/cli/main.js` — every new command (a dispatch branch plus the usage line).
- `test/orders.test.js` — every behaviour change.
- `package.json` `build` script — every new `src/` file.
- `src/service/format.js` — any change to how an order is displayed; its exact output is asserted in tests.

## Checks
`npm run build && npm run lint && npm test` — the same three the pre-push gate runs.
