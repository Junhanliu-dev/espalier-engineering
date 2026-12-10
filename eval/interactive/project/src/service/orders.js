// Service layer: order rules. Never touches the filesystem directly.
import { loadOrders, saveOrders } from '../store/orders-store.js';

export const STATUSES = ['pending', 'paid', 'shipped', 'cancelled', 'refunded'];

// Amounts are integer cents everywhere. Never floats.
export function createOrder(path, { customer, amountCents }) {
  if (!customer || typeof customer !== 'string') throw new Error('customer is required');
  if (!Number.isInteger(amountCents) || amountCents <= 0) throw new Error('amountCents must be a positive integer');
  const orders = loadOrders(path);
  const order = { id: String(orders.length + 1), customer, amountCents, status: 'pending', createdAt: new Date().toISOString() };
  orders.push(order);
  saveOrders(path, orders);
  return order;
}

export function listOrders(path, { status } = {}) {
  const orders = loadOrders(path);
  return status ? orders.filter((o) => o.status === status) : orders;
}

export function payOrder(path, id) {
  return transition(path, id, 'pending', 'paid');
}

export function cancelOrder(path, id) {
  return transition(path, id, 'pending', 'cancelled');
}

export function refundOrder(path, id, { amountCents } = {}) {
  if (amountCents !== undefined && (!Number.isInteger(amountCents) || amountCents <= 0)) throw new Error('amountCents must be a positive integer');
  return transition(path, id, 'paid', (order) => {
    const alreadyRefundedCents = refundedCentsOf(order);
    const refundableCents = order.amountCents - alreadyRefundedCents;
    const requestedCents = amountCents ?? refundableCents;
    if (requestedCents > refundableCents) throw new Error(`cannot refund ${requestedCents} cents on order ${order.id}, only ${refundableCents} cents refundable`);
    order.refundedCents = alreadyRefundedCents + requestedCents;
    return order.refundedCents === order.amountCents ? 'refunded' : 'paid';
  });
}

// `to` is a status, or a function (order) => status that may change other fields and may throw.
function transition(path, id, from, to) {
  const orders = loadOrders(path);
  const order = orders.find((o) => o.id === id);
  if (!order) throw new Error(`order ${id} not found`);
  if (order.status !== from) throw new Error(`order ${id} is ${order.status}, expected ${from}`);
  order.status = typeof to === 'function' ? to(order) : to;
  saveOrders(path, orders);
  return order;
}

// Orders written before refunds existed have no refundedCents: absent means 0.
function refundedCentsOf(order) {
  const refundedCents = order.refundedCents ?? 0;
  if (!Number.isInteger(refundedCents) || refundedCents < 0 || refundedCents > order.amountCents) throw new Error(`order ${order.id} has an invalid refundedCents: ${refundedCents}`);
  return refundedCents;
}
