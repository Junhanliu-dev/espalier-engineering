// Service layer: presentation helpers shared by CLI commands.
export function formatAmount(cents) {
  return `$${(cents / 100).toFixed(2)}`;
}

export function formatOrder(order) {
  const line = `#${order.id} ${order.customer} ${formatAmount(order.amountCents)} [${order.status}]`;
  if (!(order.refundedCents > 0)) return line;
  return `${line} refunded ${formatAmount(order.refundedCents)}`;
}
