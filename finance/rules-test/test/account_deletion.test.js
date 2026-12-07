// F30 (APP-SPEC-F30-ACCOUNT-DELETION section 6): deleting an account. No client
// deletes a profile (users, providers_workers), a store, an order, a wallet row
// or a payout: the website's POST /api/delete-user does it (service account),
// after its checks. The fields that say who owns an account are locked (users
// role, isOwner, ownerId, vendorID; providers_workers providerId; vendors
// author), and ownerDeleted (vendors, providers_services) is the server's. The
// flows that legitimately write those fields still pass.
// Cast: STORE a store owner (v1, v2), EMP its employee, SD its delivery man,
// FLEET a company with driver DRV1, IND an independent driver, PROV a provider
// with worker WRK, Alice / Bob customers, ROOT the admin by role, CLAIM the
// admin by claim, Mallory another store owner (v9).

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, read, rawBatchOf, create, update, merge, inc, DELETE, Client, SERVER_TIME, ALICE, BOB, MALLORY } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const STORE = 'store1';
const EMP = 'emp1';
const SD = 'sd1';
const FLEET = 'fleet1';
const FLEET2 = 'fleet2';
const DRV1 = 'drv1';
const IND = 'ind1';
const PROV = 'prov1';
const PROV2 = 'prov2';
const WRK = 'wrk1';
const ROOT = 'root';
const CLAIM = new Client('claimed-admin', { admin: true });

const del = (path) => ({ path, op: 'delete' });
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const removes = (uid, path) => write(uid, del(path));
const staff = (uid, role, extra = {}) => create(`users/${uid}`, {
  id: uid, role, firstName: uid, email: `${uid}@example.test`, active: true, isDocumentVerify: false, isAutoVerify: false, ...extra,
});
const worker = (uid, extra = {}) => create(`providers_workers/${uid}`, { id: uid, firstName: uid, providerId: PROV, active: true, isDocumentVerify: false, ...extra });

// What no client deletes: the orders, the money history, the stores.
const HISTORY = {
  'vendor_orders/o1': { id: 'o1', authorID: ALICE, vendorID: 'v1', driverID: IND, status: 'Order Completed' },
  'rides/o1': { id: 'o1', authorID: ALICE, driverId: IND, status: 'Order Completed' },
  'parcel_orders/o1': { id: 'o1', authorID: ALICE, driverId: IND, status: 'Order Completed' },
  'rental_orders/o1': { id: 'o1', authorID: ALICE, driverId: IND, status: 'Order Completed' },
  'provider_orders/o1': { id: 'o1', authorID: ALICE, workerId: WRK, provider: { author: PROV }, status: 'Order Completed' },
  'booked_table/o1': { id: 'o1', authorID: ALICE, vendorID: 'v1', status: 'Order Placed' },
  'event_orders/o1': { id: 'o1', userId: ALICE },
  'event_tickets/o1': { id: 'o1', userId: ALICE },
  'event_checkouts/evc_1': { id: 'evc_1', customerId: ALICE },
  'event_organizer_payouts/o1': { id: 'o1' },
  'subscription_history/o1': { id: 'o1', user_id: ALICE },
  'wallet/w1': { id: 'w1', user_id: ALICE, amount: 10 },
  'payouts/p1': { id: 'p1', vendorID: 'v1', amount: 10, paymentStatus: 'Pending' },
  'driver_payouts/p1': { id: 'p1', driverID: IND, amount: 10, paymentStatus: 'Pending' },
  'order_pod/o1': { code: '1234' },
  'company_cash_ledger/c1': { id: 'c1', ownerId: FLEET, driverId: DRV1 },
};
const EVERYONE = [ALICE, STORE, EMP, SD, FLEET, DRV1, IND, PROV, WRK, MALLORY];

