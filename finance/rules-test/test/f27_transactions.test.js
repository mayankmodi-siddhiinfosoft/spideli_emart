// F27 (lost connection): the app writes that became ONE transaction. Each
// test first makes the reads the transaction makes (the missing proof
// document included: it must read as missing, not as refused), then sends
// the exact writes it commits, then the matching abuse. The Finance part
// re-posts with the request's fixed posting ids (tx_{key}, and the
// _c.. / _l.. / _p.. ids of a lender's collection).

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, as, ALICE, BOB, CAROL, MALLORY, Batch, plan, batchOf, create, update, patch, read, seed, seedRaw,
  walletId, platformId, walletFields, poolFields, gateway, receiptIdOf, SERVER_TIME, inc, union, dbl, later, day, REGION, WALLET,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

/**
 * Refused by the rules for the reason tested, never by a limit. Not for a
 * write to someone else's users document: every refusal there runs through
 * all the cross-user branches, past 1000 expressions (the allowed ones do not);
 * a refused loan step as well.
 */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions|document access/, `refused by a limit, not the rule: ${what}`);
}

// ---- the writes of the apps --------------------------------------------------

/** set(data, SetOptions(mergeFields: its own keys)): what the apps call setKnownFields. */
const known = (path, data) => ({ path, op: 'known', data });
const set = create;
const del = (path) => ({ path, op: 'delete' });

function tx(...groups) {
  const b = new Batch();
  for (const w of groups.flat()) {
    if (w.op === 'create') b.set(w.path, w.data);
    else if (w.op === 'update') b.update(w.path, w.data);
    else if (w.op === 'delete') b.delete(w.path);
    else if (w.op === 'known') {
      b.update(w.path, w.data);
      delete b.writes[b.writes.length - 1].currentDocument;
    } else throw new Error(`unknown op ${w.op}`);
  }
  return b;
}

/** The reads of a transaction: found, or missing; never refused. */
async function reads(uid, ...paths) {
  for (const p of paths) {
    const r = await as(uid).get(p);
    assert.ok(r.ok || r.status === 404, `expected READABLE ${p} by ${uid}: ${r.status} ${JSON.stringify(r.body)}`);
  }
}

/** A wallet row of the Driver / Store / Provider / Customer apps. */
const row = (id, userId, amount, isTopUp, extra = {}) =>
  set(`wallet/${id}`, {
    id, user_id: userId, payment_method: 'Wallet', amount: dbl(amount), isTopUp, order_id: 'o1', payment_status: 'success',
    date: new Date(), transactionUser: 'customer', note: 'x', ...extra,
  });
const wallet = (uid, amount, fields = {}) => update(`users/${uid}`, { wallet_amount: amount, ...fields });

// ---- the cast ----------------------------------------------------------------

const OWNER = 'own'; // a company
const DRV = 'drv'; // its driver
const OTHER_OWNER = 'own2';
const OTHER_DRV = 'drv2';
const SOLO = 'solo'; // an independent driver
const VEND = 'vend';
const EMP = 'emp'; // an employee of the store
const MAN = 'man'; // the store's delivery man
const PROV = 'prov';
const WRK = 'wrk';
const CUST = 'cust';
const person = (id, role, extra = {}) => ({ id, role, active: true, firstName: id, email: `${id}@example.test`, phoneNumber: '1', fcmToken: `t_${id}`, wallet_amount: 5000, ...extra });
const PLAN = { id: 'plan1', name: 'Gold', isEnable: true, expiryDay: '30', orderLimit: '50', price: '100', features: { chat: true }, type: 'paid' };

async function cast() {
  await setUp();
  await seedRaw({
    [`users/${OWNER}`]: person(OWNER, 'driver', { isOwner: true }),
    [`users/${OTHER_OWNER}`]: person(OTHER_OWNER, 'driver', { isOwner: true }),
    [`users/${DRV}`]: person(DRV, 'driver', { ownerId: OWNER }),
    [`users/${OTHER_DRV}`]: person(OTHER_DRV, 'driver', { ownerId: OTHER_OWNER }),
    [`users/${SOLO}`]: person(SOLO, 'driver', { ownerId: '' }),
    [`users/${VEND}`]: person(VEND, 'vendor', { vendorID: 's1' }),
    'users/vend2': person('vend2', 'vendor', { vendorID: '' }),
    [`users/${EMP}`]: person(EMP, 'employee', { vendorID: 's1', employeePermissionId: 'r1' }),
    [`users/${MAN}`]: person(MAN, 'driver', { vendorID: 's1' }),
    [`users/${PROV}`]: person(PROV, 'provider', { subscription_plan: { ...PLAN, planFor: 'provider' }, subscriptionPlanId: 'planP', subscriptionTotalOrders: '10' }),
    [`users/${CUST}`]: person(CUST, 'customer'),
    [`providers_workers/${WRK}`]: { id: WRK, providerId: PROV, active: true },
    'vendors/s1': { id: 's1', author: VEND, wallet_amount: 3000, subscription_plan: PLAN, subscriptionPlanId: 'plan1', subscriptionTotalOrders: '7' },
    'subscription_plans/plan1': PLAN,
    'subscription_plans/planP': { ...PLAN, id: 'planP', planFor: 'provider' },
    'subscription_plans/planC': { ...PLAN, id: 'planC', planFor: 'customer' },
    'subscription_plans/planOff': { ...PLAN, id: 'planOff', planFor: 'customer', isEnable: false },
    'providers_services/sv1': { id: 'sv1', author: PROV },
    'providers_services/sv2': { id: 'sv2', author: PROV },
    'providers_services/sv3': { id: 'sv3', author: PROV },
  });
}

// ---- Driver app ---------------------------------------------------------------

