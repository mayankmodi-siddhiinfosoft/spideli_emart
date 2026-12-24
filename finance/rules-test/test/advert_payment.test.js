// Store adverts and their payment (client point #113,
// .qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md sections 3 and 4): adverts stay
// public to read; a store user writes only its own stores' adverts and never
// paymentStatus, payment or priority; a new advert waits for the admin; the
// zone prices are the admin's; advertisement_checkouts are the server's only
// (23 Dec 2026: the app pays through the server's API,
// .qa/specs/APP-PAYMENT-API-PROPOSAL.md): the payer and the store's users read
// one, no app writes one.
// OWNER owns s_a and s_b; EMP is an employee of s_a; OTHER owns s_x;
// ROOT is the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, read, admin, Client, SERVER_TIME } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const ROOT = 'root_admin';
const OWNER = 'ad_owner';
const EMP = 'ad_employee';
const OTHER = 'ad_other';
const guest = new Client(null);

const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const del = (path) => ({ path, op: 'delete' });

const start = new Date('2026-12-24T00:00:00Z');
const end = new Date('2027-01-02T23:59:59Z');

// A new advert as the Store app writes it (AdvertService.newAdvert).
const advert = (id, vendorId, extra = {}) => ({
  id, vendorId, title: 'Promo', description: 'All week', type: 'restaurant_promotion', profileImage: 'p', coverImage: 'c', video: null,
  showRating: true, showReview: true, startDate: start, endDate: end,
  status: 'pending', priority: 'N/A', paymentStatus: false, isPaused: null, pauseNote: '', canceledNote: '',
  createdAt: new Date(), updatedAt: new Date(),
  ...extra,
});

// A request as the server writes it (spec 3.4).
const checkout = (id, extra = {}) => ({
  id, advertisementId: 'ad_approved', storeId: 's_a', ownerId: OWNER, paidBy: OWNER, method: 'wallet',
  amount: 20000, currency: 'XAF', days: 10, pricePerDay: 2000, zoneId: 'zone_yaounde', regionId: 'yaounde',
  status: 'created', createdAt: SERVER_TIME,
  ...extra,
});

