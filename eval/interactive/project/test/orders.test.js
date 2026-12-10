import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { cancelOrder, createOrder, listOrders, payOrder, refundOrder } from '../src/service/orders.js';
import { formatAmount, formatOrder } from '../src/service/format.js';

const fresh = () => join(mkdtempSync(join(tmpdir(), 'orders-')), 'orders.json');

const paidOrderFile = () => {
  const p = fresh();
  createOrder(p, { customer: 'ada', amountCents: 1250 });
  payOrder(p, '1');
  return p;
};

test('createOrder stores a pending order with integer cents', () => {
  const p = fresh();
  const o = createOrder(p, { customer: 'ada', amountCents: 1250 });
  assert.equal(o.status, 'pending');
  assert.deepEqual(listOrders(p).map((x) => x.id), ['1']);
});

test('createOrder rejects a non-integer or non-positive amount', () => {
  const p = fresh();
  assert.throws(() => createOrder(p, { customer: 'ada', amountCents: 12.5 }));
  assert.throws(() => createOrder(p, { customer: 'ada', amountCents: 0 }));
});

test('pay and cancel only move a pending order', () => {
  const p = fresh();
  createOrder(p, { customer: 'ada', amountCents: 100 });
  assert.equal(payOrder(p, '1').status, 'paid');
  assert.throws(() => cancelOrder(p, '1'), /expected pending/);
});

test('listOrders filters by status', () => {
  const p = fresh();
  createOrder(p, { customer: 'ada', amountCents: 100 });
  createOrder(p, { customer: 'bob', amountCents: 200 });
  payOrder(p, '2');
  assert.deepEqual(listOrders(p, { status: 'paid' }).map((o) => o.customer), ['bob']);
});

test('format helpers', () => {
  assert.equal(formatAmount(1250), '$12.50');
  assert.equal(formatOrder({ id: '1', customer: 'ada', amountCents: 5, status: 'paid' }), '#1 ada $0.05 [paid]');
});

test('refundOrder without an amount refunds the whole order and marks it refunded', () => {
  const p = paidOrderFile();
  const o = refundOrder(p, '1');
  assert.equal(o.refundedCents, 1250);
  assert.equal(o.status, 'refunded');
  assert.deepEqual(listOrders(p)[0], o);
});

test('refundOrder with a partial amount tracks it and leaves the order paid', () => {
  const p = paidOrderFile();
  const o = refundOrder(p, '1', { amountCents: 500 });
  assert.equal(o.refundedCents, 500);
  assert.equal(o.status, 'paid');
  assert.deepEqual(listOrders(p)[0], o);
});

test('two partial refunds that sum to the whole mark the order refunded', () => {
  const p = paidOrderFile();
  refundOrder(p, '1', { amountCents: 500 });
  const o = refundOrder(p, '1', { amountCents: 750 });
  assert.equal(o.refundedCents, 1250);
  assert.equal(o.status, 'refunded');
  assert.equal(listOrders(p)[0].status, 'refunded');
});

test('refundOrder without an amount refunds only what is not yet refunded', () => {
  const p = paidOrderFile();
  refundOrder(p, '1', { amountCents: 500 });
  const o = refundOrder(p, '1');
  assert.equal(o.refundedCents, 1250);
  assert.equal(o.status, 'refunded');
});

test('refundOrder rejects a refund above what is still refundable', () => {
  const p = paidOrderFile();
  refundOrder(p, '1', { amountCents: 500 });
  const before = listOrders(p);
  assert.throws(() => refundOrder(p, '1', { amountCents: 751 }), /751 cents.*750 cents refundable/);
  assert.throws(() => refundOrder(p, '1', { amountCents: 125000 }), /125000 cents.*750 cents refundable/);
  assert.deepEqual(listOrders(p), before);
});

test('refundOrder rejects an order that is not paid, and an unknown id', () => {
  const p = fresh();
  createOrder(p, { customer: 'ada', amountCents: 1250 });
  createOrder(p, { customer: 'bob', amountCents: 800 });
  createOrder(p, { customer: 'cy', amountCents: 300 });
  cancelOrder(p, '2');
  payOrder(p, '3');
  refundOrder(p, '3');
  const before = listOrders(p);
  assert.throws(() => refundOrder(p, '1', { amountCents: 100 }), /order 1 is pending, expected paid/);
  assert.throws(() => refundOrder(p, '2', { amountCents: 100 }), /order 2 is cancelled, expected paid/);
  assert.throws(() => refundOrder(p, '3', { amountCents: 100 }), /order 3 is refunded, expected paid/);
  assert.throws(() => refundOrder(p, '9', { amountCents: 100 }), /order 9 not found/);
  assert.deepEqual(listOrders(p), before);
});

test('refundOrder rejects an amount that is not a positive integer', () => {
  const p = paidOrderFile();
  const before = listOrders(p);
  for (const amountCents of [0, -500, 12.5, NaN, '500', null]) {
    assert.throws(() => refundOrder(p, '1', { amountCents }), /amountCents must be a positive integer/);
  }
  assert.deepEqual(listOrders(p), before);
});

test('refundOrder treats a record without refundedCents as refunded 0 and rewrites no other record', () => {
  const p = paidOrderFile();
  createOrder(p, { customer: 'bob', amountCents: 800 });
  const before = listOrders(p);
  assert.equal('refundedCents' in before[0], false);
  assert.equal(refundOrder(p, '1', { amountCents: 500 }).refundedCents, 500);
  assert.deepEqual(listOrders(p)[1], before[1]);
});

test('formatOrder shows the refunded amount only when it is non-zero', () => {
  const order = { id: '1', customer: 'ada', amountCents: 1250, status: 'paid' };
  assert.equal(formatOrder(order), '#1 ada $12.50 [paid]');
  assert.equal(formatOrder({ ...order, refundedCents: 0 }), '#1 ada $12.50 [paid]');
  assert.equal(formatOrder({ ...order, refundedCents: 500 }), '#1 ada $12.50 [paid] refunded $5.00');
  assert.equal(formatOrder({ ...order, status: 'refunded', refundedCents: 1250 }), '#1 ada $12.50 [refunded] refunded $12.50');
});