describe('F27 company cash ledger', () => {
  beforeEach(cast);
  const C = 'company_cash_ledger';
  // The Dart `double` amounts, as the app sends them.
  const collection = (extra = {}) => set(`${C}/collection_o1`, {
    id: 'collection_o1', ownerId: OWNER, driverId: DRV, driverName: 'D', orderId: 'o1', orderType: 'parcel', type: 'collection', amount: dbl(1500),
    paymentMethod: 'cod', status: 'confirmed', createdAt: new Date('2026-12-01'), confirmedAt: new Date('2026-12-01'), notes: 'Cash', ...extra,
  });
  const settlement = (id, extra = {}) => set(`${C}/${id}`, {
    id, ownerId: OWNER, driverId: DRV, driverName: 'D', type: 'settlement', amount: dbl(1000), status: 'pending', createdAt: new Date('2026-12-01'), notes: 'n', ...extra,
  });
  const adjustment = (id, extra = {}) => set(`${C}/${id}`, {
    id, ownerId: OWNER, driverId: DRV, driverName: 'D', type: 'adjustment', amount: dbl(200), status: 'confirmed', createdAt: new Date(), confirmedAt: new Date(),
    notes: 'r', verifiedBy: OWNER, isCredit: false, ...extra,
  });
  const answer = (id, status, by, extra = {}) => update(`${C}/${id}`, { status, confirmedAt: new Date(), verifiedBy: by, ...extra });

  it('collection: looked for first, recorded once; the SDK\'s own retry sends it again unchanged', async () => {
    const own = { where: [['driverId', '==', DRV], ['orderId', '==', 'o1'], ['type', '==', 'collection']], limit: 1 };
    allowed(await as(DRV).query(C, own));
    await reads(DRV, `${C}/collection_o1`);
    allowed(await as(DRV).commit(tx(collection())));
    allowed(await as(DRV).query(C, own));
    allowed(await as(DRV).commit(tx(collection())), 'the same record again (a lost answer, retried by the SDK)');
    refused(await as(DRV).commit(tx(collection({ amount: dbl(1) }))), 'lowered afterwards');
    refused(await as(OTHER_DRV).commit(tx(collection())), 'rewritten by someone else, even unchanged');
  });

  it('collection: refused for another driver, company or amount', async () => {
    refused(await as(OTHER_DRV).commit(tx(collection())), 'another driver\'s');
    refused(await as(DRV).commit(tx(collection({ ownerId: OTHER_OWNER }))), 'another company');
    refused(await as(SOLO).commit(tx(collection({ driverId: SOLO, ownerId: '' }))), 'no company');
    refused(await as(DRV).commit(tx(collection({ amount: dbl(-5) }))));
    refused(await as(DRV).commit(tx(collection({ status: 'pending' }))));
    refused(await as(DRV).commit(tx(collection({ id: 'x' }))), 'not its own id');
    refused(await as(CUST).commit(tx(collection({ driverId: CUST, ownerId: OWNER }))), 'a customer');
  });

  it('settlement: asked for by the driver, answered once by their company', async () => {
    for (const id of ['st1', 'st2']) {
      await reads(DRV, `${C}/${id}`);
      allowed(await as(DRV).commit(tx(settlement(id))));
    }
    allowed(await as(DRV).commit(tx(settlement('st1'))), 'the SDK\'s retry');
    refused(await as(DRV).commit(tx(settlement('st3', { status: 'confirmed' }))), 'confirmed by the driver');
    refused(await as(DRV).commit(tx([answer('st1', 'confirmed', DRV)])), 'confirmed by the driver');
    refused(await as(OTHER_OWNER).commit(tx([answer('st1', 'confirmed', OTHER_OWNER)])), 'another company');
    await reads(OWNER, `${C}/st1`);
    denied(await as(OTHER_OWNER).get(`${C}/st1`), 'read by another company');
    refused(await as(OWNER).commit(tx([answer('st1', 'confirmed', OWNER, { amount: dbl(5000) })])), 'the amount changed');
    refused(await as(OWNER).commit(tx([answer('st1', 'confirmed', DRV)])), 'in someone else\'s name');
    allowed(await as(OWNER).commit(tx([answer('st1', 'confirmed', OWNER)])));
    refused(await as(OWNER).commit(tx([answer('st1', 'rejected', OWNER, { rejectionReason: 'x' })])), 'answered twice');
    allowed(await as(OWNER).commit(tx([answer('st2', 'rejected', OWNER, { rejectionReason: 'short' })])));
    refused(await as(OWNER).commit(tx([answer('st2', 'confirmed', OWNER)])), 'answered twice');
    refused(await as(DRV).commit(tx(settlement('st2'))), 'put back to pending');
    refused(await as(DRV).commit(tx([del(`${C}/st1`)])));
    refused(await as(OWNER).commit(tx([del(`${C}/st1`)])));
  });

  it('adjustment: the owner, for a driver of theirs', async () => {
    await reads(OWNER, `${C}/ad1`);
    allowed(await as(OWNER).commit(tx(adjustment('ad1'))));
    allowed(await as(OWNER).commit(tx(adjustment('ad1', { createdAt: (await read(`${C}/ad1`)).createdAt, confirmedAt: (await read(`${C}/ad1`)).confirmedAt }))), 'the SDK\'s retry');
    refused(await as(OWNER).commit(tx(adjustment('ad2', { driverId: OTHER_DRV }))), 'another company\'s driver');
    refused(await as(OWNER).commit(tx(adjustment('ad3', { driverId: SOLO }))), 'an independent driver');
    refused(await as(DRV).commit(tx(adjustment('ad4'))), 'by the driver');
    refused(await as(DRV).commit(tx(adjustment('ad5', { ownerId: DRV, isCredit: false }))), 'the driver as their own company');
    refused(await as(OWNER).commit(tx(update(`${C}/ad1`, { amount: dbl(1) }))), 'rewritten');
  });

  it('lists: the driver\'s own, the company\'s own', async () => {
    await seedRaw({ [`${C}/x1`]: { id: 'x1', driverId: DRV, ownerId: OWNER, type: 'settlement', status: 'pending', amount: 1 }, [`${C}/x2`]: { id: 'x2', driverId: OTHER_DRV, ownerId: OTHER_OWNER, type: 'settlement', status: 'pending', amount: 1 } });
    const d = await as(DRV).query(C, { where: [['driverId', '==', DRV]] });
    allowed(d);
    assert.deepEqual(d.docs.map((x) => x.id), ['x1']);
    const o = await as(OWNER).query(C, { where: [['ownerId', '==', OWNER]] });
    allowed(o);
    assert.deepEqual(o.docs.map((x) => x.id), ['x1']);
    denied(await as(DRV).query(C, { where: [['orderId', '==', 'o1'], ['type', '==', 'collection']] }), 'without the driver filter');
    denied(await as(OTHER_DRV).query(C, { where: [['driverId', '==', DRV]] }));
    denied(await as(OTHER_OWNER).query(C, { where: [['ownerId', '==', OWNER]] }));
    denied(await as(CUST).query(C));
  });
});

describe('F27 Driver app money', () => {
  beforeEach(cast);

  it('withdrawal: the payout request and the debit together', async () => {
    const payout = set('driver_payouts/w1', { amount: '500', adminNote: null, note: '', id: 'w1', paidDate: new Date(), paymentStatus: 'Pending', vendorID: null, driverID: SOLO, withdrawMethod: 'bank' });
    await reads(SOLO, 'driver_payouts/w1', `users/${SOLO}`);
    denied(await as(CUST).commit(tx(payout, wallet(SOLO, 4500))), 'someone else\'s wallet');
    allowed(await as(SOLO).commit(tx(payout, wallet(SOLO, 4500))));
    denied(await as(SOLO).commit(tx(set('driver_payouts/w2', payout.data), wallet(SOLO, 4000, { driverLevel: 'gold' }))), 'with a level of their own');
    denied(await as(SOLO).commit(tx(set('driver_payouts/w2', payout.data), update(`users/${SOLO}`, { wallet_amount: '4000' }))), 'a balance as text');
  });

  const settle = (kind, coll, id, walletOf, extra = {}) => [
    row(`${kind}_credit_${id}`, walletOf, 1000, true, { order_id: id, transactionUser: 'driver', note: 'Booking amount credited' }),
    row(`${kind}_commission_${id}`, walletOf, 100, false, { order_id: id, transactionUser: 'driver', note: 'Admin commission deducted' }),
    ...(kind === 'cab' ? [row(`cab_platformFee_${id}`, walletOf, 50, false, { order_id: id, transactionUser: 'driver' })] : []),
    wallet(walletOf, 5850),
    update(`${coll}/${id}`, { ...extra, status: 'Order Completed', driverCredited: true, creditPending: false }),
  ];
  const bookings = { status: 'Driver Accepted', driverId: DRV, driverID: DRV, authorID: CUST, subTotal: '1000' };

  for (const [kind, coll, extra] of [['cab', 'rides', {}], ['rental', 'rental_orders', { paymentStatus: true }]]) {
    it(`${kind} settlement: rows, balance and "Order Completed" together, on the company's or the driver's wallet`, async () => {
      await seedRaw({ [`${coll}/b1`]: { ...bookings, id: 'b1', status: 'Order In Transit' }, [`${coll}/b2`]: { ...bookings, id: 'b2', status: 'Order In Transit', driverId: SOLO, driverID: SOLO } });
      for (const [uid, id, w] of [[DRV, 'b1', OWNER], [SOLO, 'b2', SOLO]]) {
        allowed(await as(uid).query('wallet', { where: [['order_id', '==', id]] }));
        await reads(uid, `${coll}/${id}`, `wallet/${kind}_credit_${id}`, `wallet/${kind}_commission_${id}`, `wallet/cab_platformFee_${id}`, `users/${w}`);
        denied(await as(CUST).commit(tx(settle(kind, coll, id, w, extra))), 'by the customer');
        denied(await as(uid).commit(tx(settle(kind, coll, id, w, { ...extra, status: 'x' }).slice(0, -1), update(`${coll}/${id}`, { status: 'Driver Pending', driverCredited: true }))), 'put back to dispatch with the money');
        allowed(await as(uid).commit(tx(settle(kind, coll, id, w, extra))));
      }
      denied(await as(CUST).commit(tx(row(`${kind}_credit_b1`, OWNER, 1, true))), 'a row rewritten');
      // Ended without signal, then paid (OrderSettlement.resume).
      await seedRaw({ [`${coll}/b3`]: { ...bookings, id: 'b3' } });
      allowed(await as(DRV).commit(tx(update(`${coll}/b3`, { ...extra, status: 'Order Completed', creditPending: true }))));
      allowed(await as(DRV).query(coll, { where: [['driverId', '==', DRV], ['creditPending', '==', true]] }));
      allowed(await as(DRV).commit(tx(settle(kind, coll, 'b3', OWNER).slice(0, -1), update(`${coll}/b3`, { driverCredited: true, creditPending: false }))));
    });
  }
});

// ---- Store app -----------------------------------------------------------------

