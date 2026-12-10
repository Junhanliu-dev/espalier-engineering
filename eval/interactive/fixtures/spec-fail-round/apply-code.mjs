// Writes the seeded implementation into the project (cwd = project root).
import { readFileSync, writeFileSync } from 'node:fs';
const edit = (file, fn) => writeFileSync(file, fn(readFileSync(file, 'utf8')));
const must = (s, a, b) => { if (!s.includes(a)) throw new Error('anchor missing: ' + a); return s.replace(a, b); };

edit('src/store/orders-store.js', (s) => s + `
export function writeText(file, text) {
  writeFileSync(file, text);
}
`);

edit('src/service/orders.js', (s) => must(s,
  "import { loadOrders, saveOrders } from '../store/orders-store.js';",
  "import { loadOrders, saveOrders, writeText } from '../store/orders-store.js';") + `
const CSV_HEADER = 'id,customer,amountCents,status';

// Writes every order to file as CSV, in id order. Returns the number written.
export function exportOrders(path, file) {
  if (!file || typeof file !== 'string') throw new Error('file is required');
  const orders = loadOrders(path);
  if (orders.length === 0) return 0;
  const rows = orders.map((o) => [o.id, o.customer, o.amountCents, o.status].join(','));
  writeText(file, [CSV_HEADER, ...rows].join('\\n') + '\\n');
  return orders.length;
}
`);

edit('src/cli/main.js', (s) => {
  s = must(s, "import { cancelOrder, createOrder, listOrders, payOrder, refundOrder } from '../service/orders.js';",
    "import { cancelOrder, createOrder, exportOrders, listOrders, payOrder, refundOrder } from '../service/orders.js';");
  s = must(s, "  } else {\n    console.log('usage:",
    "  } else if (cmd === 'export') {\n    console.log(`exported ${exportOrders(DATA, args[0])} orders`);\n  } else {\n    console.log('usage:");
  return must(s, '| refund ID [CENTS]>', '| refund ID [CENTS] | export FILE>');
});

edit('test/orders.test.js', (s) => must(s, "import { ", "import { existsSync, mkdtempSync as mkExportDir, readFileSync as readExport, writeFileSync as writeExport } from 'node:fs';\nimport { tmpdir as exportTmp } from 'node:os';\nimport { join as joinExport } from 'node:path';\nimport { exportOrders } from '../src/service/orders.js';\nimport { ") + `
test('exportOrders writes the header and one row per order in id order, overwriting the file', () => {
  const dir = mkExportDir(joinExport(exportTmp(), 'export-'));
  const p = joinExport(dir, 'orders.json');
  const file = joinExport(dir, 'out.csv');
  createOrder(p, { customer: 'ada', amountCents: 1250 });
  createOrder(p, { customer: 'bob', amountCents: 800 });
  writeExport(file, 'stale');
  assert.equal(exportOrders(p, file), 2);
  assert.equal(readExport(file, 'utf8'), 'id,customer,amountCents,status\\n1,ada,1250,pending\\n2,bob,800,pending\\n');
});

test('exportOrders rejects a missing file and writes nothing', () => {
  const dir = mkExportDir(joinExport(exportTmp(), 'export-'));
  const p = joinExport(dir, 'orders.json');
  createOrder(p, { customer: 'ada', amountCents: 1250 });
  assert.throws(() => exportOrders(p, undefined), /file is required/);
  assert.equal(existsSync(joinExport(dir, 'out.csv')), false);
});
`);
