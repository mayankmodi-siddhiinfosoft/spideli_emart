// Client point 111 (the green "Verified" badge): the account flags the badge
// reads. users/{uid}.isDocumentVerify (drivers, providers, store owners) is
// the admin's verdict, or a fleet owner's for its company drivers (its
// document review); users.kycStatus / kycLevel (customers) are the admin's;
// vendors/{id}.isDocumentVerify (stores) is the admin's (the panel copies the
// owner's approval onto its stores). Nobody signs up verified, a store never
// raises the flag on its staff, staff are never created verified.
// Cast: STORE a store owner (vendors/v1), SD1 / SD2 its delivery men, FLEET a
// company with driver DRV1, Alice / Bob customers, root the admin, Mallory
// nobody.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, read, rawBatchOf, create, update, merge, inc, ALICE, BOB, MALLORY } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const STORE = 'store1';
const EMPLOYEE = 'emp1'; // a store employee managing v1
const SD1 = 'sd1';
const SD2 = 'sd2';
const FLEET = 'fleet1';
const DRV1 = 'drv1';
const ROOT = 'root';
const SETTINGS = 'settings/document_verification_settings';

const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));

/** A self sign-up as the driver / store / provider apps write it. */
const signup = (uid, role, extra = {}) => create(`users/${uid}`, {
  id: uid, role, firstName: uid, email: `${uid}@example.test`, active: false, isOwner: false,
  isDocumentVerify: false, isAutoVerify: false, wallet_amount: 0, ...extra,
});

const store = (extra = {}) => ({ id: 'v1', author: STORE, title: 'Corner shop', reviewsCount: 0, reviewsSum: 0, wallet_amount: 0, ...extra });