describe('account deletion (F30)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${ALICE}`]: { id: ALICE, role: 'customer', active: true, wallet_amount: 5 },
      [`users/${STORE}`]: { id: STORE, role: 'vendor', active: true, vendorID: 'v1' },
      [`users/${MALLORY}`]: { id: MALLORY, role: 'vendor', active: true, vendorID: 'v9' },
      [`users/${EMP}`]: { id: EMP, role: 'employee', active: true, vendorID: 'v1', employeePermissionId: 'r1' },
      [`users/${SD}`]: { id: SD, role: 'driver', active: true, vendorID: 'v1' },
      [`users/${FLEET}`]: { id: FLEET, role: 'driver', isOwner: true, active: true, isDocumentVerify: true },
      [`users/${FLEET2}`]: { id: FLEET2, role: 'driver', isOwner: true, active: true, isDocumentVerify: true },
      [`users/${DRV1}`]: { id: DRV1, role: 'driver', ownerId: FLEET, isOwner: false, vendorID: '', active: true },
      [`users/${IND}`]: { id: IND, role: 'driver', active: true },
      [`users/${PROV}`]: { id: PROV, role: 'provider', active: true },
      [`users/${PROV2}`]: { id: PROV2, role: 'provider', active: true },
      [`providers_workers/${WRK}`]: { id: WRK, providerId: PROV, active: true, salary: '10' },
      'vendors/v1': { id: 'v1', author: STORE, title: 'One', reststatus: true },
      'vendors/v2': { id: 'v2', author: STORE, title: 'Two' },
      'vendors/v9': { id: 'v9', author: MALLORY, title: 'Nine' },
      'vendors/closed': { id: 'closed', author: 'gone', title: 'Closed', reststatus: false, ownerDeleted: true },
      'providers_services/s1': { id: 's1', author: PROV, title: 'Paint', publish: true },
      'providers_services/closed': { id: 'closed', author: 'gone', publish: false, ownerDeleted: true },
      ...HISTORY,
    });
  });

  // ---- 1. profiles ------------------------------------------------------------

  it('nobody deletes their own users profile, whatever their role', async () => {
    for (const uid of [ALICE, STORE, EMP, SD, FLEET, DRV1, IND, PROV]) denied(await removes(uid, `users/${uid}`), uid);
    assert.equal((await read(`users/${DRV1}`)).ownerId, FLEET);
  });

  it('a company does not delete its driver, a store its staff, nor anyone somebody else', async () => {
    denied(await removes(FLEET, `users/${DRV1}`), 'company, its driver');
    denied(await removes(STORE, `users/${EMP}`), 'store owner, its employee');
    denied(await removes(STORE, `users/${SD}`), 'store owner, its delivery man');
    denied(await removes(EMP, `users/${SD}`), 'employee, a delivery man');
    denied(await removes(MALLORY, `users/${ALICE}`), 'a stranger');
    denied(await removes(null, `users/${ALICE}`), 'signed out');
  });

  it('a worker does not delete itself, nor its provider or anyone else', async () => {
    for (const uid of [WRK, PROV, PROV2, ALICE]) denied(await removes(uid, `providers_workers/${WRK}`), uid);
  });

  it('the admin (claim or role) deletes a profile', async () => {
    allowed(await CLAIM.commit(rawBatchOf([del(`users/${DRV1}`), del(`providers_workers/${WRK}`)])), 'claim');
    allowed(await removes(ROOT, `users/${ALICE}`), 'role');
  });

  it('a profile does not disappear as part of a batch either', async () => {
    denied(await write(ALICE, update(`users/${ALICE}`, { firstName: 'A' }), del(`users/${ALICE}`)), 'own profile');
    denied(await write(STORE, update('vendors/v1', { title: 'x' }), del(`users/${EMP}`)), 'staff');
  });

  // ---- 2. who owns an account: users --------------------------------------------

  it('an account does not change its role', async () => {
    denied(await write(EMP, update(`users/${EMP}`, { role: 'vendor' })), 'employee -> vendor');
    denied(await write(EMP, update(`users/${EMP}`, { role: 'customer' })), 'employee -> customer');
    denied(await write(SD, update(`users/${SD}`, { role: DELETE })), 'role removed');
    denied(await write(DRV1, create(`users/${DRV1}`, { id: DRV1, role: 'driver', active: true })), 'replaced without ownerId');
    denied(await write(ALICE, update(`users/${ALICE}`, { role: 'admin' })), 'admin');
  });

  it('a company driver neither drops nor changes its company', async () => {
    for (const ownerId of ['', null, DRV1, FLEET2, DELETE]) denied(await write(DRV1, update(`users/${DRV1}`, { ownerId })), String(ownerId));
    denied(await write(DRV1, update(`users/${DRV1}`, { isOwner: true })), 'isOwner');
    denied(await write(IND, update(`users/${IND}`, { ownerId: FLEET })), 'joining a company');
  });

  it('isOwner is neither raised nor dropped by the account', async () => {
    denied(await write(IND, update(`users/${IND}`, { isOwner: true })), 'raised');
    for (const isOwner of [false, null, DELETE]) denied(await write(FLEET, update(`users/${FLEET}`, { isOwner })), `dropped ${String(isOwner)}`);
    allowed(await write(FLEET, merge(`users/${FLEET}`, { isOwner: true, ownerId: null, vendorID: '', companyName: 'Fleet' })), 'written back unchanged');
    allowed(await write(IND, merge(`users/${IND}`, { isOwner: false, ownerId: null, vendorID: '' })), 'absent = false = empty');
  });

  it('an employee or a delivery man does not leave its store, also for a store it authors', async () => {
    await seed({ 'vendors/emps': { id: 'emps', author: EMP }, 'vendors/sds': { id: 'sds', author: SD } });
    for (const vendorID of ['', null, DELETE, 'v2', 'v9', 'emps']) denied(await write(EMP, update(`users/${EMP}`, { vendorID })), `employee ${String(vendorID)}`);
    for (const vendorID of ['', null, DELETE, 'v2', 'v9', 'sds']) denied(await write(SD, update(`users/${SD}`, { vendorID })), `delivery man ${String(vendorID)}`);
    denied(await write(DRV1, update(`users/${DRV1}`, { vendorID: 'v1' })), 'a company driver joining a store');
    denied(await write(ALICE, update(`users/${ALICE}`, { vendorID: 'v1' })), 'a customer');
    allowed(await write(EMP, merge(`users/${EMP}`, { role: 'employee', vendorID: 'v1', employeePermissionId: 'r1', firstName: 'E' })), 'written back unchanged');
    allowed(await write(SD, merge(`users/${SD}`, { role: 'driver', vendorID: 'v1', ownerId: null, isOwner: false, firstName: 'S' })), 'written back unchanged');
  });

  it('a document without a role keeps the links it has', async () => {
    await seed({
      'users/rl1': { id: 'rl1', ownerId: FLEET }, 'users/rl2': { id: 'rl2', vendorID: 'v1' },
      'users/rl3': { id: 'rl3', isOwner: true }, 'users/stub': { wallet_amount: 0 },
    });
    denied(await write('rl1', update('users/rl1', { role: 'driver', ownerId: '' })), 'ownerId dropped');
    denied(await write('rl1', update('users/rl1', { role: 'driver' })), 'a role with an ownerId');
    denied(await write('rl2', update('users/rl2', { role: 'driver', vendorID: '' })), 'vendorID dropped');
    denied(await write('rl2', update('users/rl2', { role: 'vendor' })), 'a role with somebody else\'s store');
    allowed(await write('rl2', update('users/rl2', { firstName: 'R' })), 'a plain save');
    denied(await write('rl3', update('users/rl3', { role: 'driver', isOwner: false })), 'isOwner dropped');
    allowed(await write('stub', merge('users/stub', { id: 'stub', role: 'customer', active: true, firstName: 'C' })), 'the customer sign-up stub');
  });

  it('no other client changes whose account it is', async () => {
    for (const [by, who] of [[FLEET, DRV1], [FLEET2, DRV1], [MALLORY, DRV1], [IND, DRV1]]) {
      for (const f of [{ ownerId: '' }, { ownerId: by }, { role: 'customer' }, { vendorID: 'v9' }, { isOwner: true }]) {
        if (f.ownerId === FLEET) continue; // unchanged
        denied(await write(by, update(`users/${who}`, f)), `${by} ${JSON.stringify(f)}`);
      }
    }
    for (const by of [STORE, EMP, MALLORY]) {
      for (const f of [{ vendorID: '' }, { vendorID: 'v2' }, { vendorID: 'v9' }, { role: 'customer' }, { ownerId: FLEET }]) {
        denied(await write(by, update(`users/${SD}`, f)), `${by} ${JSON.stringify(f)}`);
      }
    }
    denied(await write(FLEET2, update(`users/${FLEET}`, { isOwner: false })), 'another company');
    allowed(await CLAIM.commit(rawBatchOf([update(`users/${DRV1}`, { ownerId: FLEET2 })])), 'the admin');
  });

  it('kept: the store owner\'s first store, store switching, clearing a store that is gone', async () => {
    await seed({ 'users/newv': { id: 'newv', role: 'vendor', active: true, vendorID: '' } });
    allowed(await write('newv', create('vendors/nv', { id: 'nv', author: 'newv', title: 'New' })), 'creates its store');
    allowed(await write('newv', merge('users/newv', { role: 'vendor', vendorID: 'nv' })), 'first vendorID');
    allowed(await write(STORE, update(`users/${STORE}`, { vendorID: 'v2' })), 'switches to its second store');
    denied(await write(STORE, update(`users/${STORE}`, { vendorID: 'v9' })), 'a store it does not own');
    denied(await write(STORE, update(`users/${STORE}`, { vendorID: '' })), 'clears while it owns the store');
    allowed(await CLAIM.commit(rawBatchOf([del('vendors/v2')])), 'the admin deletes the store');
    allowed(await write(STORE, update(`users/${STORE}`, { vendorID: '' })), 'clears a store that is gone');
  });

  it('kept: sign-up of each kind; never as somebody\'s staff', async () => {
    allowed(await write('c9', create('users/c9', { id: 'c9', role: 'customer', active: true })), 'customer');
    allowed(await write('d9', create('users/d9', { id: 'd9', role: 'driver', isOwner: false, ownerId: null, vendorID: '' })), 'driver');
    allowed(await write('o9', create('users/o9', { id: 'o9', role: 'driver', isOwner: true })), 'company');
    allowed(await write('v9o', create('users/v9o', { id: 'v9o', role: 'vendor', vendorID: '' })), 'vendor');
    allowed(await write('p9', create('users/p9', { id: 'p9', role: 'provider' })), 'provider');
    denied(await write('x1', create('users/x1', { id: 'x1', role: 'employee', vendorID: 'v1' })), 'employee');
    denied(await write('x2', create('users/x2', { id: 'x2', role: 'driver', vendorID: 'v1' })), 'a delivery man of v1');
    denied(await write('x3', create('users/x3', { id: 'x3', role: 'driver', ownerId: FLEET })), 'a driver of the company');
  });

  it('kept: a company creates its drivers, a store its employees and delivery men; nobody for another owner', async () => {
    allowed(await write(FLEET, staff('nd', 'driver', { ownerId: FLEET, isOwner: false, vendorID: '' })), 'company driver');
    allowed(await write(STORE, staff('ne', 'employee', { vendorID: 'v1' })), 'employee');
    allowed(await write(STORE, staff('ns', 'driver', { vendorID: 'v1' })), 'delivery man');
    denied(await write(FLEET, staff('n1', 'driver', { ownerId: FLEET2 })), 'for another company');
    denied(await write(MALLORY, staff('n2', 'employee', { vendorID: 'v1' })), 'for another store');
    denied(await write(STORE, staff(WRK, 'employee', { vendorID: 'v1' })), 'over a provider\'s worker');
    denied(await write(STORE, staff('n3', 'vendor', { vendorID: 'v1' })), 'a vendor');
  });

  it('kept: owners edit their staff\'s own fields', async () => {
    allowed(await write(FLEET, merge(`users/${DRV1}`, { role: 'driver', ownerId: FLEET, isOwner: false, vendorID: '', phoneNumber: '1', active: false })), 'company driver');
    allowed(await write(STORE, update(`users/${EMP}`, { firstName: 'E', employeePermissionId: 'r2' })), 'employee');
    allowed(await write(STORE, update(`users/${SD}`, { active: false })), 'delivery man');
  });

  // ---- 2. workers -----------------------------------------------------------------

  it('providerId is changed by nobody but the admin', async () => {
    for (const providerId of ['', null, DELETE, PROV2, WRK]) denied(await write(WRK, update(`providers_workers/${WRK}`, { providerId })), `the worker ${String(providerId)}`);
    for (const by of [PROV, PROV2, ALICE]) denied(await write(by, update(`providers_workers/${WRK}`, { providerId: PROV2 })), by);
    denied(await write(PROV, update(`providers_workers/${WRK}`, { providerId: '' })), 'its provider, cleared');
    allowed(await write(WRK, merge(`providers_workers/${WRK}`, { providerId: PROV, active: true, salary: '10', firstName: 'W' })), 'written back unchanged');
    allowed(await CLAIM.commit(rawBatchOf([update(`providers_workers/${WRK}`, { providerId: PROV2 })])), 'the admin');
  });

  it('kept: a provider creates and edits its workers; never over an existing account', async () => {
    allowed(await write(PROV, worker('nw')), 'create');
    allowed(await write(PROV, merge(`providers_workers/${WRK}`, { providerId: PROV, salary: '20', active: false })), 'edit');
    allowed(await write(ALICE, update(`providers_workers/${WRK}`, { reviewsCount: inc(1) })), 'a rating');
    denied(await write(PROV, worker('n1', { providerId: PROV2 })), 'for another provider');
    denied(await write(PROV, worker(ALICE)), 'over a customer');
    denied(await write(PROV, worker(DRV1)), 'over a company\'s driver');
    denied(await write(WRK, worker('n2', { providerId: WRK })), 'by a worker');
    denied(await write('n3', worker('n3')), 'a worker signing itself up');
  });

  // ---- 2. stores, services: author, ownerDeleted -------------------------------------

  it('a store\'s author never changes, and only the admin deletes a store', async () => {
    for (const [by, author] of [[STORE, EMP], [STORE, ''], [STORE, DELETE], [EMP, EMP], [MALLORY, MALLORY]]) {
      denied(await write(by, update('vendors/v1', { author })), `${by} ${String(author)}`);
    }
    denied(await write(MALLORY, create('vendors/n1', { id: 'n1', author: STORE })), 'a store for somebody else');
    for (const by of [STORE, EMP, MALLORY]) denied(await removes(by, 'vendors/v1'), by);
    allowed(await write(STORE, merge('vendors/v1', { author: STORE, title: 'Two', reststatus: false })), 'the owner edits');
    allowed(await write(ALICE, update('vendors/v1', { reviewsCount: inc(1), reviewsSum: inc(5) })), 'a rating');
    allowed(await write(IND, update('vendors/v1', { wallet_amount: inc(5) })), 'the driver\'s credit');
    allowed(await removes(ROOT, 'vendors/v2'), 'the admin');
  });

  for (const [coll, by, live] of [['vendors', STORE, 'v1'], ['providers_services', PROV, 's1']]) {
    it(`ownerDeleted of ${coll} is the server's: neither set nor cleared by a client`, async () => {
      const path = `${coll}/${live}`;
      for (const v of [true, 'true', 1]) denied(await write(by, update(path, { ownerDeleted: v })), `set ${v}`);
      denied(await write(MALLORY, update(path, { ownerDeleted: true })), 'set by a stranger');
      for (const v of [false, null, DELETE, 'x']) {
        denied(await write(by, update(`${coll}/closed`, { ownerDeleted: v })), `cleared ${String(v)}`);
        denied(await write('gone', update(`${coll}/closed`, { ownerDeleted: v })), `cleared by its author ${String(v)}`);
      }
      denied(await write('gone', create(`${coll}/closed`, { id: 'closed', author: 'gone' })), 'replaced without it');
      denied(await write(by, create(`${coll}/new`, { id: 'new', author: by, ownerDeleted: true })), 'created with it');
      denied(await removes('gone', `${coll}/closed`), 'deleted');
      allowed(await write(by, merge(path, { title: 'T', ownerDeleted: null })), 'a model written back (absent = null)');
      allowed(await write(by, merge(path, { title: 'U', ownerDeleted: false })), 'null = false');
      allowed(await write(by, create(`${coll}/new`, { id: 'new', author: by, title: 'New' })), 'created without it');
      allowed(await write(ALICE, update(`${coll}/closed`, { reviewsCount: inc(1) })), 'another field of a closed one');
      allowed(await CLAIM.commit(rawBatchOf([update(`${coll}/closed`, { ownerDeleted: DELETE })])), 'the admin');
    });
  }

  it('kept: a provider deletes one of its services', async () => {
    allowed(await removes(PROV, 'providers_services/s1'));
  });

  // ---- 3. history ------------------------------------------------------------------

  for (const path of Object.keys(HISTORY)) {
    it(`${path.split('/')[0]}: no client deletes one; the admin does`, async () => {
      for (const uid of EVERYONE) denied(await removes(uid, path), uid);
      denied(await removes(null, path), 'signed out');
      allowed(await removes(ROOT, path), 'the admin');
    });
  }

  it('kept: bookings and payout requests are still created and changed', async () => {
    allowed(await write(ALICE, create('vendor_orders/n', { id: 'n', authorID: ALICE, vendorID: 'v1', status: 'Order Placed' })), 'vendor_orders');
    allowed(await write(ALICE, create('rides/n', { id: 'n', authorID: ALICE, status: 'Order Placed' })), 'rides');
    allowed(await write(ALICE, create('parcel_orders/n', { id: 'n', authorID: ALICE, status: 'Order Placed' })), 'parcel_orders');
    allowed(await write(ALICE, create('provider_orders/n', { id: 'n', authorID: ALICE, provider: { author: PROV }, status: 'Order Placed' })), 'provider_orders');
    allowed(await write(PROV, update('provider_orders/n', { status: 'Order Accepted' })), 'provider_orders update');
    allowed(await write(ALICE, create('booked_table/n', { id: 'n', authorID: ALICE, status: 'Order Placed' })), 'booked_table');
    allowed(await write(STORE, update('booked_table/n', { status: 'Order Accepted' })), 'booked_table update');
    allowed(await write(STORE, create('payouts/n', { id: 'n', vendorID: 'v1', amount: 5, paymentStatus: 'Pending' })), 'payouts');
    allowed(await write(STORE, update('payouts/n', { note: 'x' })), 'payouts update');
    allowed(await write(IND, create('driver_payouts/n', { id: 'n', driverID: IND, amount: 5, paymentStatus: 'Pending' })), 'driver_payouts');
    allowed(await write(ALICE, create('wallet/n', { id: 'n', user_id: ALICE, amount: 5, date: SERVER_TIME })), 'wallet');
  });

  it('Finance records were already closed', async () => {
    const paths = ['financial_accounts/a1', 'ledger_transactions/t1', 'ledger_entries/e1', 'payment_receipts/r1', 'wallet_operations/o1', 'wallet_pockets/k1',
      'finance_topups/f1', 'wallet_moves/m1', 'money_transfers/x1', 'utility_payment_requests/u1', 'virtual_cards/c1', 'card_funding_requests/c1',
      'card_transactions/c1', 'savings_goals/g1', 'savings_contributions/g1', 'savings_withdrawals/g1', 'tontines/t1', 'tontine_members/t1',
      'tontine_contributions/t1', 'tontine_payouts/t1', 'tontine_penalties/t1', 'tontine_autopay/t1', 'loan_applications/l1', 'loan_offers/l1',
      'loan_fundings/l1', 'loan_agreements/l1', 'loan_schedules/l1', 'loan_disbursements/l1', 'loan_repayments/l1', 'investment_subscriptions/i1',
      'investment_redemptions/i1', 'investment_holdings/i1', 'insurance_policies/p1', 'insurance_premiums/p1', 'insurance_claims/p1',
      'financing_projects/p1', 'financing_applications/p1', 'kyc_applications/k1', 'kyc_documents/k1', 'member_salaries/s1'];
    await seed(Object.fromEntries(paths.map((p) => [p, { id: p.split('/')[1], userId: ALICE, ownerId: ALICE, userIds: [ALICE], memberIds: [ALICE], createdBy: ALICE }])));
    for (const p of paths) denied(await removes(ALICE, p), p);
    for (const p of ['tontine_blacklist/b1', 'tontine_disputes/b1']) {
      await seed({ [p]: { userId: ALICE, createdBy: ALICE } });
      denied(await removes(ALICE, p), p);
    }
  });

  // ---- 4. the profile of a deleted person ----------------------------------------------

  it('reading a missing profile reads as missing (history of deleted people), signed in', async () => {
    for (const uid of [ALICE, STORE, EMP, IND, PROV, WRK]) {
      for (const path of ['users/gone', 'providers_workers/gone', 'vendors/gone']) assert.equal((await as(uid).get(path)).status, 404, `${uid} ${path}`);
    }
    allowed(await as(ALICE).query('users', { where: [['id', 'in', ['gone', IND]]] }), 'a list with a missing one');
    denied(await as(null).get('users/gone'), 'users, signed out');
    assert.equal((await as(ALICE).get('wallet/gone')).status, 404);
  });

  it('kept: orders of a deleted person still change (driver, store and customer profiles missing)', async () => {
    await seed({ 'vendor_orders/old': { id: 'old', authorID: 'gone', vendorID: 'closed', driverID: 'gone2', status: 'Order Completed' } });
    allowed(await as(STORE).get('vendor_orders/old'), 'read');
    allowed(await write(STORE, update('vendor_orders/old', { note: 'x' })), 'update');
  });
});
