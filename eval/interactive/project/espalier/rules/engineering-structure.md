# Engineering Structure

## Language & Stack
- Language: JavaScript (ES modules, `"type": "module"` — `package.json:5`), Node.js
- Framework: none — Node standard library only, no runtime or dev dependencies
- Build: the `build` script, a `node --check` syntax pass over each `src/` file (`package.json:8`)
- Test: the built-in `node:test` runner with `node:assert/strict` (`test/orders.test.js:1`)

## Project Organization
- `src/cli/` — the `orders` executable: argument parsing and printing.
- `src/service/` — order rules and presentation helpers.
- `src/store/` — reads and writes the orders JSON file.
- `test/` — one `*.test.js` per service module group, run by `node --test`.
- `scripts/` — repo tooling (the lint script); not part of the layers.

## Architectural Layers
- **cli** (`src/cli/`) — parses `process.argv`, calls the service, prints; holds no rules (`src/cli/main.js:2`).
- **service** (`src/service/`) — validation, state transitions, formatting; never touches the filesystem (`src/service/orders.js:1`).
- **store** (`src/store/`) — the only code that reads or writes the orders file (`src/store/orders-store.js:1`).

## Layer Boundaries
| From | May Call | Must Not Call |
|------|---------|---------------|
| cli | service | store |
| service | store | cli, `node:fs` |
| store | Node built-ins | cli, service |
| test | service | cli, store |

## Module Map
| Module/Package | Path | Responsibility |
|----------------|------|----------------|
| CLI entry | `src/cli/main.js` | Command dispatch (`add`, `list`, `pay`, `cancel`, `refund`), output, exit code |
| Order rules | `src/service/orders.js` | Create, list, and transition orders; input validation |
| Formatting | `src/service/format.js` | Amount and order line formatting shared by commands |
| Orders store | `src/store/orders-store.js` | Load and save the orders array as JSON |
| Lint | `scripts/lint.js` | Tabs, trailing whitespace, `console.log` outside `src/cli` |

## File Conventions
- Source files are kebab-case `.js` under the layer directory they belong to (`src/store/orders-store.js:1`).
- Every source file opens with a one-line comment naming its layer and its job (`src/service/format.js:1`).
- A new `src/` file is added to the `build` script's file list, or the build never checks it (`package.json:8`).
- Tests live in `test/` as `<subject>.test.js` and import from `../src/service/` (`test/orders.test.js:6`).
- A new CLI command is a new branch in the dispatch chain plus an entry in the usage line (`src/cli/main.js:22`).

## Not Precedent
<!-- ESPALIER NOT PRECEDENT v1 — managed anchor; evidence-refreshed, one line per entry, keep this comment -->
- None evidenced at init.