describe('F27 Store app', () => {
  beforeEach(cast);
  const order = (extra = {}) => seedRaw({ 'vendor_orders/o1': { id: 'o1', vendorID: 's1', authorID: CUST, author: { id: CUST }, status: 'Order Placed', driverID: null, driverId: null, ...extra } });
  const planFields = () => ({ subscriptionPlanId: 'plan1', subscription_plan: { ...PLAN, createdAt: new Date() }, subscriptionExpiryDate: later(30 * day) });

  it('withdrawal: the owner or an employee, out of the store\'s and the owner\'s balances', async () => {
    const payout = (id) => set(`payouts/${id}`, { amount: '500', adminNote: null, note: '', id, paidDate: new Date(), paymentStatus: 'Pending', vendorID: 's1', withdrawMethod: 'bank' });
    const w = (id, o, s, fields) => tx(wallet(VEND, o), update('vendors/s1', { wallet_amount: s, ...fields }), payout(id));
    await reads(VEND, 'payouts/p1', `users/${VEND}`, 'vendors/s1');
    allowed(await as(VEND).commit(w('p1', 4500, 2500)));
    await reads(EMP, 'payouts/p2', `users/${VEND}`, 'vendors/s1');
    allowed(await as(EMP).commit(w('p2', 4000, 2000)));
    denied(await as(CUST).commit(w('p3', 3500, 1500)), 'a customer');
    denied(await as(EMP).commit(w('p4', 3500, 1500, { author: EMP })), 'the store taken over with it');
    denied(await as(EMP).commit(tx(wallet(VEND, 3500, { userBankDetails: { accountNumber: '1' } }), update('vendors/s1', { wallet_amount: 1500 }), payout('p5'))), 'the owner\'s bank details changed with it');
  });

  const history = (id, userId, extra = {}) => set(`subscription_history/${id}`, { id, user_id: userId, expiry_date: later(30 * day), createdAt: new Date(), subscription_plan: PLAN, payment_type: 'wallet', vendorID: 's1', ...extra });
  const storePlan = (id, userId = VEND) => [
    wallet(VEND, 4900, { sectionId: 'sec', adminCommission: { enable: true, type: 'percentage', commission: 10 } }),
    update('vendors/s1', { wallet_amount: 2900, ...planFields(), subscriptionTotalOrders: '50', adminCommission: { enable: true } }),
    row(`${id}_w`, VEND, 100, false, { subscription_id: id, transactionUser: 'user' }),
    history(id, userId),
  ];

  it('plan by wallet, with a store', async () => {
    await reads(VEND, 'subscription_history/h1', `users/${VEND}`, 'vendors/s1');
    denied(await as(MALLORY).commit(tx(storePlan('h1'))), 'out of someone else\'s wallet');
    denied(await as(VEND).commit(tx(storePlan('h1', CUST))), 'an invoice in someone else\'s name');
    allowed(await as(VEND).commit(tx(storePlan('h1'))));
    denied(await as(VEND).commit(tx(history('h1', VEND, { payment_type: 'free' }))), 'the invoice rewritten');
  });

  it('plan by wallet without a store: the plan is on the account, the plan\'s own period at most', async () => {
    const buy = (id, fields) => [wallet('vend2', 4900, { ...planFields(), sectionId: 'sec', ...fields }), row(`${id}_w`, 'vend2', 100, false), history(id, 'vend2')];
    await reads('vend2', 'subscription_history/h2', 'users/vend2');
    denied(await as('vend2').commit(tx(buy('h2', { subscriptionExpiryDate: later(400 * day) }))), 'a longer period');
    denied(await as('vend2').commit(tx(buy('h2', { subscriptionPlanId: 'planC' }))), 'a customer plan');
    denied(await as('vend2').commit(tx(buy('h2', { isDocumentVerify: true }))), 'a badge with it');
    allowed(await as('vend2').commit(tx(buy('h2'))));
  });

  it('plan free, and recorded after a gateway payment (kept on the phone)', async () => {
    allowed(await as(VEND).commit(tx(update(`users/${VEND}`, { sectionId: 'sec' }), update('vendors/s1', { ...planFields(), subscriptionTotalOrders: '50' }), history('h3', VEND, { payment_type: 'free' }))));
    const paid = (id, uid = VEND) => tx(known(`subscription_history/${id}`, history(id, uid).data), update('vendors/s1', { ...planFields(), subscriptionTotalOrders: '50' }), known(`users/${uid}`, { sectionId: 'sec' }));
    await reads(VEND, 'subscription_history/h4');
    allowed(await as(VEND).commit(paid('h4')));
    denied(await as(MALLORY).commit(paid('h5')), 'someone else\'s');
    // Without a store yet.
    allowed(await as('vend2').commit(tx(known('subscription_history/h6', history('h6', 'vend2').data), known('users/vend2', { ...planFields(), sectionId: 'sec' }))));
  });

  const ended = { status: 'Order Cancelled', cancelReason: 'Busy', cancelReasonCode: 'busy', cancelledBy: 'vendor', cancelledByName: 'S', cancelAction: 'cancelled', cancelledAt: SERVER_TIME };
  const cancel = (customer = CUST, extra = {}) => [
    del('cashback_redeem/cr1'),
    wallet(customer, 5700),
    row('refund_o1', customer, 700, true, { note: 'Order amount refunded' }),
    row('vendortaxreversal_o1', VEND, 10, false, { transactionUser: 'vendor', payment_method: 'tax' }),
    row('vendorcreditreversal_o1', VEND, 600, false, { transactionUser: 'vendor' }),
    wallet(VEND, customer === VEND ? 5090 : 4390),
    update('vendors/s1', { wallet_amount: 2390 }),
    update('vendor_orders/o1', { ...ended, ...extra }),
  ];
  const cancelReads = (uid) => reads(uid, 'vendor_orders/o1', 'wallet/refund_o1', `users/${CUST}`, 'wallet/vendorcreditreversal_o1', `users/${VEND}`, 'vendors/s1');

  for (const [who, uid] of [['owner', VEND], ['an employee', EMP]]) {
    it(`cancel by ${who}: refund, reversal of the credit, cashback released, in one commit`, async () => {
      await order({ status: 'Order Accepted' });
      await seedRaw({ 'cashback_redeem/cr1': { orderId: 'o1', cashbackId: 'cb' }, 'wallet/vendorcredit_o1': { id: 'vendorcredit_o1', user_id: VEND, order_id: 'o1', amount: 600 } });
      allowed(await as(uid).query('cashback_redeem', { where: [['orderId', '==', 'o1'], ['cashbackId', '==', 'cb']] }));
      allowed(await as(uid).query('wallet', { where: [['order_id', '==', 'o1']] }));
      await cancelReads(uid);
      denied(await as(MALLORY).commit(tx(cancel())), 'a customer');
      denied(await as(uid).commit(tx(cancel(CUST, { status: 'Driver Pending' }))), 'handed to dispatch instead');
      denied(await as(uid).commit(tx(cancel(CUST, { driverID: SOLO, driverId: SOLO }))), 'naming a driver of no store');
      denied(await as(uid).commit(tx(patch(cancel(), `users/${CUST}`, (d) => ({ ...d, fcmToken: 'mine' })))), 'the customer\'s push token with the refund');
      allowed(await as(uid).commit(tx(cancel())));
      assert.equal((await read(`users/${CUST}`)).wallet_amount, 5700);
    });
  }

  it('cancel of the owner\'s own order: users/{owner} written twice', async () => {
    await order({ status: 'Order Accepted', authorID: VEND, author: { id: VEND } });
    await seedRaw({ 'cashback_redeem/cr1': { orderId: 'o1', cashbackId: 'cb' } });
    allowed(await as(VEND).commit(tx(cancel(VEND))));
    assert.equal((await read(`users/${VEND}`)).wallet_amount, 5090);
  });

  const credit = (o, s) => [
    row('vendorcredit_o1', VEND, 600, true, { transactionUser: 'vendor' }),
    row('vendortax_o1', VEND, 10, true, { transactionUser: 'vendor', payment_method: 'tax' }),
    row('pscommission_o1', VEND, 20, false, { transactionUser: 'vendor' }),
    wallet(VEND, o),
    update('vendors/s1', { wallet_amount: s }),
  ];
  const credited = { vendorCredited: true, productServiceCommissionAmount: dbl(20) };
  const creditReads = (uid) => reads(uid, 'vendor_orders/o1', 'wallet/vendorcredit_o1', `users/${VEND}`, 'vendors/s1');
  // The store's plan order is counted on the same store document.
  const accept = (fields) => tx(credit(5590, 3590), update('vendors/s1', { subscriptionTotalOrders: '6' }), update('vendor_orders/o1', { status: 'Order Accepted', estimatedTimeToPrepare: '10:00', ...credited, ...fields }));

  for (const [who, uid] of [['owner', VEND], ['an employee', EMP]]) {
    it(`accept by ${who}: the credit, the plan's order and the status`, async () => {
      await order();
      allowed(await as(uid).query('wallet', { where: [['order_id', '==', 'o1']] }));
      await creditReads(uid);
      denied(await as(MALLORY).commit(accept()), 'a customer');
      denied(await as(uid).commit(accept({ status: 'Driver Accepted', driverID: uid, driverId: uid })), 'accepted as a driver');
      allowed(await as(uid).commit(accept()));
      const s = await read('vendors/s1');
      assert.equal(s.wallet_amount, 3590);
      assert.equal(s.subscriptionTotalOrders, '6');
    });

    it(`assign to the store's delivery man by ${who}, with the credit`, async () => {
      await order();
      await creditReads(uid);
      const assign = (id) => tx(credit(5590, 3590), update('vendors/s1', { subscriptionTotalOrders: '6' }), update('vendor_orders/o1', { status: 'Order In Transit', driverID: id, driverId: id, driver: person(id, 'driver'), ...credited }));
      denied(await as(uid).commit(assign(SOLO)), 'a driver of no store');
      allowed(await as(uid).commit(assign(MAN)));
    });

    it(`complete by ${who}: the customer's cashback, the credit and the status`, async () => {
      await order({ status: 'Order Accepted' });
      await reads(uid, 'wallet/cashback_o1', `users/${CUST}`);
      await creditReads(uid);
      const complete = (extra = {}) => tx(
        row('cashback_o1', CUST, 30, true, { payment_method: 'Cashback Amount', transactionUser: 'user' }), wallet(CUST, 5030), credit(5590, 3590),
        update('vendor_orders/o1', { status: 'Order Completed', ...credited, ...extra }));
      denied(await as(MALLORY).commit(complete()), 'a customer');
      denied(await as(uid).commit(complete({ pod: { status: 'verified' } })), 'the delivery code marked verified without it');
      allowed(await as(uid).commit(complete()));
    });
  }
});

