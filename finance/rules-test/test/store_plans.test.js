// Store plans: the store must be paid (APP-SPEC-STORE-PLANS-STORE-PAID, 23 Dec
// 2026). A purchase (vendor_subscriptions, vendor_subscription_payments, the
// customer's debit, the store's and its owner's credit and their wallet lines)
// is recorded by the website's server only (spec 2, 5): no app creates a
// subscription or a payment. The customer keeps their own actions on their
// subscription (StoreSubscriptionService: pause, resume, skip a day, unskip,
// cancel with the cancel reason fields); the Store app only reads (its
// vendorID queries). ALICE is the customer, MALLORY another customer, OWNER the
// store's owner, ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, read, SERVER_TIME, ALICE, MALLORY, REGION, union, DELETE } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const OWNER = 'store_owner';
const ROOT = 'root_admin';
const SUBS = 'vendor_subscriptions';
const PAYS = 'vendor_subscription_payments';

const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));

// What the Customer app wrote until 23 Dec 2026 (StoreSubscriptionService.purchaseWrites).
const sub = (id, customerId = ALICE, extra = {}) => ({
  id, planId: 'vp1', vendorID: 's1', customerId, plan: { id: 'vp1', title: 'Breakfast' }, startDate: new Date(), expiryDate: new Date(Date.now() + 30 * 864e5),
  status: 'active', regionId: REGION, deliveryAddress: { address: 'Bastos' }, autoRenew: false, skippedDates: [], createdAt: new Date(), ...extra,
});
const payment = (id, customerId = ALICE) => ({
  id, subscriptionId: 'vs_alice', planId: 'vp1', vendorID: 's1', customerId, amount: 4500, adminCommission: 675, adminCommissionType: 'percent',
  vendorEarning: 3825, payment_method: 'wallet', status: 'paid', regionId: REGION, createdAt: new Date(),
});
const reason = { cancelReason: 'Moving away', cancelReasonCode: 'moving', cancelledBy: 'customer', cancelledByName: 'Alice', cancelledAt: SERVER_TIME, cancelAction: 'cancelled' };