describe('account verification flags (client point 111)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${STORE}`]: { id: STORE, role: 'vendor', active: true, vendorID: 'v1', isDocumentVerify: true },
      [`users/${EMPLOYEE}`]: { id: EMPLOYEE, role: 'employee', active: true, vendorID: 'v1' },
      [`users/${SD1}`]: { id: SD1, role: 'driver', vendorID: 'v1', active: true, isDocumentVerify: false },
      [`users/${SD2}`]: { id: SD2, role: 'driver', vendorID: 'v1', active: true, isDocumentVerify: true },
      [`users/${FLEET}`]: { id: FLEET, role: 'driver', isOwner: true, active: true, isDocumentVerify: true },
      [`users/${DRV1}`]: { id: DRV1, role: 'driver', ownerId: FLEET, active: true, isDocumentVerify: false },
      'vendors/v1': store({ isDocumentVerify: false }),
      'vendors/v2': store({ id: 'v2', isDocumentVerify: true }),
      'vendors/v3': store({ id: 'v3' }), // legacy: no flag
    });
  });

  // ---- users: sign-up -------------------------------------------------------

  it('nobody signs up with isDocumentVerify true, also when verification is off (driver and store)', async () => {
    // No settings document: every verification counts as off.
    denied(await write('d9', signup('d9', 'driver', { isDocumentVerify: true, isAutoVerify: true })), 'driver, verification off');
    denied(await write('v9', signup('v9', 'vendor', { isDocumentVerify: true, isAutoVerify: true })), 'store owner, verification off');
    denied(await write('o9', signup('o9', 'driver', { isOwner: true, isDocumentVerify: true })), 'company, verification off');
    denied(await write('p9', signup('p9', 'provider', { isDocumentVerify: true })), 'provider');
    denied(await write('c9', signup('c9', 'customer', { active: true, isDocumentVerify: true })), 'customer');
    // What the apps write when verification is off: isAutoVerify true only.
    allowed(await write('d9', signup('d9', 'driver', { isAutoVerify: true })), 'driver, isAutoVerify');
    allowed(await write('v9', signup('v9', 'vendor', { isAutoVerify: true })), 'store owner, isAutoVerify');
    allowed(await write('p9', signup('p9', 'provider')), 'provider');
  });

  it('with verification on, neither flag starts true', async () => {
    await seed({ [SETTINGS]: { isDriverVerification: true, isOwnerVerification: true, isStoreVerification: true } });
    denied(await write('d9', signup('d9', 'driver', { isDocumentVerify: true, isAutoVerify: true })), 'driver both');
    denied(await write('d9', signup('d9', 'driver', { isAutoVerify: true })), 'driver isAutoVerify');
    denied(await write('v9', signup('v9', 'vendor', { isAutoVerify: true })), 'store isAutoVerify');
    allowed(await write('d9', signup('d9', 'driver')), 'driver unverified');
  });

  it('an account never raises its own flag or KYC, lowering stays allowed', async () => {
    denied(await write(DRV1, update(`users/${DRV1}`, { isDocumentVerify: true })), 'driver raising');
    denied(await write(ALICE, update(`users/${ALICE}`, { kycStatus: 'approved' })), 'customer kycStatus');
    denied(await write(ALICE, update(`users/${ALICE}`, { kycLevel: 'basic' })), 'customer kycLevel');
    allowed(await write(SD2, update(`users/${SD2}`, { isDocumentVerify: false })), 'lowering its own');
  });

  // ---- users: someone else ------------------------------------------------

  it('another account never sets kycStatus / kycLevel (a customer, a store on its staff, a fleet owner on its driver)', async () => {
    denied(await write(BOB, update(`users/${ALICE}`, { kycStatus: 'approved' })), 'Bob on Alice kycStatus');
    denied(await write(BOB, update(`users/${ALICE}`, { kycLevel: 'full' })), 'Bob on Alice kycLevel');
    denied(await write(STORE, update(`users/${SD1}`, { kycLevel: 'basic' })), 'store on its delivery man');
    denied(await write(FLEET, update(`users/${DRV1}`, { kycStatus: 'approved' })), 'fleet owner on its driver');
    allowed(await write(ROOT, update(`users/${ALICE}`, { kycStatus: 'approved', kycLevel: 'basic' })), 'the admin');
    assert.equal((await read(`users/${ALICE}`)).kycStatus, 'approved');
  });

  it('a store never raises isDocumentVerify on its staff; lowering and plain edits stay', async () => {
    denied(await write(STORE, update(`users/${SD1}`, { isDocumentVerify: true })), 'store owner raising');
    denied(await write(EMPLOYEE, update(`users/${SD1}`, { isDocumentVerify: true })), 'store employee raising');
    denied(await write(STORE, update(`users/${SD1}`, { firstName: 'Sam', isDocumentVerify: true })), 'hidden in a profile edit');
    denied(await write(MALLORY, update(`users/${SD1}`, { isDocumentVerify: true })), 'a stranger raising');
    denied(await write(MALLORY, update(`users/${SD2}`, { isDocumentVerify: false })), 'a stranger lowering');
    allowed(await write(STORE, update(`users/${SD2}`, { isDocumentVerify: false })), 'lowering');
    allowed(await write(STORE, update(`users/${SD1}`, { firstName: 'Sam', active: false })), 'name and on/off switch');
  });

  it('the fleet owner raises and lowers the flag of its own company driver (its review)', async () => {
    allowed(await write(FLEET, update(`users/${DRV1}`, { isDocumentVerify: true })), 'raise');
    assert.equal((await read(`users/${DRV1}`)).isDocumentVerify, true);
    allowed(await write(FLEET, update(`users/${DRV1}`, { isDocumentVerify: false })), 'lower');
    await seed({ 'users/fleet2': { id: 'fleet2', role: 'driver', isOwner: true, active: true, isDocumentVerify: true } });
    denied(await write('fleet2', update(`users/${DRV1}`, { isDocumentVerify: true })), 'another company');
    denied(await write(FLEET, update(`users/${SD1}`, { isDocumentVerify: true })), "a store's delivery man");
  });

  it('staff are never created verified (store delivery man / employee, fleet driver)', async () => {
    const staff = (uid, role, extra = {}) => create(`users/${uid}`, { id: uid, role, firstName: uid, vendorID: 'v1', active: true, isDocumentVerify: false, isAutoVerify: false, wallet_amount: 0, ...extra });
    denied(await write(STORE, staff('sd9', 'driver', { isDocumentVerify: true })), 'delivery man verified');
    denied(await write(STORE, staff('em9', 'employee', { isDocumentVerify: true })), 'employee verified');
    allowed(await write(STORE, staff('sd9', 'driver')), 'delivery man unverified');
    allowed(await write(STORE, staff('em9', 'employee')), 'employee unverified');
    const fleetDriver = (uid, extra = {}) => create(`users/${uid}`, { id: uid, role: 'driver', firstName: uid, ownerId: FLEET, vendorID: '', active: true, isDocumentVerify: false, isAutoVerify: false, wallet_amount: 0, ...extra });
    denied(await write(FLEET, fleetDriver('fd9', { isDocumentVerify: true })), 'fleet driver verified');
    allowed(await write(FLEET, fleetDriver('fd9')), 'fleet driver unverified');
  });

  // ---- vendors.isDocumentVerify ----------------------------------------------

  it("the store's flag is the admin's: the author and strangers never set it", async () => {
    denied(await write(STORE, update('vendors/v1', { isDocumentVerify: true })), 'author raising');
    denied(await write(STORE, merge('vendors/v1', { title: 'Corner shop', isDocumentVerify: true })), 'author, hidden in a save');
    denied(await write(MALLORY, update('vendors/v1', { isDocumentVerify: true })), 'a stranger raising');
    denied(await write(MALLORY, update('vendors/v2', { isDocumentVerify: false })), 'a stranger lowering');
    denied(await write(STORE, create('vendors/v9', store({ id: 'v9', isDocumentVerify: true }))), 'author creating a verified store');
    allowed(await write(STORE, create('vendors/v9', store({ id: 'v9' }))), 'author creating a store (VendorModel.toJson: no flag)');
    allowed(await write(ROOT, update('vendors/v1', { isDocumentVerify: true })), 'the admin raises');
    allowed(await write(ROOT, update('vendors/v1', { isDocumentVerify: false })), 'the admin lowers');
    allowed(await write(ROOT, create('vendors/v8', store({ id: 'v8', isDocumentVerify: true }))), 'the admin creates verified');
  });

  it("the apps' own vendors writes leave a true flag untouched", async () => {
    // Store app updateVendor: setKnownFields(VendorModel.toJson()) = mergeFields without the flag.
    allowed(await write(STORE, merge('vendors/v2', { id: 'v2', author: STORE, title: 'New name', fcmToken: 't' })), 'author profile save');
    assert.equal((await read('vendors/v2')).isDocumentVerify, true);
    denied(await write(STORE, merge('vendors/v2', { title: 'New name', isDocumentVerify: false })), 'a stale false written back');
    denied(await write(STORE, create('vendors/v2', store({ id: 'v2', title: 'New name' }))), 'a whole set() dropping the flag');
    allowed(await write(STORE, merge('vendors/v3', { title: 'Old shop', isDocumentVerify: false })), 'legacy store: absent == false');
    allowed(await write(ALICE, update('vendors/v2', { reviewsCount: inc(1), reviewsSum: inc(4) })), 'customer review increment');
    allowed(await write(DRV1, update('vendors/v2', { wallet_amount: 120 })), 'driver app store credit');
    allowed(await write(STORE, update('vendors/v2', { subscriptionPlanId: 'p1' })), 'store plan update');
    assert.equal((await read('vendors/v2')).isDocumentVerify, true);
  });
});