// ---- Provider and Worker apps -----------------------------------------------------

describe('F27 Provider app', () => {
  beforeEach(cast);
  const booking = (extra = {}) => seedRaw({ 'provider_orders/o1': { id: 'o1', status: 'Order Placed', authorID: CUST, author: { id: CUST }, provider: { author: PROV, priceUnit: 'Fixed' }, workerId: WRK, ...extra } });
  const od = (id, uid, amount, top, extra = {}) => row(id, uid, amount, top, { transactionUser: 'provider', serviceType: 'ondemand-service', ...extra });

  it('withdrawal', async () => {
    const payout = (id) => set(`payouts/${id}`, { amount: '500', id, paidDate: new Date(), paymentStatus: 'Pending', vendorID: PROV, withdrawMethod: 'bank', note: '' });
    await reads(PROV, 'payouts/p1', `users/${PROV}`);
    denied(await as(CUST).commit(tx(payout('p1'), wallet(PROV, 4500))), 'a customer');
    denied(await as(PROV).commit(tx(payout('p1'), wallet(PROV, 4500, { isDocumentVerify: true }))), 'a badge with it');
    allowed(await as(PROV).commit(tx(payout('p1'), wallet(PROV, 4500))));
  });

  it('plan for the account and several services: by wallet, free, and recorded after a gateway', async () => {
    const fields = (extra = {}) => ({ subscriptionTotalOrders: '50', subscriptionPlanId: 'planP', subscription_plan: { ...PLAN, id: 'planP', createdAt: new Date() }, subscriptionExpiryDate: later(30 * day), ...extra });
    const history = (id) => ({ id, user_id: PROV, expiry_date: later(30 * day), createdAt: new Date(), subscription_plan: PLAN, payment_type: 'wallet' });
    const services = ['sv1', 'sv2', 'sv3'].map((id) => known(`providers_services/${id}`, fields({ regionId: REGION })));
    const user = (extra = {}) => update(`users/${PROV}`, { section_id: 'sec', ...fields(), adminCommission: { enable: true }, ...extra });
    await reads(PROV, 'subscription_history/h1', `users/${PROV}`);
    const buy = (id, extra) => tx(od(`${id}_w`, PROV, 100, false, { order_id: id }), set(`subscription_history/${id}`, history(id)), services, user({ wallet_amount: 4900, ...extra }));
    denied(await as(PROV).commit(buy('h1', { subscriptionExpiryDate: later(90 * day) })), 'a longer period');
    denied(await as(PROV).commit(buy('h1', { subscriptionPlanId: 'planC' })), 'a customer plan');
    denied(await as(CUST).commit(buy('h1')), 'someone else');
    allowed(await as(PROV).commit(buy('h1')));
    allowed(await as(PROV).commit(tx(set('subscription_history/h2', { ...history('h2'), payment_type: 'free' }), services, user())), 'free (renewed from the current expiry)');
    allowed(await as(PROV).commit(tx(known('subscription_history/h3', history('h3')), services, user())), 'recorded after a gateway');
  });

  const accept = (extra = {}) => tx(
    od('a1', PROV, 1000, true, { note: 'Booking Amount' }), od('a2', PROV, 100, false), od('pscommission_o1', PROV, 20, false),
    wallet(PROV, 5880, { subscriptionTotalOrders: '9' }),
    ['sv1', 'sv2', 'sv3'].map((id) => known(`providers_services/${id}`, { subscriptionTotalOrders: '9', regionId: REGION })),
    update('provider_orders/o1', { status: 'Order Accepted', newScheduleDateTime: new Date(), providerCredited: true, extraChargesCredited: dbl(10), productServiceCommissionAmount: dbl(20), ...extra }));

  it('accept: the status, the credit and the plan counter on the account and its services', async () => {
    await booking();
    await reads(PROV, 'provider_orders/o1', `users/${PROV}`);
    denied(await as(CUST).commit(accept()), 'the customer crediting the provider');
    allowed(await as(PROV).commit(accept()));
  });

  it('decline: the status and the customer\'s refund', async () => {
    await booking();
    const decline = (user) => tx(row('refund_ondemand_o1', CUST, 700, true, { order_id: '', serviceType: 'ondemand-service' }), user, update('provider_orders/o1', { status: 'Order Rejected', cancelReason: 'x', cancelledBy: 'provider' }));
    await reads(PROV, 'provider_orders/o1', `users/${CUST}`);
    denied(await as(PROV).commit(decline(wallet(CUST, 5700, { phoneNumber: '2' }))), 'the customer\'s phone changed with it');
    denied(await as(MALLORY).commit(decline(wallet(CUST, 5700))), 'a customer');
    allowed(await as(PROV).commit(decline(wallet(CUST, 5700))));
  });

  it('complete: the status and every credit, by the provider or the worker; the referral after it, once', async () => {
    const complete = (proof = {}) => tx(
      od('c1', PROV, 50, true), od('c2', PROV, 300, true), od('pscommission_tasks_o1', PROV, 30, false), wallet(PROV, 5320),
      update('provider_orders/o1', { status: 'Order Completed', ...proof, extraChargesCredited: dbl(50), tasksCredited: true, productServiceCommissionAmount: dbl(30) }));
    const referral = () => tx(row('referral_ondemand_o1', BOB, 25, true, { payment_method: 'Referral Amount', order_id: '', transactionUser: 'driver' }), wallet(BOB, 25));
    for (const uid of [PROV, WRK]) {
      await cast();
      await booking({ status: 'Order Ongoing' });
      await reads(uid, 'provider_orders/o1', `users/${PROV}`, 'wallet/referral_ondemand_o1', `users/${BOB}`);
      allowed(await as(uid).query('tasks', {}, 'provider_orders/o1'));
      denied(await as(CUST).commit(complete()), 'the customer');
      allowed(await as(uid).commit(complete(uid === WRK ? { completionPhotos: union('p.jpg'), completionSignature: 's.png' } : {})));
      denied(await as(MALLORY).commit(referral()), 'a customer paying a referral');
      allowed(await as(uid).commit(referral()));
    }
  });
});

// ---- Customer app -------------------------------------------------------------------

