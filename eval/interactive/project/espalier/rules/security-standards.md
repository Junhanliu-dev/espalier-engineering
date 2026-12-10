# Security Standards

> **The frontend is untrusted input. The backend is the trust boundary.** For any
> value that affects money, identity, permission, data ownership, or a persistent
> write: never trust what the client sent. Re-derive it from the session,
> re-authorize it against the actor, and recompute it from the source of truth
> before it is used in a decision or written to any persistent store. A value that
> arrived in a request is a *claim*, not a *fact*.

This rule is always loaded. `harness-coder` reads it before writing code,
`harness-security` audits against it, and `harness-reviewer` honors it. See
[[espalier-security]] for the audit checklist and abuse-test recipe.

## The Trust Boundary (this project)

shop-orders is a local, single-user CLI: there is no network surface, no session, and no multi-user model. The boundary is between what the invoker types (and what the orders file contains) and what the service writes back.

- **Entry points** (where client data enters): command-line arguments (`src/cli/main.js:7`), the `ORDERS_FILE` environment variable naming the data file (`src/cli/main.js:6`), and the parsed contents of that file (`src/store/orders-store.js:6`)
- **Caller identity** (how the backend knows *who* is calling): NONE — no authentication; the caller is whoever runs the process, with that user's filesystem rights. `customer` is a free-text label on an order, not an authenticated actor (`src/service/orders.js:8`)
- **Ownership enforcement** (how the backend proves the actor may touch an object): NONE FOUND — treat as a gap the moment the tool gains more than one user or a network surface; today any order id the invoker supplies is loaded and mutated (`src/service/orders.js:32`)
- **Request validation** (where/what library validates input at the edge): no library; hand-written guard clauses in the service layer (`src/service/orders.js:8`). The CLI coerces types only, and file contents are parsed without shape validation

## Sensitive Field Taxonomy

A field is **sensitive** if it lands on any of these five risk axes. Sensitive
fields must never be trusted as sent by the client. The seed patterns are
universal; the discovered column is this project's own names.

| Risk axis | What it governs | Seed patterns (always sensitive) | Project-specific (discovered) |
|---|---|---|---|
| **money** | value / quantity that moves money or inventory | `price`, `amount`, `total`, `cost`, `fee`, `discount`, `balance`, `stock`, `quantity` | `amountCents`, `refundedCents` |
| **identity** | who the actor *is* | `userId`, `accountId`, `customerId`, `sub`, actor `email` | `customer` (a label today; sensitive once it identifies an actor) |
| **permission** | what the actor *may do* | `role`, `isAdmin`, `scope`, `permission`, `grants`, `plan`, `tier` | none found |
| **owner** | which object the actor may touch | `orderId`, `cartId`, `ownerId`, `tenantId`, `projectId`, any resource id in path/body | order `id` (the `pay` / `cancel` argument), the `ORDERS_FILE` path |
| **state** | server-controlled lifecycle | `status`, `state`, `approved`, `paid`, `verified`, `published` | `status` (one of `STATUSES`), `createdAt` |

## Required Controls (per axis)

- **identity → re-derive from the session; never accept from the request.**
  `userId` / `accountId` / `sub` that identify the *actor* come from the
  authenticated session only — never from the request body or path. Do not merely
  "check" a client-supplied actor id (an attacker can send their own correct id and
  pass); refuse to accept it from the client at all.
- **owner → object-level authorization (defeats BOLA / IDOR).** Before reading or
  writing an *object* addressed by a client-supplied resource id, assert the session
  actor *owns* it or holds a role that permits it. A client-supplied id is a
  **lookup key, never an authorization**. Prefer a query scoped by owner
  (`find_where(id, ownerId=session.actor)`) so "not yours" and "not found" return
  the same 404 — no existence oracle. *(User 1's request carrying `cartId=2` must not
  return cart 2.)*
- **money → recompute from the source of truth.** Never persist a `price` / `amount`
  / `total` the client sent. Look the authoritative value up server-side (catalog,
  ledger, pricing service) and compute from that. A client-sent monetary value is
  display-only. *(A tampered `price=0.01` must be ignored, not charged.)*
- **permission → decide server-side; never bind from the body.** `role` / `isAdmin`
  / `scope` come from the session or an authorization store. Never mass-assign them
  from the request body. *(`isAdmin=true` in a profile update must not stick.)*
- **state → enforce the server-side state machine.** Validate both that the
  transition is legal *and* that this actor may perform it. A client cannot set
  `status=paid` / `approved` / `published` directly.
- **stock / balance → validate ranges and apply atomically.** Reject negative or
  over-limit quantities; check-and-decrement against the source of truth atomically
  — no read-then-write race that lets a value go negative.

## Mass Assignment

Never spread a raw request body into a persistence call
(`update(req.body)` / `Model(**request)` / `{...req.body}`). Bind an **explicit
allow-list** of client-settable fields. No field from the taxonomy above is ever
on that allow-list.

## Abuse Tests (required for every sensitive field a change touches)

A control is not trusted until a test proves it holds. For each sensitive field a
change reads or writes, there MUST be a negative test that:

1. **tampers** the value (foreign id, `$0.01` price, `isAdmin=true`, illegal status),
2. asserts the request is **rejected** (the project's convention — `403` / `404` /
   `422`), and
3. asserts the **persistent store is unchanged**.

The `harness-security` audit emits the exact list of fields requiring such a
test; the post-panel contract phase writes them and the contract delta
review blocks if any is missing (serial test-mode: Stage 5 writes, Stage 6
blocks).

## Project-Specific Security Conventions

- `amountCents` is accepted only as a positive integer (`src/service/orders.js:9`).
- `status` is never taken from the caller on create: a new order is always `pending` (`src/service/orders.js:11`).
- `status` changes only through `transition()`, which rejects any order not in the expected current status (`src/service/orders.js:34`).
- `id` and `createdAt` are assigned by the service, never supplied by the caller (`src/service/orders.js:11`).
- The service builds the stored order from named fields; it never spreads caller input into the record (`src/service/orders.js:11`).
- A rejected operation throws before `saveOrders`, so the file is unchanged (`src/service/orders.js:33`).
- Rejection in this project is a thrown `Error` surfaced as exit code 1, not an HTTP status; an abuse test asserts `assert.throws` and then re-reads the orders to prove the store is unchanged (`test/orders.test.js:28`).
- Absent, and to be weighed by the auditor: no caller identity, no ownership check, no validation of the file's contents on load, and no check that a `list` status filter is one of `STATUSES`.
