# Data Models

## Entities

### Order
The only entity. There is no schema file or class; the shape is defined where an
order is built, in `createOrder` (`src/service/orders.js:11`); `refundOrder`
adds `refundedCents` on the first refund (`src/service/orders.js:37`).

| Field | Type | Set by | Notes |
|-------|------|--------|-------|
| `id` | string | service | `String(orders.length + 1)` at creation; compared as a string |
| `customer` | string | caller | required, non-empty; a free-text label |
| `amountCents` | integer | caller | positive integer cents; never a float |
| `status` | string | service | starts `pending`; one of `STATUSES` |
| `createdAt` | string | service | ISO-8601 timestamp |
| `refundedCents` | integer | service | cumulative cents refunded; absent until the first refund (absent means 0); never above `amountCents` |

### Status lifecycle
`STATUSES = ['pending', 'paid', 'shipped', 'cancelled', 'refunded']`
(`src/service/orders.js:4`).

```
pending ──pay──▶ paid
pending ──cancel──▶ cancelled
paid ──refund──▶ refunded   (a partial refund stays paid)
```

Only these three transitions are implemented, all through `transition()`.
`shipped` is declared but nothing moves an order into it.

## Where the data lives
- One JSON file holding an array of orders, pretty-printed, trailing newline.
- Path: `$ORDERS_FILE`, else `orders.json` in the working directory (`src/cli/main.js:6`). `orders.json` is gitignored.
- A missing file reads as `[]`.

## Relationships
None — a single flat collection. `customer` is a string on the order, not a reference.

## Migration pattern
None exists. The file carries no schema version and is read without shape
checks, so a change to the order shape has to stay readable against records
already on disk (treat a new field as possibly absent). See
`espalier/rules/production-standards.md` → Data Safety.
