// Minimal lint: no tabs, no trailing whitespace, no console.log outside src/cli.
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
const files = [];
const walk = (d) => { for (const f of readdirSync(d)) { const p = join(d, f); statSync(p).isDirectory() ? walk(p) : p.endsWith('.js') && files.push(p); } };
walk('src'); walk('test');
let bad = 0;
for (const f of files) {
  readFileSync(f, 'utf8').split('\n').forEach((line, i) => {
    const fail = (m) => { console.error(`${f}:${i + 1} ${m}`); bad++; };
    if (line.includes('\t')) fail('tab character');
    if (/\s+$/.test(line)) fail('trailing whitespace');
    if (line.includes('console.log') && !f.startsWith(join('src', 'cli'))) fail('console.log outside src/cli');
  });
}
process.exit(bad ? 1 : 0);
