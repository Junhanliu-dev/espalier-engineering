#!/usr/bin/env node
// CLI layer: parses arguments, calls the service layer, prints. No rules here.
import { cancelOrder, createOrder, listOrders, payOrder, refundOrder } from '../service/orders.js';
import { formatOrder } from '../service/format.js';

const DATA = process.env.ORDERS_FILE || 'orders.json';
const [cmd, ...args] = process.argv.slice(2);

try {
  if (cmd === 'add') {
    const order = createOrder(DATA, { customer: args[0], amountCents: Number(args[1]) });
    console.log(formatOrder(order));
  } else if (cmd === 'list') {
    const orders = listOrders(DATA, { status: args[0] });
    if (orders.length === 0) console.log('no orders');
    for (const o of orders) console.log(formatOrder(o));
  } else if (cmd === 'pay') {
    console.log(formatOrder(payOrder(DATA, args[0])));
  } else if (cmd === 'cancel') {
    console.log(formatOrder(cancelOrder(DATA, args[0])));
  } else if (cmd === 'refund') {
    const amountCents = args[1] === undefined ? undefined : Number(args[1]);
    console.log(formatOrder(refundOrder(DATA, args[0], { amountCents })));
  } else {
    console.log('usage: orders <add CUSTOMER CENTS | list [STATUS] | pay ID | cancel ID | refund ID [CENTS]>');
    process.exitCode = cmd ? 1 : 0;
  }
} catch (err) {
  console.error(`error: ${err.message}`);
  process.exitCode = 1;
}