describe('store plans: the server records a purchase (APP-SPEC-STORE-PLANS-STORE-PAID)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${OWNER}`]: { id: OWNER, role: 'vendor', vendorID: 's1', wallet_amount: 0 },
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      'vendors/s1': { id: 's1', title: 'QA Bakery', author: OWNER, wallet_amount: 0 },
      'vendor_subscription_plans/vp1': { id: 'vp1', vendorID: 's1', title: 'Breakfast', price: '4500', expiryDay: '30', isEnable: true },
      [`${SUBS}/vs_alice`]: sub('vs_alice'),
      [`${SUBS}/vs_mallory`]: sub('vs_mallory', MALLORY),
      [`${SUBS}/vs_cancelled`]: sub('vs_cancelled', ALICE, { status: 'cancelled', cancelledAt: new Date() }),
      [`${PAYS}/vsp_alice`]: payment('vsp_alice'),
    });
  });

  it('no app creates a subscription or a payment, not even the customer for itself; the admin (server) does', async () => {
    denied(await write(ALICE, create(`${SUBS}/vs_new`, sub('vs_new'))), 'the customer\'s own subscription');
    denied(await write(ALICE, create(`${PAYS}/vsp_new`, payment('vsp_new'))), 'the customer\'s own payment');
    denied(await write(ALICE, create(`${SUBS}/vs_new`, sub('vs_new')), create(`${PAYS}/vsp_new`, payment('vsp_new'))), 'the purchase the app wrote until 23 Dec');
    denied(await write(OWNER, create(`${SUBS}/vs_new`, sub('vs_new'))), 'the store');
    denied(await write(MALLORY, create(`${SUBS}/vs_new`, sub('vs_new'))), 'a stranger');
    allowed(await write(ROOT, create(`${SUBS}/vs_new`, sub('vs_new')), create(`${PAYS}/vsp_new`, payment('vsp_new'))));
  });

  it('nobody but the admin changes or deletes a payment', async () => {
    denied(await write(ALICE, update(`${PAYS}/vsp_alice`, { amount: 1 })), 'the customer');
    denied(await write(OWNER, update(`${PAYS}/vsp_alice`, { vendorEarning: 4500 })), 'the store');
    denied(await write(ALICE, { path: `${PAYS}/vsp_alice`, op: 'delete' }), 'delete');
    allowed(await write(ROOT, update(`${PAYS}/vsp_alice`, { walletCredited: true })));
  });

  it('the customer pauses, resumes, skips and unskips a day on their own subscription, as the app does', async () => {
    const from = new Date('2027-01-05T00:00:00Z');
    allowed(await write(ALICE, update(`${SUBS}/vs_alice`, { status: 'paused', pausedFrom: from, pausedUntil: new Date('2027-01-07T00:00:00Z') })), 'pause');
    allowed(await write(ALICE, update(`${SUBS}/vs_alice`, { status: 'paused', pausedFrom: from, pausedUntil: DELETE })), 'pause until resumed');
    allowed(await write(ALICE, update(`${SUBS}/vs_alice`, { status: 'active', pausedFrom: DELETE, pausedUntil: DELETE })), 'resume');
    allowed(await write(ALICE, update(`${SUBS}/vs_alice`, { skippedDates: union('2027-01-09') })), 'skip a day');
    allowed(await write(ALICE, update(`${SUBS}/vs_alice`, { skippedDates: [] })), 'unskip');
    const s = await read(`${SUBS}/vs_alice`);
    assert.equal(s.status, 'active');
  });

  it('the customer cancels their own subscription with the reason fields; a cancelled one stays cancelled', async () => {
    allowed(await write(ALICE, update(`${SUBS}/vs_alice`, { status: 'cancelled', autoRenew: false, ...reason })));
    allowed(await write(ALICE, update(`${SUBS}/vs_alice`, { status: 'cancelled', autoRenew: false, ...reason })), 'the same cancel again (a lost answer)');
    denied(await write(ALICE, update(`${SUBS}/vs_cancelled`, { status: 'active' })), 'back to active');
    denied(await write(ALICE, update(`${SUBS}/vs_cancelled`, { status: 'paused', pausedFrom: new Date() })), 'paused after a cancel');
  });

  it('the customer never changes what was bought, nor another customer\'s subscription', async () => {
    denied(await write(ALICE, update(`${SUBS}/vs_alice`, { expiryDate: new Date(Date.now() + 400 * 864e5) })), 'a longer plan');
    denied(await write(ALICE, update(`${SUBS}/vs_alice`, { planId: 'vp2' })), 'another plan');
    denied(await write(ALICE, update(`${SUBS}/vs_alice`, { vendorID: 's2' })), 'another store');
    denied(await write(ALICE, update(`${SUBS}/vs_alice`, { customerId: MALLORY })), 'given away');
    denied(await write(ALICE, update(`${SUBS}/vs_alice`, { status: 'expired' })), 'a status the app never writes');
    denied(await write(ALICE, update(`${SUBS}/vs_alice`, { autoRenew: true })), 'auto renewal');
    denied(await write(ALICE, update(`${SUBS}/vs_alice`, { status: 'paused', paymentId: 'x' })), 'with a payment field');
    denied(await write(MALLORY, update(`${SUBS}/vs_alice`, { status: 'paused', pausedFrom: new Date() })), 'someone else\'s');
    denied(await write(OWNER, update(`${SUBS}/vs_alice`, { status: 'cancelled' })), 'the store (it only reads)');
    denied(await write(ALICE, { path: `${SUBS}/vs_alice`, op: 'delete' }), 'delete');
    allowed(await write(ROOT, update(`${SUBS}/vs_alice`, { expiryDate: new Date() })), 'the admin corrects one');
  });

  it('reads as before: the customer\'s own query and the Store app\'s vendorID query', async () => {
    allowed(await as(ALICE).query(SUBS, { where: [['customerId', '==', ALICE]] }));
    allowed(await as(ALICE).query(PAYS, { where: [['customerId', '==', ALICE]] }));
    const r = await as(OWNER).query(SUBS, { where: [['vendorID', '==', 's1']] });
    allowed(r);
    assert.equal(r.docs.length, 3);
    allowed(await as(OWNER).query(PAYS, { where: [['vendorID', '==', 's1']] }));
  });
});
