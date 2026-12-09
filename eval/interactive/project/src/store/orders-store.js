// Store layer: the only code that reads or writes the orders file.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';

export function loadOrders(path) {
  if (!existsSync(path)) return [];
  return JSON.parse(readFileSync(path, 'utf8'));
}

export function saveOrders(path, orders) {
  writeFileSync(path, JSON.stringify(orders, null, 2) + '\n');
}