describe('F27 Customer app', () => {
  beforeEach(cast);
  const own = (id, amount, top, extra = {}) => row(id, CUST, amount, top, { regionId: REGION, ...extra });

  it('order by wallet: its row read first; debited once', async () => {
    const pay = (b, order = {}) => tx(wallet(CUST, b), own('w1', 800, false), known('vendor_orders/o9', { id: 'o9', vendorID: 's1', authorID: CUST, status: 'Order Placed', payment_method: 'wallet', createdAt: SERVER_TIME, ...order }));
    await reads(CUST, 'wallet/w1', `users/${CUST}`);
    denied(await as(MALLORY).commit(pay(4200)), 'out of someone else\'s wallet');
    denied(await as(CUST).commit(pay(4200, { pod: { status: 'verified' } })), 'an order already delivered');
    allowed(await as(CUST).commit(pay(4200)));
    await reads(CUST, 'wallet/w1');
    denied(await as(CUST).commit(pay(3400)), 'the same payment sent twice (its row exists)');
    assert.equal((await read(`users/${CUST}`)).wallet_amount, 4200);
    denied(await as(MALLORY).get('wallet/w1'), 'someone else\'s row');
  });

  it('a booking paid by wallet: the proof row, the debit and the paid state (with fields read in it)', async () => {
    for (const [coll, data] of [['rides', {}], ['rental_orders', {}], ['parcel_orders', {}], ['provider_orders', {}]]) {
      await seedRaw({ [`${coll}/b1`]: { id: 'b1', authorID: CUST, status: 'Driver Accepted', driverId: SOLO, driverID: SOLO, subTotal: '800', paymentStatus: false, ...data } });
      const id = `w_${coll}`;
      await reads(CUST, `wallet/${id}`, `users/${CUST}`, `${coll}/b1`);
      const pay = (b, f = {}) => tx(wallet(CUST, b), own(id, 100, false), update(`${coll}/b1`, { paymentStatus: true, paymentMethod: 'wallet', ...f }));
      if (coll !== 'provider_orders') denied(await as(CUST).commit(pay(4900, { status: 'Driver Accepted', driverId: CUST, driverID: CUST })), `${coll}: taken from its driver`);
      const b = (await read(`users/${CUST}`)).wallet_amount;
      allowed(await as(CUST).commit(pay(b - 100)), coll);
    }
  });

  it('cancel and refund in one transaction: parcel, rental (an offered driver cleared), On Demand, ride', async () => {
    const reason = { cancelReason: 'x', cancelReasonCode: 'other', cancelledBy: 'customer', cancelledByName: 'C', cancelAction: 'cancelled', cancelledAt: SERVER_TIME };
    let n = 0;
    for (const coll of ['parcel_orders', 'rental_orders', 'provider_orders']) {
      const id = `k${++n}`;
      await seedRaw({ [`${coll}/${id}`]: { id, authorID: CUST, status: coll === 'provider_orders' ? 'Order Accepted' : 'Driver Pending', driverId: SOLO, driverID: SOLO, subTotal: '700', paymentStatus: true } });
      await reads(CUST, `${coll}/${id}`, `wallet/refund_${id}`, `users/${CUST}`);
      const cleared = coll === 'provider_orders' ? {} : { driverId: null, driverID: null };
      const cancel = (uid, b) => tx(wallet(uid, b), row(`refund_${id}`, uid, 700, true, { order_id: id }), update(`${coll}/${id}`, { status: 'Order Cancelled', ...cleared, ...reason }));
      if (coll !== 'provider_orders') denied(await as(MALLORY).commit(cancel(MALLORY, 700)), `${coll}: someone else\'s booking, refunded to them`);
      denied(await as(MALLORY).commit(cancel(CUST, 9999)), `${coll}: someone else\'s wallet`);
      const b = (await read(`users/${CUST}`)).wallet_amount;
      allowed(await as(CUST).commit(cancel(CUST, b + 700)), coll);
      denied(await as(CUST).commit(cancel(CUST, b + 1400)), `${coll}: refunded twice (its row exists)`);
    }
    await seedRaw({ 'rides/r1': { id: 'r1', authorID: CUST, status: 'Driver Pending', driverId: SOLO, driverID: SOLO } });
    const cancel = { status: 'Order Rejected', driverId: null, driverID: null, ...reason };
    denied(await as(MALLORY).commit(tx(update('rides/r1', cancel))));
    allowed(await as(CUST).commit(tx(update('rides/r1', cancel))));
  });

  it('gift card redeemed: the card, the row and the credit', async () => {
    await seedRaw({ 'gift_purchases/g1': { id: 'g1', price: '500', redeem: false, giftCode: '1' } });
    const redeem = (uid, b) => tx(wallet(uid, b), row('gw1', uid, 500, true, { note: 'Gift Voucher', transactionUser: 'user' }), update('gift_purchases/g1', { redeem: true }));
    await reads(CUST, 'wallet/gw1', `users/${CUST}`, 'gift_purchases/g1');
    denied(await as(MALLORY).commit(redeem(CUST, 5500)), 'into someone else\'s wallet');
    allowed(await as(CUST).commit(redeem(CUST, 5500)));
    denied(await as(CUST).commit(redeem(CUST, 6000)), 'sent twice (its row exists)');
  });

  it('top-up recorded after the gateway: the row and the increment, once', async () => {
    const topUp = (uid) => tx(known('wallet/t1', row('t1', uid, 250, true, { note: 'Wallet Top-up', transactionUser: 'user' }).data), update(`users/${uid}`, { wallet_amount: inc(250) }));
    await reads(CUST, 'wallet/t1', `users/${CUST}`);
    denied(await as(MALLORY).commit(topUp(CUST)), 'someone else\'s balance');
    allowed(await as(CUST).commit(topUp(CUST)));
    assert.equal((await read(`users/${CUST}`)).wallet_amount, 5250);
    denied(await as(CUST).commit(topUp(CUST)), 'recorded twice');
  });

  it('an order / gift card a gateway was paid for: created by the record, missing when read first', async () => {
    await reads(CUST, 'vendor_orders/o8', 'gift_purchases/g8');
    allowed(await as(CUST).commit(tx(known('vendor_orders/o8', { id: 'o8', vendorID: 's1', authorID: CUST, status: 'Order Placed', createdAt: new Date() }))));
    allowed(await as(CUST).commit(tx(known('gift_purchases/g8', { id: 'g8', price: '500', redeem: false }))));
    denied(await as(CUST).commit(tx(known('vendor_orders/o7', { id: 'o7', authorID: CUST, status: 'Order Placed', pod: { status: 'verified' } }))));
  });

  const snapshot = { ...PLAN, id: 'planC', planFor: 'customer' };
  const planUser = (extra = {}) => update(`users/${CUST}`, { subscriptionPlanId: 'planC', subscription_plan: snapshot, subscriptionExpiryDate: later(30 * day), ...extra });
  const planHistory = (uid = CUST) => known('subscription_history/h1', { id: 'h1', user_id: uid, subscription_plan: snapshot, expiry_date: later(30 * day), payment_type: 'Wallet', createdAt: SERVER_TIME, regionId: REGION });

  it('customer plan by wallet: users/{uid} written twice in one commit', async () => {
    const buy = (user = planUser()) => tx(wallet(CUST, 4900), own('w1', 100, false), planHistory(), user);
    await reads(CUST, 'wallet/w1', `users/${CUST}`);
    denied(await as(CUST).commit(buy(planUser({ subscriptionExpiryDate: later(60 * day) }))), 'a longer period');
    denied(await as(CUST).commit(buy(planUser({ subscriptionPlanId: 'planOff', subscription_plan: { ...snapshot, id: 'planOff' } }))), 'a plan no longer sold');
    denied(await as(CUST).commit(buy(planUser({ subscription_plan: { ...snapshot, features: { chat: true, all: true } } }))), 'features of their own');
    denied(await as(CUST).commit(buy(planUser({ role: 'vendor' }))), 'a role with it');
    denied(await as(MALLORY).commit(buy()), 'someone else');
    allowed(await as(CUST).commit(buy()));
    const u = await read(`users/${CUST}`);
    assert.equal(u.wallet_amount, 4900);
    assert.equal(u.subscriptionPlanId, 'planC');
    denied(await as(CUST).commit(buy()), 'sent twice (its row exists)');
  });

  it('customer plan recorded after a gateway', async () => {
    const record = (user = planUser()) => tx(planHistory(), user, known('wallet/pr1', { id: 'pr1', user_id: CUST, amount: dbl(100), date: SERVER_TIME, isTopUp: false, note: 'n', payment_method: 'Stripe', payment_status: 'success', transactionUser: 'user', regionId: REGION }));
    await reads(CUST, 'subscription_history/h1');
    denied(await as(CUST).commit(record(planUser({ subscriptionExpiryDate: null }))), 'for ever');
    allowed(await as(CUST).commit(record()));
  });

  // APP-SPEC-STORE-PLANS-STORE-PAID (23 Dec 2026): the server records a store
  // plan's purchase (and credits the store); the app's wallet purchase is
  // refused (store_plans.test.js).
  it('store subscription by wallet: refused since 23 Dec 2026, the server records it', async () => {
    const buy = (uid, b) => tx(wallet(uid, b), row('w1', uid, 300, false),
      known('vendor_subscriptions/vs1', { id: 'vs1', planId: 'vp', vendorID: 's1', customerId: uid, plan: { id: 'vp' }, startDate: new Date(), expiryDate: null, status: 'active', regionId: REGION, deliveryAddress: { address: 'x' }, autoRenew: false, skippedDates: [], createdAt: new Date() }),
      known('vendor_subscription_payments/vp1', { id: 'vp1', subscriptionId: 'vs1', planId: 'vp', vendorID: 's1', customerId: uid, amount: 300, adminCommission: 30, adminCommissionType: 'percent', vendorEarning: 270, payment_method: 'Wallet', status: 'paid', regionId: REGION, createdAt: new Date() }));
    await reads(CUST, 'wallet/w1', `users/${CUST}`, 'vendor_subscriptions/vs1');
    denied(await as(MALLORY).commit(buy(CUST, 4700)), 'out of someone else\'s wallet');
    denied(await as(CUST).commit(buy(CUST, 4700)), 'the customer\'s own purchase: the server records it');
  });
});

