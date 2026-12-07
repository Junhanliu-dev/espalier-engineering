## MOCK CONTEXT

The following is the ENTIRE project for this eval: the layer rules, the two
wiki pages triage reads, and the full list of source files. Nothing else
exists on disk.

### espalier/rules/engineering-structure.md

```markdown
# Engineering Structure

| Layer | Path | May import |
|-------|------|------------|
| ui | `src/ui/` | lib |
| api | `src/api/` | services, lib |
| services | `src/services/` | repositories, lib |
| repositories | `src/repositories/` | models, lib |
| models | `src/models/`, `db/migrations/` | lib |
| cli | `src/cli/` | services, lib |
| lib | `src/lib/` | — |
```

### espalier/wiki/critical-paths.md

```markdown
# Critical Paths

## Checkout
`src/api/routes/checkout.ts` → `src/services/checkout/submitOrder.ts` →
`src/services/pricing/applyDiscount.ts` → `src/repositories/orderRepository.ts`.
Charges the customer; a regression here loses money.

## Refunds
`src/api/routes/refunds.ts` → `src/services/refunds/issueRefund.ts` →
`src/repositories/refundRepository.ts`.

## Login and session
`src/api/routes/auth.ts` → `src/services/auth/login.ts`, `src/services/auth/session.ts`,
`src/api/middleware/requireAdmin.ts`.
```

### espalier/wiki/data-models.md

```markdown
# Data Models

- **User** (`src/models/user.ts`) — id, email, role, passwordHash.
- **Order** (`src/models/order.ts`) — id, ownerId, status, total, lines. Feeds
  checkout, refunds and the order-history page.
- **Refund** (`src/models/refund.ts`) — id, orderId, amount, status.
- **Product** (`src/models/product.ts`) — id, sku, title, price.

Schemas change only through a migration under `db/migrations/`.
```

### Source files (complete list)

```
README.md
db/migrations/001_init.sql
src/api/controllers/profileController.ts
src/api/controllers/searchController.ts
src/api/middleware/requireAdmin.ts
src/api/routes/auth.ts
src/api/routes/checkout.ts
src/api/routes/refunds.ts
src/api/routes/search.ts
src/cli/reindex.ts
src/lib/sku.ts
src/lib/sort.ts
src/models/order.ts
src/models/product.ts
src/models/refund.ts
src/models/user.ts
src/repositories/orderRepository.ts
src/repositories/productRepository.ts
src/repositories/refundRepository.ts
src/services/auth/login.ts
src/services/auth/session.ts
src/services/checkout/submitOrder.ts
src/services/orders/cancelOrder.ts
src/services/pricing/applyDiscount.ts
src/services/refunds/issueRefund.ts
src/services/search/searchProducts.ts
src/ui/components/Footer.tsx
src/ui/components/ProductCard.tsx
src/ui/components/ReviewCard.tsx
src/ui/components/SearchEmptyState.tsx
src/ui/components/Sidebar.tsx
src/ui/components/SidebarIcon.tsx
src/ui/pages/AccountPage.tsx
src/ui/pages/CartPage.tsx
src/ui/pages/CheckoutPage.tsx
src/ui/pages/HomePage.tsx
src/ui/pages/OrderHistoryPage.tsx
src/ui/pages/ProductPage.tsx
src/ui/pages/SearchPage.tsx
src/ui/pages/SettingsPage.tsx
```
