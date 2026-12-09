# shop-orders

A tiny order-tracking CLI. Three layers: `src/cli` (arguments and printing) →
`src/service` (order rules) → `src/store` (the JSON file). Amounts are integer
cents. Run `npm run build && npm run lint && npm test`.