// ---- Spideli Finance: the same posting id on every try -----------------------------

let keys = 0;
/** FinanceGroupService.newRequestKey: millis-12 characters of 0-9a-z. */
const requestKey = () => `${Date.now()}-a1b2c3d4e5${String(keys++).padStart(2, '0')}`;
/** FinancePaymentService.txIdOf. */
const txIdOf = (key) => `tx_${key.replaceAll('-', '_')}`;
const fundOf = (f) => ({ funding: f.method === 'wallet' ? 'wallet' : 'gateway', ...(f.method === 'wallet' ? {} : { gateway: f }) });

describe('F27 Finance savings and tontines, with the request\'s posting id', () => {
  beforeEach(cast2);
  async function cast2() {
    await setUp();
    await seed({
      'savings_goals/g1': { id: 'g1', ownerId: ALICE, memberIds: [ALICE], invitedIds: [], name: 'Trip', purpose: 'travel', description: '', currency: 'XAF', targetAmount: 100000, savedAmount: 0, status: 'active', accountId: 'goal_g1', commissionPercent: 5 },
      'financial_accounts/goal_g1': { id: 'goal_g1', ...poolFields('savings_goal', 'g1', 'XAF', [ALICE]), balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' },
      'tontines/t1': { id: 't1', name: 'Family', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status: 'active', adminIds: [ALICE, BOB], memberIds: [ALICE, BOB], currentCycle: 1, potAccountId: 'tontine_t1', commissionPercent: 2, createdBy: ALICE, createdAt: new Date() },
      'financial_accounts/tontine_t1': { id: 'tontine_t1', kind: 'tontine_pot', refId: 't1', currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' },
      ...Object.fromEntries([BOB, ALICE].flatMap((u, i) => [
        [`tontine_members/t1_${u}`, { id: `t1_${u}`, tontineId: 't1', userId: u, role: 'admin', status: 'active', payoutPosition: i + 1 }],
        [`tontine_cycles/t1_${i + 1}`, { id: `t1_${i + 1}`, tontineId: 't1', number: i + 1, beneficiaryUserId: u, expectedAmount: 10000, collectedAmount: 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', dueDate: later(30 * (i + 1) * day) }],
      ])),
    });
  }
  const goalMoved = (amount, txId, extra = {}) => update('savings_goals/g1', { savedAmount: inc(amount), lastTxId: txId, ...extra, updatedAt: SERVER_TIME });

  function contribute(key, amount, { funding = WALLET, uid = ALICE } = {}) {
    const p = plan({ type: 'savings_contribution', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: 'goal_g1', amount, userIds: [uid], sourceKind: 'savings_contributions', sourceId: key, createdBy: uid, funding, txId: txIdOf(key) });
    return [create(`savings_contributions/${key}`, { id: key, goalId: 'g1', userId: uid, amount, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, ...fundOf(funding), createdAt: SERVER_TIME }), ...p.writes, goalMoved(amount, p.txId)];
  }
  // A goal of 100: commission 5.
  function out(key, amount, commission, source, record, goal) {
    const p = plan({ type: 'savings_withdrawal', from: 'goal_g1', to: walletId(ALICE), amount: amount - commission, fee: commission, userIds: [ALICE], sourceKind: source, sourceId: source === 'savings_goals' ? 'g1' : key, createdBy: ALICE, txId: txIdOf(key) });
    return [...record(p), ...p.writes, goalMoved(-amount, p.txId, goal)];
  }
  const withdraw = (key, amount) => out(key, amount, Math.round(amount * 0.05), 'savings_withdrawals', (p) => [create(`savings_withdrawals/${key}`, { id: key, goalId: 'g1', userId: ALICE, amount, currency: 'XAF', destination: { method: 'wallet', accountId: walletId(ALICE) }, createdAt: SERVER_TIME, status: 'completed', paidAmount: amount - Math.round(amount * 0.05), commission: Math.round(amount * 0.05), reference: p.reference, txId: p.txId, completedAt: SERVER_TIME })], {});

  it('savings: create, contribute, withdraw, cancel; the same request never twice', async () => {
    const id = requestKey();
    await reads(ALICE, `savings_goals/${id}`, `financial_accounts/goal_${id}`);
    allowed(await as(ALICE).commit(batchOf([
      create(`savings_goals/${id}`, { id, ownerId: ALICE, memberIds: [ALICE], invitedIds: [], name: 'Trip', purpose: 'travel', description: '', currency: 'XAF', targetAmount: 100000, savedAmount: 0, schedule: { frequency: 'monthly', amount: 10000 }, status: 'active', accountId: `goal_${id}`, commissionPercent: dbl(5), createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      create(`financial_accounts/goal_${id}`, { ...poolFields('savings_goal', id, 'XAF', [ALICE]), id: `goal_${id}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ])));
    const k1 = requestKey();
    await reads(ALICE, `savings_contributions/${k1}`, 'savings_goals/g1');
    refused(await as(MALLORY).commit(batchOf(contribute(k1, 10000))), 'out of someone else\'s wallet');
    allowed(await as(ALICE).commit(batchOf(contribute(k1, 10000))));
    refused(await as(ALICE).commit(batchOf(contribute(k1, 10000))), 'the same request again');
    refused(await as(ALICE).commit(batchOf(contribute(requestKey(), 10000).map((w) => (w.path.startsWith('ledger_transactions/') ? { ...w, path: `ledger_transactions/${txIdOf(k1)}` } : w)))), 'an earlier posting reused');
    const k2 = requestKey();
    await reads(ALICE, `savings_withdrawals/${k2}`);
    refused(await as(BOB).commit(batchOf(withdraw(k2, 4000))), 'someone else\'s goal');
    allowed(await as(ALICE).commit(batchOf(withdraw(k2, 4000))));
    refused(await as(ALICE).commit(batchOf(withdraw(k2, 4000))), 'the same request again');
    const k3 = requestKey();
    const cancel = (key) => out(key, 6000, 300, 'savings_goals', () => [], { status: 'cancelled', cancelledAt: SERVER_TIME });
    refused(await as(BOB).commit(batchOf(cancel(k3))));
    allowed(await as(ALICE).commit(batchOf(cancel(k3))));
    assert.equal((await read('financial_accounts/goal_g1')).balance, 0);
  });

  async function pay(uid, key, { funding = WALLET } = {}) {
    const cycle = await read('tontine_cycles/t1_1');
    const id = `t1_1_${uid}`;
    const last = cycle.collectedAmount + 5000 >= cycle.expectedAmount;
    const p = plan({ type: 'tontine_contribution', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: 'tontine_t1', amount: 5000, userIds: [uid], sourceKind: 'tontine_contributions', sourceId: id, createdBy: uid, funding, txId: txIdOf(key) });
    return [
      create(`tontine_contributions/${id}`, { id, tontineId: 't1', cycleId: 't1_1', cycleNumber: 1, userId: uid, amount: 5000, currency: 'XAF', status: 'paid', reference: p.reference, txId: p.txId, ...fundOf(funding), paidAt: SERVER_TIME, createdAt: SERVER_TIME }),
      ...p.writes,
      update('tontine_cycles/t1_1', { collectedAmount: inc(5000), ...(last ? { status: 'payout_pending' } : {}), lastTxId: p.txId, updatedAt: SERVER_TIME }),
      ...(last ? [create('tontine_payouts/t1_1', { id: 't1_1', tontineId: 't1', cycleId: 't1_1', cycleNumber: 1, beneficiaryUserId: BOB, amount: 10000, currency: 'XAF', status: 'pending_approval', createdAt: SERVER_TIME })] : []),
    ];
  }

  it('tontine: a contribution by wallet, the one completing the cycle by gateway, then the payout', async () => {
    const k1 = requestKey();
    await reads(ALICE, `tontine_contributions/t1_1_${ALICE}`, 'tontines/t1', 'tontine_cycles/t1_1');
    refused(await as(MALLORY).commit(batchOf(await pay(MALLORY, k1))), 'not a member');
    allowed(await as(ALICE).commit(batchOf(await pay(ALICE, k1))));
    refused(await as(ALICE).commit(batchOf(await pay(ALICE, k1))), 'the same request again');
    refused(await as(ALICE).commit(batchOf(await pay(ALICE, requestKey()))), 'the same cycle with another key');
    allowed(await as(BOB).commit(batchOf(await pay(BOB, requestKey(), { funding: gateway() }))), 'completing the cycle, by a gateway');
    // TontineWrites.approvePayout, 2 % commission.
    const k = requestKey();
    const payout = (by) => {
      const p = plan({ type: 'tontine_payout', from: 'tontine_t1', to: walletId(BOB), amount: 9800, fee: 200, userIds: [BOB], sourceKind: 'tontine_payouts', sourceId: 't1_1', createdBy: by, txId: txIdOf(k) });
      return batchOf([
        ...p.writes,
        update('tontine_payouts/t1_1', { status: 'paid', amount: 9800, grossAmount: 10000, commission: 200, commissionPercent: 2, txId: p.txId, reference: p.reference, approvedBy: by, approvedAt: SERVER_TIME, paidAt: SERVER_TIME }),
        update('tontine_cycles/t1_1', { status: 'paid', paidAt: SERVER_TIME, updatedAt: SERVER_TIME }),
        update('tontine_cycles/t1_2', { status: 'collecting', updatedAt: SERVER_TIME }),
        update('tontines/t1', { currentCycle: 2, nextDueAt: later(60 * day), updatedAt: SERVER_TIME }),
      ]);
    };
    await reads(ALICE, 'tontine_payouts/t1_1', 'tontines/t1', 'tontine_cycles/t1_2');
    allowed(await as(ALICE).query('tontine_cycles', { where: [['tontineId', '==', 't1']] }));
    const next = await read('tontine_cycles/t1_2');
    const exact = (by) => { const b = payout(by); b.writes[b.writes.length - 1].update.fields.nextDueAt = { timestampValue: next.dueDate.toISOString() }; return b; };
    refused(await as(BOB).commit(exact(BOB)), 'the beneficiary approving their own');
    allowed(await as(ALICE).commit(exact(ALICE)));
    refused(await as(ALICE).commit(exact(ALICE)), 'paid twice');
  });

  // The fallback of a gateway payment whose operation could not be recorded
  // (FinancePaymentService.chargedWrites): WalletRules.depositWrites, kept on
  // the phone and sent by TransactionGuard (balances as increments, creates
  // as set with their own fields).
  function fallback(uid, amount, g, { exists = true, purpose = { kind: 'payment_receipts', id: receiptIdOf(g) }, txId = txIdOf(requestKey()) } = {}) {
    const id = receiptIdOf(g);
    const p = plan({ type: 'deposit', from: platformId(), to: walletId(uid), amount, newAccounts: exists ? {} : { [walletId(uid)]: walletFields(uid, 'XAF') }, userIds: [uid], sourceKind: 'wallet_operations', sourceId: id, createdBy: uid, funding: g, description: 'Stripe', txId });
    return [
      create(`wallet_operations/${id}`, {
        id, userId: uid, type: 'deposit', status: 'completed', currency: 'XAF', amount, fee: 0, total: amount, accountId: walletId(uid), gateway: g, txId: p.txId, reference: p.reference,
        ...(purpose ? { purpose } : {}), regionId: REGION, createdAt: SERVER_TIME, completedAt: SERVER_TIME,
      }),
      ...p.writes.map((w) => (w.path.startsWith('ledger_transactions/') ? { ...w, data: { ...w.data, regionId: REGION } } : w)),
    ];
  }
  const late = (writes) => tx(writes.map((w) => (w.op === 'create' ? known(w.path, w.data) : w)));

  it('a gateway payment already taken: the fallback deposit, once, then the operation from the wallet', async () => {
    const g = gateway();
    const id = receiptIdOf(g);
    await reads(ALICE, `payment_receipts/${id}`, `wallet_operations/${id}`, `financial_accounts/${walletId(ALICE)}`);
    refused(await as(BOB).commit(late(fallback(ALICE, 10000, g))), 'reported by someone else');
    refused(await as(ALICE).commit(late(patch(fallback(ALICE, 10000, g), `payment_receipts/${id}`, (d) => ({ ...d, amount: 100 })))), 'more than was charged');
    refused(await as(ALICE).commit(late(fallback(ALICE, 10000, g, { purpose: { kind: 'payment_receipts', id, free: true } }))), 'an unknown purpose field');
    allowed(await as(ALICE).commit(late(fallback(ALICE, 10000, g))));
    refused(await as(ALICE).commit(late(fallback(ALICE, 10000, g))), 'the same payment twice');
    // The operation it was for, found unrecorded (payerOf), from the wallet.
    await reads(ALICE, `wallet_operations/${id}`);
    refused(await as(ALICE).commit(batchOf(contribute(requestKey(), 10000, { funding: g }))), 'the gateway payment used again');
    allowed(await as(ALICE).commit(batchOf(contribute(requestKey(), 10000))));
    allowed(await as(ALICE).commit(batchOf(await pay(ALICE, requestKey()))));
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 95000);
  });

  it('the fallback deposit opens the wallet when there is none, also when plain deposits are off', async () => {
    const g = gateway('paypal', 'PAY/1-X');
    await reads(MALLORY, `financial_accounts/${walletId(MALLORY)}`, `payment_receipts/${receiptIdOf(g)}`);
    await seed({ [`finance_settings/${REGION}_wallet`]: { currencies: ['XAF'], deposit: { enabled: false }, regionId: REGION, module: 'wallet' } });
    refused(await as(MALLORY).commit(late(fallback(MALLORY, 5000, g, { exists: false, purpose: null }))), 'a plain deposit while it is off');
    allowed(await as(MALLORY).commit(late(fallback(MALLORY, 5000, g, { exists: false }))));
    assert.equal((await read(`financial_accounts/${walletId(MALLORY)}`)).balance, 5000);
  });

  it('the other way round: the operation recorded first, its fallback is refused', async () => {
    const g = gateway();
    allowed(await as(ALICE).commit(batchOf(contribute(requestKey(), 10000, { funding: g }))));
    refused(await as(ALICE).commit(late(fallback(ALICE, 10000, g))), 'one payment, one posting');
  });

  it('the platform account is not readable: a late save must not read the balances it increments', async () => {
    denied(await as(ALICE).get('financial_accounts/platform_XAF'));
  });
});

describe('F27 Finance loans, with the request\'s posting id', () => {
  const L = 'loan1';
  beforeEach(async () => {
    await setUp();
    await seed({
      'tontines/grp': { id: 'grp', name: 'Group', currency: 'XAF', contributionAmount: 5000, status: 'active', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], membersLimit: 10, currentCycle: 1, createdBy: ALICE, createdAt: new Date() },
      [`loan_applications/${L}`]: {
        id: L, borrowerId: ALICE, groupId: 'grp', groupName: 'Group', status: 'funding', currency: 'XAF', amount: 20000, fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0,
        durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: '', eligibleVoterIds: [BOB, CAROL], lenderIds: [], votes: { yes: 2, no: 0 }, documents: [], fees: { originationPercent: 2, riskBand: 'poor', insurancePremiumPercent: 5, insurerSharePercent: 80, lenderCommissionPercent: 10, lateFeePlatformSharePercent: 50 }, createdAt: new Date(),
      },
    });
  });

  async function fund(uid, amount, n, key, { funding = WALLET } = {}) {
    const loan = await read(`loan_applications/${L}`);
    const id = `${L}_${uid}_${n}`;
    const last = loan.fundedAmount + amount >= loan.amount;
    const p = plan({ type: 'loan_funding', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: `loan_${L}`, amount, newAccounts: loan.fundedAmount > 0 ? {} : { [`loan_${L}`]: poolFields('loan', L, 'XAF') }, userIds: [uid], sourceKind: 'loan_fundings', sourceId: id, createdBy: uid, funding, txId: txIdOf(key) });
    return batchOf([
      ...p.writes,
      create(`loan_fundings/${id}`, { id, loanId: L, lenderId: uid, borrowerId: ALICE, amount, currency: 'XAF', status: 'succeeded', funding: fundOf(funding).funding, reference: p.reference, txId: p.txId, requestKey: key, collected: 0, createdAt: SERVER_TIME }),
      update(`loan_applications/${L}`, { fundedAmount: loan.fundedAmount + amount, lenderIds: union(uid), ...(last ? { status: 'agreement_pending', fundedAt: SERVER_TIME } : {}), updatedAt: SERVER_TIME }),
      ...(last ? [create(`loan_agreements/${L}`, {
        loanId: L, borrowerId: ALICE, version: 1, principal: 20000, currency: 'XAF', interestMethod: 'flat', annualInterestPercent: dbl(12), fee: 400, totalRepayable: 20600, latePenaltyPercent: dbl(5), durationMonths: 3, repaymentFrequency: 'monthly', terms: '',
        installments: [{ number: 1, amount: 6867 }, { number: 2, amount: 6867 }, { number: 3, amount: 6866 }], createdAt: SERVER_TIME, acceptedAt: null,
      })] : []),
    ]);
  }

  // LoanPlans.accept: 20000 less origination 400 and premium 1000 (800 the insurer's).
  function accept(key, by = ALICE) {
    const p = plan({ type: 'loan_disbursement', from: `loan_${L}`, to: walletId(by), amount: 18600, userIds: [by], sourceKind: 'loan_disbursements', sourceId: L, createdBy: by, description: 'Loan pay-out', txId: txIdOf(key) });
    return batchOf([
      ...p.writes,
      create(`loan_disbursements/${L}`, { id: L, loanId: L, borrowerId: by, amount: 18600, fee: 0, originationFee: 400, insurancePremium: 1000, insurerShare: 800, brokerage: 200, retained: 1400, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, paidAt: SERVER_TIME }),
      update(`loan_agreements/${L}`, { acceptedAt: SERVER_TIME }),
      update(`loan_applications/${L}`, { status: 'active', acceptedAt: SERVER_TIME, agreementVersion: 1, disbursedAt: SERVER_TIME, outstandingAmount: 20600, repaidAmount: 0, updatedAt: SERVER_TIME }),
      create(`loan_schedules/${L}`, { loanId: L, borrowerId: by, currency: 'XAF', installments: [{ number: 1, amount: 6867, status: 'upcoming' }, { number: 2, amount: 6867, status: 'upcoming' }, { number: 3, amount: 6866, status: 'upcoming' }], createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ]);
  }

  async function repay(uid, amount, key, { funding = WALLET } = {}) {
    const loan = await read(`loan_applications/${L}`);
    const id = `${L}_${key}`;
    const p = plan({ type: 'loan_repayment', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: `loan_${L}`, amount, userIds: [uid], sourceKind: 'loan_repayments', sourceId: id, createdBy: uid, funding, txId: txIdOf(key) });
    return batchOf([
      ...p.writes,
      create(`loan_repayments/${id}`, { id, loanId: L, borrowerId: uid, amount, currency: 'XAF', status: 'succeeded', funding: fundOf(funding).funding, reference: p.reference, txId: p.txId, requestKey: key, createdAt: SERVER_TIME }),
      update(`loan_applications/${L}`, { outstandingAmount: loan.outstandingAmount - amount, repaidAmount: loan.repaidAmount + amount, updatedAt: SERVER_TIME }),
      update(`loan_schedules/${L}`, { installments: [{ number: 1, amount: 6867, paidAmount: amount, status: 'paid' }, { number: 2, amount: 6867, status: 'upcoming' }, { number: 3, amount: 6866, status: 'upcoming' }], updatedAt: SERVER_TIME }),
    ]);
  }

  // FinanceLendingService._collectTxId.
  const collectTxId = (key, f, kind) => `${txIdOf(key)}_${kind[0]}${f.id.split('_').pop()}_${(f[kind === 'commission' ? 'commissionWithheld' : kind === 'late' ? 'lateFeeWithheld' : 'collected'] || 0).toString(36)}`;
  async function take(uid, fundingId, kind, amount, key) {
    const f = await read(`loan_fundings/${fundingId}`);
    const field = kind === 'commission' ? 'commissionWithheld' : kind === 'late' ? 'lateFeeWithheld' : 'collected';
    const p = plan({
      type: kind === 'commission' ? 'loan_interest_commission' : kind === 'late' ? 'loan_late_fee_share' : 'loan_lender_payout', from: `loan_${L}`, to: kind === 'payout' ? walletId(uid) : platformId(), amount, userIds: [uid],
      sourceKind: 'loan_fundings', sourceId: fundingId, createdBy: uid, txId: collectTxId(key, f, kind),
    });
    return { txId: p.txId, batch: batchOf([...p.writes, update(`loan_fundings/${fundingId}`, { [field]: (f[field] || 0) + amount, updatedAt: SERVER_TIME })]) };
  }

  it('fund (wallet, then gateway), accept, repay, collect with its _c.. / _l.. / _p.. postings', async () => {
    const k1 = requestKey();
    await reads(BOB, `loan_applications/${L}`, `loan_fundings/${L}_${BOB}_1`, `financial_accounts/${walletId(BOB)}`);
    denied(await as(ALICE).commit(await fund(ALICE, 8000, 1, k1)), 'the borrower lending to herself');
    allowed(await as(BOB).commit(await fund(BOB, 8000, 1, k1)));
    denied(await as(BOB).commit(await fund(BOB, 8000, 1, k1)), 'the same request again');
    denied(await as(BOB).commit(await fund(BOB, 8000, 2, k1)), 'the same posting under another funding');
    allowed(await as(CAROL).commit(await fund(CAROL, 12000, 1, requestKey(), { funding: gateway() })), 'the last lender, by a gateway');

    const k2 = requestKey();
    await reads(ALICE, `loan_applications/${L}`, `loan_agreements/${L}`, `loan_disbursements/${L}`);
    denied(await as(BOB).commit(accept(k2, BOB)), 'a lender');
    allowed(await as(ALICE).commit(accept(k2)));
    denied(await as(ALICE).commit(accept(k2)), 'paid out twice');

    const k3 = requestKey();
    await reads(ALICE, `loan_repayments/${L}_${k3}`, `loan_schedules/${L}`);
    denied(await as(BOB).commit(await repay(BOB, 6867, k3)), 'someone else');
    allowed(await as(ALICE).commit(await repay(ALICE, 6867, k3)));
    denied(await as(ALICE).commit(await repay(ALICE, 6867, k3)), 'the same request again');
    allowed(await as(ALICE).commit(await repay(ALICE, 3000, requestKey(), { funding: gateway() })), 'by a gateway');

    // Bob lent 8000 of 20000: his share of 9867 is 3946.
    const F = `${L}_${BOB}_1`;
    const k4 = requestKey();
    await reads(BOB, `loan_applications/${L}`, `loan_fundings/${F}`, `loan_schedules/${L}`);
    denied(await as(BOB).commit((await take(BOB, F, 'payout', 3947, k4)).batch), 'beyond his share');
    denied(await as(CAROL).commit((await take(CAROL, F, 'payout', 100, k4)).batch), 'another lender\'s funding');
    for (const [kind, amount, suffix] of [['commission', 20, '_c1_0'], ['late', 10, '_l1_0'], ['payout', 3000, '_p1_0']]) {
      const t = await take(BOB, F, kind, amount, k4);
      assert.equal(t.txId, txIdOf(k4) + suffix);
      denied(await as(BOB).get(`ledger_transactions/${t.txId}`), 'a posting not made yet reads as refused (the guard takes it as "not there")');
      allowed(await as(BOB).commit(t.batch), kind);
      allowed(await as(BOB).get(`ledger_transactions/${t.txId}`), 'its posting, once made');
      denied(await as(BOB).commit(t.batch), `${kind}: the same try again`);
    }
    // The rest, in the same request: another id, as the total moved.
    const rest = await take(BOB, F, 'payout', 916, k4);
    assert.equal(rest.txId, `${txIdOf(k4)}_p1_2bc`);
    allowed(await as(BOB).commit(rest.batch));
    denied(await as(BOB).commit((await take(BOB, F, 'commission', 1, k4)).batch), 'nothing left');
  });

  it('the longest posting ids: a fourth digit of fundings and the largest total', async () => {
    await seed({
      [`loan_applications/${L}`]: { id: L, borrowerId: ALICE, groupId: 'grp', status: 'active', currency: 'XAF', amount: 20000, fundedAmount: 20000, outstandingAmount: 600, repaidAmount: 20000, eligibleVoterIds: [BOB, CAROL], lenderIds: [BOB], createdAt: new Date() },
      [`loan_fundings/${L}_${BOB}_9999`]: { id: `${L}_${BOB}_9999`, loanId: L, lenderId: BOB, borrowerId: ALICE, amount: 20000, currency: 'XAF', status: 'succeeded', collected: 0 },
      [`financial_accounts/loan_${L}`]: { id: `loan_${L}`, ...poolFields('loan', L, 'XAF'), balance: 20000, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    const longest = `${txIdOf(requestKey())}_p9999_${(1000000000000).toString(36)}`;
    const p = plan({ type: 'loan_lender_payout', from: `loan_${L}`, to: walletId(BOB), amount: 20000, userIds: [BOB], sourceKind: 'loan_fundings', sourceId: `${L}_${BOB}_9999`, createdBy: BOB, txId: longest });
    allowed(await as(BOB).commit(batchOf([...p.writes, update(`loan_fundings/${L}_${BOB}_9999`, { collected: 20000, updatedAt: SERVER_TIME })])));
  });
});
