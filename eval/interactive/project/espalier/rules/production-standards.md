# Production Standards

> Code that reaches Stage 7 runs in production. For any code path that calls an
> external system, serves a request, moves data, or changes a schema: it must
> stay **debuggable when it breaks, bounded when it grows, and safe when it is
> retried or rolled back.** These seeds are universal — they hold regardless of
> what init discovered. The `{discovered}` columns carry THIS project's own
> mechanisms; when a discovered mechanism exists, use it — never invent a
> parallel one.

This rule is always loaded. `harness-coder` applies it while writing,
`harness-reviewer` enforces it with the severity tiers below. It complements
[[security-standards]] (trust boundary) — this rule is about staying up and
losing nothing; that one is about hostile input.

## Severity Tiers (how the reviewer files a violation)

- **P0 — data-loss class (hard-blocks the Stage 4 fixpoint loop):** a
  destructive or irreversible migration without explicit sign-off; an unbounded
  write/delete path (no limit, no scoping predicate); an error swallowed on a
  money / state / persistence path (failure continues as if it succeeded).
- **P1 — production-readiness class (must fix before Stage 7):** missing
  timeout or failure handling on an external call; unbounded list query on a
  request path; missing structured log on a new endpoint/consumer; a mutating
  consumer/webhook that is not idempotent; read-modify-write on shared mutable
  state across a request boundary; unbounded fan-out (N calls in a loop) on a
  request path.
- **P2/P3** — improvements (better log context, tighter bounds), not blockers.

A P1 loops the panel via the verdict word: the security auditor and the
reviewer both emit `FAIL` while any P0 **or P1** is open, and the gate
re-spawns the coder on any non-PASS verdict — so P1s are fixed before Stage 7
by construction, sharing the same `max-code-rounds` counter. Nothing above P2
may be waved through on "it works".

## Resilience (universal seeds)

| Concern | Required | Project mechanism (discovered) |
|---|---|---|
| External calls (HTTP/RPC/DB/queue/third-party SDK) | explicit **timeout** + a decided **failure behaviour** (retry with backoff, fallback, or propagate-with-context — chosen, not defaulted) | none found — seed binds as written (the codebase makes no external calls; its only I/O is the synchronous local file in `src/store/orders-store.js:6`) |
| List/collection reads on request paths | **bounded** — pagination, limit, or a hard cap; no "return the whole table" | none found — seed binds as written (`listOrders` returns every matching order, `src/service/orders.js:19`) |
| Shared mutable state (counters, balances, stock, statuses) | applied **atomically** at the store (transaction, atomic op, optimistic lock) — never read-modify-write across a request boundary | none found — seed binds as written (a mutation is whole-file load, change, whole-file rewrite, `src/service/orders.js:36`; there is no lock or atomic rename) |
| Fan-out (N calls in a loop) | bounded concurrency or batching on request paths; no unbounded `Promise.all` over user-sized input | none found — seed binds as written (no fan-out exists) |

## Observability (universal seeds)

| Concern | Required | Project mechanism (discovered) |
|---|---|---|
| New endpoint / handler / consumer | at least one **structured log** with enough context to debug a 3am page: actor (who), entity id (what), outcome (result/error). Use the project's logger — never `console.log` / `print` if a logger exists | none found — seed binds as written; there is no logger. Command output is `console.log` in `src/cli` only, enforced by lint (`scripts/lint.js:13`) |
| Errors | **never swallowed** — an empty catch, a caught-and-ignored promise rejection, or a bare `except: pass` on a code path that matters is a defect. Failures log at error level WITH the cause, then follow the project's error pattern | the service throws `Error` with a readable message; the CLI's single catch prints `error: <message>` to stderr and sets exit code 1 (`src/cli/main.js:25`) |
| Failure visibility | a failed external call or consumer message must be distinguishable from "never ran" in the logs | a failed command exits 1 with an `error:` line on stderr; a successful one prints the order line and exits 0 (`src/cli/main.js:27`) |

## Data Safety (universal seeds)

| Concern | Required | Project mechanism (discovered) |
|---|---|---|
| Schema migrations | **expand → migrate → contract.** New columns nullable-or-defaulted first; code ships reading both shapes; destructive steps (drop/rename/narrow) land in a LATER change after the code no longer needs the old shape | none found — seed binds as written (the orders file is a bare JSON array with no schema version; a new field must be readable when absent from existing records) |
| Destructive operations (drop, bulk delete, truncate, irreversible transform) | require an explicit line in requirements.md acceptance criteria — a migration the requirement never asked for is a **P0** | — |
| Mutating consumers / webhooks / retried jobs | **idempotent** — a redelivered message or retried job must not double-apply (dedupe key, upsert, or idempotency token) | none found — seed binds as written (no consumers exist). `transition()` makes a repeated `pay` / `cancel` fail rather than re-apply (`src/service/orders.js:34`) |
| Backfills / data transforms | resumable and bounded (chunked, progress-tracked) — never one unbounded UPDATE over a production table | none found — seed binds as written |

## Failure-Mode Tests (a coding-stage duty)

Production code is proven by how it fails, not only how it succeeds. For each
NEW external-call path the change introduces, the coder writes at least one
failure-mode test alongside the code (Stage 3 under folded test-mode; the
serial test pass otherwise): the dependency times out / errors / returns
garbage → assert
the decided failure behaviour happens (fallback used, error propagated with
context, no partial write persisted). Missing failure-mode coverage on a new
external call is a **P1** at review. (Abuse tests for sensitive fields are the
[[security-standards]] contract — this is additional, not instead.)

## Project-Specific Production Conventions

- All persistence goes through `loadOrders` / `saveOrders`; no other module reads or writes the file (`src/store/orders-store.js:1`).
- A missing orders file reads as an empty list, not an error (`src/store/orders-store.js:5`).
- Validation and state checks throw before the save, so a rejected command leaves the file untouched (`src/service/orders.js:34`).
- Errors are never caught below the CLI; the one catch reports the message and fails the process (`src/cli/main.js:25`).
- The file is written pretty-printed with a trailing newline (`src/store/orders-store.js:10`).
- Absent, and weighed as risk: no atomic write (a crash mid-write can truncate the file), no lock between two concurrent invocations, no handling of a corrupt file beyond the raw `JSON.parse` message, and order ids derived from the array length (`src/service/orders.js:11`).