describe('store adverts and their payment (#113)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${OWNER}`]: { id: OWNER, role: 'vendor', vendorID: 's_a' },
      [`users/${EMP}`]: { id: EMP, role: 'employee', vendorID: 's_a' },
      [`users/${OTHER}`]: { id: OTHER, role: 'vendor', vendorID: 's_x' },
      'vendors/s_a': { id: 's_a', title: 'Alpha', author: OWNER, zoneId: 'zone_yaounde', regionId: 'yaounde', wallet_amount: 50000 },
      'vendors/s_b': { id: 's_b', title: 'Bravo', author: OWNER, zoneId: 'zone_yaounde' },
      'vendors/s_x': { id: 's_x', title: 'Other', author: OTHER, zoneId: 'zone_yaounde', regionId: 'yaounde' },
      'advertisement_prices/zone_yaounde': { zoneId: 'zone_yaounde', zoneName: 'Yaounde', prices: { yaounde: 2000 }, updatedAt: new Date() },
      'advertisements/ad_pending': advert('ad_pending', 's_a'),
      'advertisements/ad_approved': advert('ad_approved', 's_a', { status: 'approved' }),
      'advertisements/ad_paid': advert('ad_paid', 's_a', { status: 'approved', paymentStatus: true, priority: '2', payment: { amount: 20000, currency: 'XAF', method: 'wallet' } }),
      'advertisements/ad_b': advert('ad_b', 's_b', { status: 'approved' }),
      'advertisements/ad_x': advert('ad_x', 's_x', { status: 'approved' }),
      'advertisement_checkouts/adc_other': { ...checkout('adc_other', { advertisementId: 'ad_x', storeId: 's_x', ownerId: OTHER, paidBy: OTHER }), createdAt: new Date() },
    });
  });

  // ---------------------------------------------------------------- adverts

  it('anyone reads an advert, signed out too', async () => {
    allowed(await guest.get('advertisements/ad_paid'), 'guest');
    allowed(await as(OTHER).get('advertisements/ad_pending'), 'another store');
  });

  it("the owner and the store's employee create a pending, unranked, unpaid advert for their store", async () => {
    allowed(await write(OWNER, create('advertisements/ad_new', advert('ad_new', 's_b'))), 'owner, another of their stores');
    allowed(await write(EMP, create('advertisements/ad_new2', advert('ad_new2', 's_a'))), 'employee');
    // The Store app before #113 wrote the same.
    allowed(await write(OWNER, create('advertisements/ad_new3', (({ isPaused, pauseNote, canceledNote, ...rest }) => rest)(advert('ad_new3', 's_a')))), 'without the notes');
  });

  it('a create is refused: another store, already approved, ranked, paid, a payment, a wrong id', async () => {
    denied(await write(OTHER, create('advertisements/ad_n', advert('ad_n', 's_a'))), "another owner's store");
    denied(await write(EMP, create('advertisements/ad_n', advert('ad_n', 's_b'))), "the employee's owner's other store");
    denied(await write(OWNER, create('advertisements/ad_n', advert('ad_n', 's_a', { status: 'approved' }))), 'approved');
    denied(await write(OWNER, create('advertisements/ad_n', advert('ad_n', 's_a', { status: 'updated' }))), 'updated');
    denied(await write(OWNER, create('advertisements/ad_n', advert('ad_n', 's_a', { priority: '1' }))), 'ranked');
    denied(await write(OWNER, create('advertisements/ad_n', advert('ad_n', 's_a', { paymentStatus: true }))), 'paid');
    denied(await write(OWNER, create('advertisements/ad_n', advert('ad_n', 's_a', { payment: { amount: 1 } }))), 'a payment');
    denied(await write(OWNER, create('advertisements/ad_n', advert('ad_other_id', 's_a'))), 'id not the document');
    denied(await guest.commit(rawBatchOf([create('advertisements/ad_n', advert('ad_n', 's_a'))])), 'signed out');
  });

  it('an edit sends the advert back to the admin; a waiting one stays pending', async () => {
    allowed(await write(OWNER, update('advertisements/ad_approved', { title: 'New', status: 'updated', updatedAt: new Date() })), 'approved -> updated');
    allowed(await write(EMP, update('advertisements/ad_pending', { title: 'New', status: 'pending', updatedAt: new Date() })), 'pending stays pending');
    allowed(await write(OWNER, update('advertisements/ad_paid', { title: 'New', status: 'updated', updatedAt: new Date() })), 'a paid advert: its content');
    denied(await write(OWNER, update('advertisements/ad_b', { title: 'New', updatedAt: new Date() })), 'approved content without going back to the admin');
    denied(await write(OWNER, update('advertisements/ad_b', { status: 'pending' })), 'approved -> pending');
    denied(await write(OWNER, update('advertisements/ad_pending', { status: 'approved' })), 'approving itself');
  });

  it('an edit never touches paymentStatus, payment, priority or the cancel note', async () => {
    denied(await write(OWNER, update('advertisements/ad_approved', { status: 'updated', paymentStatus: true })), 'paymentStatus');
    denied(await write(OWNER, update('advertisements/ad_approved', { status: 'updated', payment: { amount: 20000 } })), 'payment');
    denied(await write(OWNER, update('advertisements/ad_approved', { status: 'updated', priority: '1' })), 'priority');
    denied(await write(OWNER, update('advertisements/ad_approved', { status: 'updated', canceledNote: 'Not me' })), 'cancel note');
    denied(await write(OWNER, update('advertisements/ad_paid', { status: 'updated', paymentStatus: false })), 'unpaying');
    // A full set without the payment (the Store app before #113) is refused on a paid advert.
    const { payment, ...noPayment } = advert('ad_paid', 's_a', { status: 'updated', paymentStatus: true, priority: '2' });
    denied(await write(OWNER, create('advertisements/ad_paid', noPayment)), 'a set that drops the payment');
  });

  it('the store moves an unpaid advert to another of its stores, never a paid one', async () => {
    allowed(await write(OWNER, update('advertisements/ad_approved', { vendorId: 's_b', status: 'updated' })), 'unpaid');
    denied(await write(OWNER, update('advertisements/ad_paid', { vendorId: 's_b', status: 'updated' })), 'paid');
    denied(await write(OWNER, update('advertisements/ad_b', { vendorId: 's_x', status: 'updated' })), "to another owner's store");
    denied(await write(EMP, update('advertisements/ad_approved', { vendorId: 's_b', status: 'updated' })), "employee: to the owner's other store");
  });

  it('pause and resume: only isPaused, pauseNote and updatedAt', async () => {
    allowed(await write(OWNER, update('advertisements/ad_paid', { isPaused: true, pauseNote: 'Holidays', updatedAt: new Date() })), 'pause');
    allowed(await write(EMP, update('advertisements/ad_paid', { isPaused: false, pauseNote: '', updatedAt: new Date() })), 'resume');
    denied(await write(OWNER, update('advertisements/ad_paid', { isPaused: true, title: 'x' })), 'pause with content');
    const after = await read('advertisements/ad_paid');
    assert.equal(after.paymentStatus, true);
    assert.equal(after.payment.amount, 20000);
  });

  it("another store's advert: no edit, pause or delete", async () => {
    denied(await write(OTHER, update('advertisements/ad_approved', { title: 'x', status: 'updated' })), 'edit');
    denied(await write(OTHER, update('advertisements/ad_approved', { isPaused: true })), 'pause');
    denied(await write(OTHER, del('advertisements/ad_approved')), 'delete');
    denied(await write(EMP, del('advertisements/ad_b')), "employee: the owner's other store");
    allowed(await write(OWNER, del('advertisements/ad_b')), 'own');
  });

  it('the admin writes anything: approve, rank, mark paid', async () => {
    allowed(await write(ROOT, update('advertisements/ad_pending', { status: 'approved', priority: '1', paymentStatus: true })), 'admin');
    allowed(await write(ROOT, create('advertisements/ad_admin', advert('ad_admin', 's_x', { status: 'approved', priority: '3' }))), 'admin create');
  });

  // ------------------------------------------------------------- prices

  it("prices: a signed-in user reads them; only the admin writes", async () => {
    allowed(await as(OWNER).get('advertisement_prices/zone_yaounde'), 'store');
    denied(await guest.get('advertisement_prices/zone_yaounde'), 'signed out');
    denied(await write(OWNER, update('advertisement_prices/zone_yaounde', { prices: { yaounde: 1 } })), 'store');
    allowed(await write(ROOT, update('advertisement_prices/zone_yaounde', { prices: { yaounde: 2500 } })), 'admin');
  });

  // ------------------------------------------------------------ the payment request (server only)

  it("no app creates a request, not even the Store app's former exact one: the server's only", async () => {
    denied(await write(OWNER, create('advertisement_checkouts/adc_1', checkout('adc_1'))), 'owner, wallet');
    denied(await write(EMP, create('advertisement_checkouts/adc_2', checkout('adc_2', { paidBy: EMP, method: 'mycoolpay' }))), 'employee, a gateway');
    denied(await write(OWNER, create('advertisement_checkouts/adc_3', checkout('adc_3', { status: 'completed' }))), 'completed');
    denied(await guest.commit(rawBatchOf([create('advertisement_checkouts/adc_4', checkout('adc_4'))])), 'signed out');
    allowed(await write(ROOT, create('advertisement_checkouts/adc_5', { ...checkout('adc_5'), createdAt: new Date() })), 'admin');
  });

  it("read: its payer and the store's users; missing reads as missing; lists and writes: the admin", async () => {
    await seed({ 'advertisement_checkouts/adc_1': { ...checkout('adc_1'), createdAt: new Date() } });
    allowed(await as(OWNER).get('advertisement_checkouts/adc_1'), 'payer');
    allowed(await as(EMP).get('advertisement_checkouts/adc_1'), "the store's employee");
    denied(await as(OTHER).get('advertisement_checkouts/adc_1'), 'another store');
    denied(await guest.get('advertisement_checkouts/adc_1'), 'signed out');
    const missing = await as(OWNER).get('advertisement_checkouts/adc_missing');
    assert.equal(missing.status, 404);
    denied(await write(OWNER, update('advertisement_checkouts/adc_1', { status: 'completed' })), 'payer completes');
    denied(await write(OWNER, del('advertisement_checkouts/adc_1')), 'payer deletes');
    denied(await write(OTHER, update('advertisement_checkouts/adc_other', { status: 'failed' })), 'its own payer updates');
    allowed(await write(ROOT, update('advertisement_checkouts/adc_1', { status: 'failed', failureReason: 'x' })), 'admin');
    denied(await as(OWNER).query('advertisement_checkouts', { where: [['paidBy', '==', OWNER]] }), 'a list of its own');
    allowed(await admin.query('advertisement_checkouts', { where: [['paidBy', '==', OWNER]] }), 'admin list');
  });
});
