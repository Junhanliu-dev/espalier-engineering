# External Services

## Services
None. The project imports no SDK and makes no network, database, queue, or
cache call. `package.json` declares no dependencies.

## The one external dependency: the local filesystem
| What | Purpose | Where configured |
|------|---------|------------------|
| Orders JSON file | the entire persistent state | path from `ORDERS_FILE`, default `orders.json` (`src/cli/main.js:6`) |

Access is confined to `src/store/orders-store.js` via synchronous `node:fs`
calls (`existsSync`, `readFileSync`, `writeFileSync`).

## Environment variables
| Name | Read in | Default | Meaning |
|------|---------|---------|---------|
| `ORDERS_FILE` | `src/cli/main.js:6` | `orders.json` | path of the orders data file |

There is no `.env` file or config module.

## Timeout / retry / fallback patterns
None, and none needed for local synchronous file I/O. The only fallback is a
missing file reading as an empty list. A read, parse, or write failure
propagates to the CLI's catch and fails the command. Writes are not atomic and
there is no locking between concurrent invocations.

If a change introduces a real external call, `espalier/rules/production-standards.md`
binds as written: explicit timeout, decided failure behaviour, and a
failure-mode test.
