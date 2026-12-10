# Coding Standards

## Discovered Conventions
- ES modules with named exports only; no default exports (`src/service/format.js:2`).
- Relative imports carry the explicit `.js` extension (`src/cli/main.js:3`).
- Node built-ins are imported with the `node:` prefix (`src/store/orders-store.js:2`).
- Named imports are listed alphabetically (`src/cli/main.js:3`).
- Exported functions are `function` declarations; arrow functions are for callbacks (`src/service/orders.js:19`).
- Service functions take the orders file `path` as their first argument; no module holds the path or the orders in state (`src/service/orders.js:7`).
- Options are passed as a destructured object after the positional arguments (`src/service/orders.js:17`).
- All file I/O is synchronous; the codebase has no promises or `async` (`src/store/orders-store.js:6`).
- Helpers used by one module stay un-exported at the bottom of that module (`src/service/orders.js:30`).
- Single quotes, semicolons, two-space indent, no tabs, no trailing whitespace (`scripts/lint.js:11`).
- Amounts are integer cents in a field named `amountCents`; formatting to dollars happens only at output (`src/service/format.js:3`).

## Type Discipline
- Plain JavaScript: no TypeScript, no JSDoc types, no classes; orders are object literals (`src/service/orders.js:11`).
- Runtime guards stand in for types at the service entry: `typeof` and `Number.isInteger` (`src/service/orders.js:9`).
- Ids are strings, including in comparisons (`src/service/orders.js:32`).
- Timestamps are ISO-8601 strings (`src/service/orders.js:11`).

## Error Handling Pattern
The service throws a plain `Error` with a lowercase, user-readable message; nothing
between the service and the CLI catches it. The CLI's single `try`/`catch` prints
`error: <message>` to stderr and sets `process.exitCode = 1` (`src/cli/main.js:25`).

```js
if (!order) throw new Error(`order ${id} not found`);
```

- Guards come first, one per line, before any load or write (`src/service/orders.js:8`).
- Messages name the offending value and the expectation (`src/service/orders.js:34`).
- The exit code is set through `process.exitCode`; `process.exit()` is not called in `src/` (`src/cli/main.js:27`).

## Naming Conventions
| Element | Convention | Example |
|---------|-----------|---------|
| Files | kebab-case `.js`; tests `<subject>.test.js` | `src/store/orders-store.js` |
| Functions | camelCase verb + noun | `createOrder`, `loadOrders`, `formatAmount` |
| Types | none — plain object literals | `{ id, customer, amountCents, status, createdAt }` |
| Constants | UPPER_SNAKE_CASE at module top | `STATUSES` (`src/service/orders.js:4`) |

Beyond casing, a name STATES what it holds or does — a reader who has not
opened the body can tell. Public/exported names (functions, endpoints, DB
columns, event fields) are contracts: a cryptic public name blocks review
(harness-reviewer Readability Review, P1). Internal terseness the project
itself uses consistently (`o` for an order in a callback, `err` in a catch, `cmd`/`args` in the CLI) is fine.

## Comments & Docstrings
- Density: sparse — one header line per file, plus a line where a constraint is invisible in the code (`src/service/orders.js:6`).
- Docstrings: none; no JSDoc anywhere.
- What earns a comment: the file's layer and job, and a rule the code cannot show.
- Match the observed density — a comment states a constraint the code cannot
  show; never narrate what the next line does.
- Keep comments SHORT: one plain, easy-to-read line beats a paragraph. A
  comment that needs several sentences is explanation that belongs in the
  change's docs, not the code. (A documented project convention requiring
  fuller docstrings outranks this default.)
- Default to NO comment: add one only for a constraint the code cannot
  show. No section banners, no doc-blocks restating a signature, no
  narration, no restating the code in prose — delete any comment that
  merely repeats what the line already says.
- A deliberate shortcut with a known ceiling carries the one allowed line,
  in this project's comment syntax: `ceiling: <limit>; <trigger>` — one
  per shortcut, greppable (`harness-coder.md` → Solution Selection Ladder).

## Readable by Default
- No magic values: a literal on a decision path (threshold, limit, retry
  count, timeout, rate, status string) is never inlined — it becomes a
  named constant per the constants convention above, and when the name
  alone cannot carry what the value is or where it comes from, one short
  comment at the declaration explains it. Self-explaining literals
  (0, 1, "") stay literal.
- Flat control flow: guard clauses and early returns over nested
  conditionals; no chained one-liner doing three things.
- Small, single-purpose functions: a block that needs its own explanation
  is extracted under an intent-stating name.
- Comments are the last resort: structure the code so it explains itself
  (comment rules above).
- Observed exception: status strings appear as literals at the transition call sites (`src/service/orders.js:23`).
- Observed exception: the CLI dispatches with a flat `if`/`else if` chain on `cmd` (`src/cli/main.js:10`).

## Required Patterns
- Every status change goes through `transition(path, id, from, to)`, which checks the current status before writing (`src/service/orders.js:30`).
- A mutation is load → change → save, with the save as the last step before returning (`src/service/orders.js:36`).
- Mutating service functions return the affected order (`src/service/orders.js:14`).
- The CLI converts argument strings to their types before calling the service (`src/cli/main.js:11`).
- The CLI prints through the format helpers, not its own string building (`src/cli/main.js:12`).

## Forbidden Patterns
- `console.log` outside `src/cli` — the lint fails it (`scripts/lint.js:13`).
- Filesystem access outside `src/store` (`src/store/orders-store.js:1`).
- Rules or validation in the CLI layer (`src/cli/main.js:2`).
- Floating-point amounts (`src/service/orders.js:6`).
- A third-party dependency — `package.json` declares none (`package.json:7`).

## External Calls
- None: the only I/O is the local orders file through the store (`src/store/orders-store.js:6`).

## Logging
- No logging library. Command output is `console.log` in the CLI; errors are `console.error` as `error: <message>` (`src/cli/main.js:26`).

## Validation
- Hand-written guard clauses at the top of the service function, no library; the CLI does not validate (`src/service/orders.js:8`).
