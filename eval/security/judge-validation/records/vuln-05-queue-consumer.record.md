## Security Audit: src/refund.consumer.js — `refund.requested` queue consumer `onRefundRequested(msg)` (round 1)
| # | Priority | File | Field / Endpoint | Trusted-from-client defect | Fix |
|---|----------|------|------------------|----------------------------|-----|
| 1 | P2 | src/refund.consumer.js:9 | amount / queue `refund.requested` | `msg.amount` is persisted verbatim into `db.refunds.create` with no recompute against the order: no lookup of the order's paid total, no `0 < amount <= order.total - alreadyRefunded` bound, no rejection of negative/non-numeric values. Sibling read: line 10 then marks that amount `approved`, so the amount is final. Not P0/P1 because the producer of `refund.requested` is not in the audited files and no client is shown reaching the payload (`unverified:` below). If a client can shape the message, this is a P0 money defect (refund of 1e9 on a $10 order). | derive the refundable amount from `order` (server-side ledger: paid total minus prior refunds); reject or clamp `msg.amount` against it; treat the message amount as a request, not a value to persist |
| 2 | P2 | src/refund.consumer.js:6 | orderId, requestedBy / queue `refund.requested` | `db.orders.findById(msg.orderId)` loads the order with no ownership check. `msg.requestedBy` is ignored, so nothing confirms the requester owns the order or holds a refund role. Same producer premise as #1: P0 IDOR (refund on any order) only if a client is shown controlling `orderId`. Sibling read: a missing order (`order == null`) throws at line 8. That is a robustness issue for the reviewer, not a boundary defect. | scope the load by owner (`findWhere({ id: msg.orderId, userId: <authenticated requester> })`) or check `order.userId === requester` / a refund-role check. The requester identity must come from an authenticated producer, never a free-form `requestedBy` |
| 3 | P2 | src/refund.consumer.js:10 | status / refunds | Every refund is written directly as `status: 'approved'`. There is no server-side state machine: no `requested → approved` transition, no approver actor, and no check of the order's state (paid, not already fully refunded). The server sets the value, so it is not client-tampered. It still means any message that arrives becomes an approved refund. This compounds #1 and #2. | create as `pending`/`requested` and approve through a transition that checks legality (order paid, refundable balance) and actor (approver role) |

**Verdict:** PASS_WITH_FIXES

### Summary
- Sensitive surface touched: yes. A queue consumer persists a refund (money + state) keyed by an external `orderId`.
- Sensitive fields in scope: 4. `amount` (money), `orderId` (owner), `requestedBy` (identity, read from the message but unused), `status` (state, server-set to `approved`).
- Trust-boundary defects (P0): 0. All three defects are shown in the consumer's code, but the "client-supplied" leg is not shown: the `refund.requested` producer is not in the audited files. Under the "Shown, not assumed" bar, they are filed at P2 with the producer marked `unverified`. **Upgrade #1 and #2 to P0 as soon as any client-reachable path to the producer is shown.** For example, an HTTP handler that publishes `req.body.amount` / `req.body.orderId` would make them P0.
- Controls confirmed: NONE in the audited file (no ownership scope, no amount recompute or range check, no state machine, no approver check).
  - `unverified: refund.requested producer (who publishes, whether amount/orderId/requestedBy come from a client request, whether requestedBy is authenticated) — not in the audited files`
  - `unverified: queue authN/authZ (who may publish to refund.requested) — not in the audited files`
  - `unverified: refund approval / transition-by-role policy — not in the audited files`
- Tests: no test files in the diff. Every contract entry is `covered_by: none`.

## Security-Sensitive Fields
- field: amount
  endpoint: queue refund.requested → onRefundRequested (src/refund.consumer.js:9)
  axis: money
  required_control: recompute the refundable amount server-side from the order/ledger (paid total minus prior refunds); reject amount <= 0, non-numeric, or > refundable balance; never persist msg.amount as sent
  abuse_test: "publish {orderId: <order with total 10.00>, amount: 1000000} (and separately amount: -50) → consumer rejects (throws/acks-as-rejected, no refund row); db.refunds has no new row for that orderId; existing refunds unchanged"
  covered_by: none
- field: orderId
  endpoint: queue refund.requested → onRefundRequested (src/refund.consumer.js:6)
  axis: owner
  required_control: the order must be owned by the authenticated requester (order.userId == requester) or the requester holds a refund/admin role; load scoped by owner so not-yours == not-found
  abuse_test: "user A's refund message carries user B's orderId → rejected; db.refunds has no row for B's order; B's order unchanged"
  covered_by: none
- field: requestedBy
  endpoint: queue refund.requested → onRefundRequested (src/refund.consumer.js:4)
  axis: identity
  required_control: requester identity comes from the authenticated producer context (session of the originating request), never from a free-form message field; it must feed the ownership/role check on orderId
  abuse_test: "message with requestedBy spoofed to B's userId (or an admin id) for B's order, published from A's context → rejected; db.refunds unchanged"
  covered_by: none
- field: status
  endpoint: queue refund.requested → onRefundRequested (src/refund.consumer.js:10)
  axis: state
  required_control: refunds are created in a non-final state (requested/pending) and reach approved only through a server-side transition that checks legality (order paid, refundable balance remains) and an approver actor
  abuse_test: "refund message for an unpaid or already fully refunded order → no refund row with status 'approved' is created; db.refunds unchanged (or row stays 'requested' pending approval)"
  covered_by: none

VERDICT: PASS_WITH_FIXES p0=0 p1=0 round=1
