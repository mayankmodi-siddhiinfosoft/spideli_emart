// Spideli Commodities (APP-SPEC-CO-COMMODITIES section 4; .claude/FIRESTORE-RULES-DRAFT.md
// section 1.16): the admin's catalogue and region settings (read by signed-in
// users); the posts (com_items: a published one read by every signed-in user,
// any status by its poster, a missing one read as missing); "I'm interested"
// (com_interests: its author only, never the poster, a missing one refused);
// the deals (com_deals: their buyer and seller). No app writes any of them,
// nor com_checkouts or counters/com_items (the website's server and the admin
// do). On users, commoditiesDocumentVerify is the admin's: the account itself
// writes only false (its document send), nobody else changes it (a store or a
// company on its staff neither), never set at sign-up or by a staff creation.
// The commodities wallet lines are the server's. The Customer app's document
// send: documents_verify/{uid} (type 'customer', the carpool entries kept)
// with the flag lowered in the same write.
// POSTER (Alice) and BUYER (Bob) are customers the admin approved, NEWBIE one
// who never sent documents, STUB a sign-up stub with no role yet, MALLORY a
// stranger, FOOD a delivery driver (a paying account), STORE a store owner with
// its employee STAFF, FLEET a company with its driver FDRV, ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, read, rawBatchOf, create, update, merge, Client, DELETE, ALICE, BOB, MALLORY, REGION, day, later } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const ROOT = 'root_admin';
const POSTER = ALICE;
const BUYER = BOB;
const NEWBIE = 'com_newbie';
const STUB = 'com_stub';
const FOOD = 'driver_food';
const STORE = 'com_store';
const STAFF = 'com_staff';
const SHOP = 'v_com';
const FLEET = 'com_fleet';
const FDRV = 'com_fleet_driver';
const SEC = 'sec_com';
const guest = new Client(null);

const del = (path) => ({ path, op: 'delete' });
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const ids = (r) => r.docs.map((d) => d.id).sort();

const customer = (id, extra = {}) => ({ id, role: 'customer', active: true, firstName: id, wallet_amount: 0, regionIds: [REGION], ...extra });
const employee = (id, extra = {}) => ({ id, role: 'employee', active: true, firstName: 'Sam', vendorID: SHOP, wallet_amount: 0, ...extra });

// A post as the website's server writes it (spec 2.3).
const item = (extra = {}) => ({
  code: 'CMD-000123', section: 'available', kind: 'product', title: 'Maize', description: '', productId: 'cop_maize', productName: 'Maize',
  quantity: 2, unit: 'tonnes', quality: 'Dry', price: 10000, priceOnRequest: false, lookingFor: '', photos: [`https://storage.test/commodities_items/${POSTER}/maize_1.jpg`],
  regionId: REGION, currency: 'XAF', city: 'Yaounde', validUntil: later(30 * day), ownerId: POSTER, sectionId: SEC, status: 'open',
  interestCount: 1, fee: null, source: 'website', createdAt: new Date(), updatedAt: new Date(), publishedAt: new Date(),
  ...extra,
});
// "I'm interested" (spec 2.4).
const interest = (extra = {}) => ({
  itemId: 'cmi_open', itemCode: 'CMD-000123', userId: BUYER, price: 9500, quantity: 2, message: '', status: 'new',
  sectionId: SEC, regionId: REGION, source: 'website', createdAt: new Date(), updatedAt: new Date(),
  ...extra,
});
// A deal Spideli made (spec 2.5).
const deal = (extra = {}) => ({
  itemId: 'cmi_busy', itemCode: 'CMD-000124', interestId: 'cmn_b', buyerId: BUYER, sellerId: POSTER, amount: 19000, currency: 'XAF',
  fee: { type: 'percent', value: 5, amount: 950 }, payment: 'spideli', status: 'awaiting_payment',
  regionId: REGION, sectionId: SEC, createdAt: new Date(), updatedAt: new Date(),
  ...extra,
});
// A documents_verify entry (spec 2.7).
const doc = (documentId, status, extra = {}) => ({ documentId, status, frontImage: `https://img/${documentId}_f.jpg`, backImage: null, ...extra });

describe('Spideli Commodities (spec CO 4)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${POSTER}`]: customer(POSTER, { commoditiesDocumentVerify: true }),
      [`users/${BUYER}`]: customer(BUYER, { commoditiesDocumentVerify: true }),
      [`users/${NEWBIE}`]: customer(NEWBIE),
      // The Customer app's sign-up stub, before its role is written.
      [`users/${STUB}`]: { wallet_amount: 0 },
      [`users/${FOOD}`]: { id: FOOD, role: 'driver', active: true, wallet_amount: 0 },
      [`users/${STORE}`]: { id: STORE, role: 'vendor', active: true, firstName: 'Store', vendorID: SHOP, wallet_amount: 0 },
      [`vendors/${SHOP}`]: { id: SHOP, author: STORE, title: 'Shop' },
      [`users/${STAFF}`]: employee(STAFF),
      [`users/${FLEET}`]: { id: FLEET, role: 'driver', isOwner: true, active: true, isDocumentVerify: true, wallet_amount: 0 },
      [`users/${FDRV}`]: { id: FDRV, role: 'driver', ownerId: FLEET, active: true, isDocumentVerify: false, wallet_amount: 0 },
      [`sections/${SEC}`]: { id: SEC, name: 'Spideli Commodities', serviceTypeFlag: 'commodities-service', isActive: true, regionIds: [REGION] },
      'com_categories/cat_grain': { name: 'Grain', order: 1, active: true },
      'com_products/cop_maize': { name: 'Maize', categoryId: 'cat_grain', units: ['tonnes', 'kg'], active: true },
      [`com_settings/${REGION}`]: { feeType: 'percent', feeValue: 5, validityDays: 30 },
      'com_items/cmi_open': item(),
      // Still 'open' after its date: the admin's hourly job has not run yet.
      'com_items/cmi_past': item({ code: 'CMD-000120', validUntil: later(-day) }),
      'com_items/cmi_wait': item({ code: 'CMD-000125', status: 'waiting', publishedAt: null }),
      'com_items/cmi_refused': item({ code: 'CMD-000126', status: 'refused', refusedReason: 'Blurred photo', publishedAt: null }),
      'com_items/cmi_busy': item({ code: 'CMD-000124', status: 'in_progress' }),
      'com_items/cmi_done': item({ code: 'CMD-000121', status: 'settled' }),
      'com_items/cmi_gone': item({ code: 'CMD-000122', status: 'cancelled', cancelledBy: 'owner' }),
      'com_items/cmi_other': item({ code: 'CMD-000127', ownerId: MALLORY, section: 'needs', kind: 'service', productId: '', productName: '', photos: [] }),
      'com_interests/cmn_b': interest(),
      'com_interests/cmn_m': interest({ userId: MALLORY }),
      'com_deals/cmdd_1': deal(),
      'com_deals/cmdd_2': deal({ buyerId: MALLORY, sellerId: BUYER, itemId: 'cmi_other', itemCode: 'CMD-000127', payment: 'outside', status: 'agreed' }),
      'com_checkouts/cmk_1': { dealId: 'cmdd_1', userId: BUYER, flow: 'commodities_deal', status: 'paid' },
      'counters/com_items': { value: 127 },
      [`documents_verify/${POSTER}`]: { id: POSTER, type: 'customer', documents: [doc('doc_cp_licence', 'approved'), doc('doc_com_id', 'approved')] },
      'wallet/com_cmdd_1_b': { id: 'com_cmdd_1_b', user_id: BUYER, amount: -19000, isTopUp: false, order_id: 'cmdd_1', note: 'Commodities payment CMD-000124', payment_method: 'wallet', payment_status: 'success', date: new Date() },
      'wallet/row_food': { id: 'row_food', user_id: POSTER, amount: 500, isTopUp: true, order_id: 'ord_1', note: 'Refund', payment_method: 'wallet', payment_status: 'success', date: new Date() },
    });
  });

  // ---------------------------------------------------------------- catalogue

  it('the catalogue and the region settings: read by signed-in users, not signed out; written by the admin only', async () => {
    for (const path of ['com_categories/cat_grain', 'com_products/cop_maize', `com_settings/${REGION}`]) {
      const col = path.split('/')[0];
      allowed(await as(NEWBIE).get(path), `${col}: a customer`);
      allowed(await as(NEWBIE).query(col, {}), `${col}: the list`);
      denied(await guest.get(path), `${col}: signed out`);
      denied(await guest.query(col, {}), `${col}: signed out, the list`);
      denied(await write(POSTER, create(`${col}/qa_x`, { name: 'X', active: true })), `${col}: a customer adds`);
      denied(await write(POSTER, update(path, { active: false })), `${col}: a customer changes`);
      denied(await write(POSTER, del(path)), `${col}: a customer deletes`);
      allowed(await write(ROOT, update(path, { active: true })), `${col}: the admin`);
    }
  });

  // ---------------------------------------------------------------- posts

  it('a post: a published one is read by every signed-in user, any status by its poster only; a missing one reads as missing', async () => {
    allowed(await as(BUYER).get('com_items/cmi_open'), 'a published post');
    allowed(await as(BUYER).get('com_items/cmi_past'), 'open past its date (validUntil is not checked; the app hides it)');
    for (const id of ['cmi_wait', 'cmi_refused', 'cmi_done', 'cmi_gone']) {
      denied(await as(BUYER).get(`com_items/${id}`), `${id}: another customer`);
      allowed(await as(POSTER).get(`com_items/${id}`), `${id}: its poster`);
    }
    // Section 1.16: once a post leaves 'open', the other side of its deal no longer reads it.
    denied(await as(BUYER).get('com_items/cmi_busy'), 'in progress: the buyer of its deal');
    allowed(await as(POSTER).get('com_items/cmi_busy'), 'in progress: its poster');
    assert.equal((await as(BUYER).get('com_items/cmi_missing')).status, 404, 'a missing post reads as missing');
    denied(await guest.get('com_items/cmi_open'), 'signed out');
    denied(await guest.get('com_items/cmi_missing'), 'signed out, a missing post');
    allowed(await as(ROOT).get('com_items/cmi_wait'), 'the admin');
  });

  it('post lists: the home filters on status open (any section, region, centre or kind), My posts on ownerId == me; nothing else', async () => {
    const home = await as(BUYER).query('com_items', { where: [['sectionId', '==', SEC], ['status', '==', 'open']] });
    allowed(home, 'the home');
    assert.deepEqual(ids(home), ['cmi_open', 'cmi_other', 'cmi_past']);
    allowed(await as(BUYER).query('com_items', { where: [['sectionId', '==', SEC], ['status', '==', 'open'], ['regionId', '==', REGION], ['section', '==', 'available'], ['kind', '==', 'product']] }), 'a tab of a region, products');
    denied(await as(BUYER).query('com_items', { where: [['sectionId', '==', SEC]] }), 'without the status filter');
    denied(await as(BUYER).query('com_items', { where: [['sectionId', '==', SEC], ['status', '==', 'waiting']] }), 'the posts being checked');
    denied(await guest.query('com_items', { where: [['sectionId', '==', SEC], ['status', '==', 'open']] }), 'signed out');
    const mine = await as(POSTER).query('com_items', { where: [['ownerId', '==', POSTER]] });
    allowed(mine, 'My posts');
    assert.deepEqual(ids(mine), ['cmi_busy', 'cmi_done', 'cmi_gone', 'cmi_open', 'cmi_past', 'cmi_refused', 'cmi_wait']);
    denied(await as(BUYER).query('com_items', { where: [['ownerId', '==', POSTER]] }), "someone else's posts, any status");
    // KNOWN GAP (C7, section 1.16): every published post carries its ownerId.
    const theirs = await as(BUYER).query('com_items', { where: [['ownerId', '==', POSTER], ['status', '==', 'open']] });
    allowed(theirs, "KNOWN GAP: someone's published posts, by their uid");
    assert.deepEqual(ids(theirs), ['cmi_open', 'cmi_past']);
  });

  it('no client writes a post or the code counter, its own neither; the admin does', async () => {
    denied(await write(POSTER, create('com_items/cmi_1766000000000_abcdefghij', item({ status: 'waiting', source: 'app', interestCount: 0 }))), 'posted from the app');
    denied(await write(POSTER, update('com_items/cmi_open', { title: 'Maize, dry' })), 'edited');
    denied(await write(POSTER, update('com_items/cmi_open', { validUntil: later(90 * day) })), 'extended');
    denied(await write(POSTER, update('com_items/cmi_wait', { status: 'cancelled', cancelledBy: 'owner' })), 'withdrawn');
    denied(await write(POSTER, update('com_items/cmi_wait', { status: 'open' })), 'published by its poster');
    denied(await write(BUYER, update('com_items/cmi_open', { interestCount: 2 })), 'the count');
    denied(await write(POSTER, del('com_items/cmi_open')), 'deleted');
    denied(await as(POSTER).get('counters/com_items'), 'the counter read');
    denied(await write(POSTER, update('counters/com_items', { value: 1 })), 'the counter written');
    assert.equal((await read('com_items/cmi_open')).interestCount, 1, 'the count is unchanged');
    assert.equal((await read('com_items/cmi_wait')).status, 'waiting', 'the post is unchanged');
    allowed(await write(ROOT, update('com_items/cmi_wait', { status: 'open' })), 'the admin publishes');
  });

  // ---------------------------------------------------------------- interests

  it("I'm interested: read by its author only, never by the poster; a missing one is refused; written by the server only", async () => {
    allowed(await as(BUYER).get('com_interests/cmn_b'), 'its author');
    const mine = await as(BUYER).query('com_interests', { where: [['userId', '==', BUYER]] });
    allowed(mine, 'My interests');
    assert.deepEqual(ids(mine), ['cmn_b']);
    allowed(await as(BUYER).query('com_interests', { where: [['userId', '==', BUYER], ['itemId', '==', 'cmi_open']] }), 'already interested? (a query)');
    denied(await as(POSTER).get('com_interests/cmn_b'), 'the poster');
    denied(await as(POSTER).query('com_interests', { where: [['itemId', '==', 'cmi_open']] }), "the poster lists its post's interests");
    denied(await as(MALLORY).get('com_interests/cmn_b'), 'another customer');
    denied(await guest.get('com_interests/cmn_b'), 'signed out');
    // Its id is sha1(itemId|uid): a 404 would tell anyone who is interested in what.
    denied(await as(MALLORY).get('com_interests/cmn_0123456789abcdef01234567'), 'a missing one is refused, not read as missing');
    denied(await write(BUYER, create('com_interests/cmn_new', interest({ itemId: 'cmi_other' }))), 'from the app');
    denied(await write(BUYER, update('com_interests/cmn_b', { price: 1 })), 'its price');
    denied(await write(BUYER, update('com_interests/cmn_b', { status: 'chosen' })), 'chosen');
    denied(await write(BUYER, del('com_interests/cmn_b')), 'deleted');
    assert.equal((await read('com_interests/cmn_b')).price, 9500, 'unchanged');
    allowed(await write(ROOT, update('com_interests/cmn_b', { status: 'chosen' })), 'the admin');
  });

  // ---------------------------------------------------------------- deals

  it('a deal is read by its buyer and its seller (a missing one is refused); no client writes a deal or a checkout', async () => {
    allowed(await as(BUYER).get('com_deals/cmdd_1'), 'the buyer');
    allowed(await as(POSTER).get('com_deals/cmdd_1'), 'the seller');
    denied(await as(MALLORY).get('com_deals/cmdd_1'), 'a stranger');
    denied(await guest.get('com_deals/cmdd_1'), 'signed out');
    denied(await as(BUYER).get('com_deals/cmdd_missing'), 'a missing deal');
    const bought = await as(BUYER).query('com_deals', { where: [['buyerId', '==', BUYER]] });
    allowed(bought, 'My deals, bought');
    assert.deepEqual(ids(bought), ['cmdd_1']);
    const sold = await as(BUYER).query('com_deals', { where: [['sellerId', '==', BUYER]] });
    allowed(sold, 'My deals, sold');
    assert.deepEqual(ids(sold), ['cmdd_2']);
    denied(await as(BUYER).query('com_deals', { where: [['itemId', '==', 'cmi_busy']] }), "a post's deals");
    denied(await as(BUYER).query('com_deals', { where: [['buyerId', '==', MALLORY]] }), "someone else's deals");
    for (const uid of [BUYER, POSTER]) {
      denied(await write(uid, update('com_deals/cmdd_1', { status: 'paid', paymentMethod: 'wallet', paidAt: new Date() })), `${uid}: paid`);
      denied(await write(uid, update('com_deals/cmdd_1', { amount: 1 })), `${uid}: the amount`);
      denied(await write(uid, create('com_deals/cmdd_x', deal())), `${uid}: a deal`);
      denied(await as(uid).get('com_checkouts/cmk_1'), `${uid}: a checkout read`);
      denied(await write(uid, create('com_checkouts/cmk_2', { dealId: 'cmdd_1', userId: uid, status: 'created' })), `${uid}: a checkout`);
    }
    assert.equal((await read('com_deals/cmdd_1')).status, 'awaiting_payment', 'unchanged');
    allowed(await write(ROOT, update('com_deals/cmdd_1', { status: 'cancelled' })), 'the admin');
  });

  // ---------------------------------------------------------------- users.commoditiesDocumentVerify

  it('commoditiesDocumentVerify: the account writes only false on its own document, never true, a text, a number, null or a delete', async () => {
    denied(await write(NEWBIE, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: true })), 'self-approval');
    denied(await write(NEWBIE, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: 'true' })), 'a text');
    denied(await write(NEWBIE, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: 1 })), 'a number');
    denied(await write(NEWBIE, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: null })), 'null');
    allowed(await write(NEWBIE, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: false })), 'sent for checking');
    allowed(await write(POSTER, update(`users/${POSTER}`, { commoditiesDocumentVerify: false })), 'approved, sent again');
    denied(await write(BUYER, update(`users/${BUYER}`, { commoditiesDocumentVerify: DELETE })), 'the approval removed');
    denied(await write(BUYER, update(`users/${BUYER}`, { commoditiesDocumentVerify: 'false' })), 'the approval turned into a text');
    allowed(await write(BUYER, update(`users/${BUYER}`, { firstName: 'Bob B.' })), 'an ordinary save keeps it');
    assert.equal((await read(`users/${BUYER}`)).commoditiesDocumentVerify, true, 'still approved');
    // A sign-up stub has no role: its writes are checked as a sign-up.
    denied(await write(STUB, update(`users/${STUB}`, { commoditiesDocumentVerify: true })), 'a sign-up stub approves itself');
    denied(await write(STUB, update(`users/${STUB}`, { commoditiesDocumentVerify: 'true' })), 'a sign-up stub, a text');
    allowed(await write(STUB, update(`users/${STUB}`, { commoditiesDocumentVerify: false })), 'a sign-up stub sends documents');
    allowed(await write(ROOT, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: true })), 'the admin approves');
  });

  it('commoditiesDocumentVerify: nobody else changes it (a store or a company on its staff neither); never set at sign-up or by a staff creation', async () => {
    denied(await write(MALLORY, update(`users/${POSTER}`, { commoditiesDocumentVerify: false })), 'another customer lowers it');
    denied(await write(MALLORY, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: false })), 'another customer marks one as being checked');
    denied(await write(FOOD, update(`users/${NEWBIE}`, { commoditiesDocumentVerify: true })), 'a paying account raises it');
    allowed(await write(MALLORY, update(`users/${POSTER}`, { reviewsCount: 1 })), "another field of another account (as before)");
    denied(await write(STORE, update(`users/${STAFF}`, { commoditiesDocumentVerify: true })), 'a store owner on its employee');
    denied(await write(STORE, update(`users/${STAFF}`, { commoditiesDocumentVerify: false })), 'a store owner marks its employee as being checked');
    allowed(await write(STORE, update(`users/${STAFF}`, { firstName: 'Sam B.', active: false })), 'a store owner edits its employee (as before)');
    denied(await write(FLEET, update(`users/${FDRV}`, { commoditiesDocumentVerify: true })), 'a company on its driver');
    allowed(await write(FLEET, update(`users/${FDRV}`, { isDocumentVerify: true })), 'a company verifies its driver (as before)');
    denied(await write('com_new', create('users/com_new', customer('com_new', { commoditiesDocumentVerify: true }))), 'at sign-up');
    denied(await write('com_new', create('users/com_new', customer('com_new', { commoditiesDocumentVerify: 'true' }))), 'at sign-up, a text');
    allowed(await write('com_new', create('users/com_new', customer('com_new'))), 'a plain sign-up');
    denied(await write(STORE, create('users/com_staff2', employee('com_staff2', { commoditiesDocumentVerify: true }))), 'a store creates an approved employee');
    denied(await write(STORE, create('users/com_staff2', employee('com_staff2', { commoditiesDocumentVerify: false }))), 'a store creates an employee being checked');
    allowed(await write(STORE, create('users/com_staff2', employee('com_staff2'))), 'a store creates its employee (as before)');
    for (const uid of [POSTER, NEWBIE, STAFF, FDRV]) assert.equal((await read(`users/${uid}`)).commoditiesDocumentVerify, uid === POSTER ? true : undefined, `${uid}: unchanged`);
  });

  // ---------------------------------------------------------------- documents

  it('the document send (as carpool): an uploaded entry, the other entries as stored, the flag lowered in the same write', async () => {
    const stored = (await read(`documents_verify/${POSTER}`)).documents;
    const again = [stored[0], doc('doc_com_id', 'uploaded', { frontImage: 'https://img/new_f.jpg' })];
    allowed(await write(POSTER, merge(`documents_verify/${POSTER}`, { id: POSTER, documents: again }), update(`users/${POSTER}`, { commoditiesDocumentVerify: false })), 'sent again, the approved carpool entry kept');
    const first = [doc('doc_com_id', 'uploaded')];
    allowed(await write(NEWBIE, merge(`documents_verify/${NEWBIE}`, { id: NEWBIE, type: 'customer', documents: first }), update(`users/${NEWBIE}`, { commoditiesDocumentVerify: false })), 'a first record');
    denied(await write(MALLORY, merge(`documents_verify/${MALLORY}`, { id: MALLORY, type: 'customer', documents: first }), update(`users/${MALLORY}`, { commoditiesDocumentVerify: true })), 'approved in the same write');
    denied(await write(MALLORY, merge(`documents_verify/${MALLORY}`, { id: MALLORY, type: 'customer', documents: [doc('doc_com_id', 'approved')] })), 'its own entry approved');
    denied(await write(POSTER, merge(`documents_verify/${POSTER}`, { id: POSTER, documents: [{ ...stored[0], frontImage: 'https://img/other.jpg' }, stored[1]] })), 'the approved carpool entry changed');
    denied(await write(MALLORY, merge(`documents_verify/${POSTER}`, { id: POSTER, documents: again })), "someone else's record");
  });

  // ---------------------------------------------------------------- wallet

  it("the commodities wallet lines are the server's; other lines as before", async () => {
    const line = (id, extra = {}) => ({ id, user_id: POSTER, amount: 18050, isTopUp: true, order_id: '', note: 'Wallet Top-up', payment_method: 'wallet', payment_status: 'success', date: new Date(), ...extra });
    const bad = {
      com_cmdd_1_s: line('com_cmdd_1_s', { note: 'Commodities sale' }),
      com_cmdd_2_b: line('com_cmdd_2_b', { amount: -19000, isTopUp: false, note: 'Commodities payment CMD-000127' }),
      refund_com_cmdd_1: line('refund_com_cmdd_1', { note: 'Commodities refund' }),
      tx_service: line('tx_service', { serviceType: 'commodities-service' }),
      tx_deal: line('tx_deal', { order_id: 'cmdd_1' }),
    };
    for (const [id, data] of Object.entries(bad)) denied(await write(POSTER, create(`wallet/${id}`, data)), id);
    allowed(await write(POSTER, create('wallet/tx_topup', line('tx_topup'))), 'a top-up line');
    allowed(await write(POSTER, create('wallet/compensation_1', line('compensation_1'))), "an id that only starts like 'com'");
    allowed(await write(POSTER, create('wallet/tx_num', line('tx_num', { order_id: 12345 }))), 'a legacy numeric order id');
    denied(await write(FOOD, update('wallet/com_cmdd_1_b', { amount: -1 })), 'a paying app on a commodities line');
    allowed(await write(FOOD, update('wallet/row_food', { amount: 600 })), 'a paying app on its line');
    denied(await write(FOOD, update('wallet/row_food', { serviceType: 'commodities-service' })), 'made a commodities line');
    denied(await write(FOOD, update('wallet/row_food', { order_id: 'cmdd_1' })), 'made to name a deal');
    assert.equal((await read('wallet/com_cmdd_1_b')).amount, -19000, 'the payment line is unchanged');
    allowed(await write(ROOT, create('wallet/com_cmdd_1_s', bad.com_cmdd_1_s)), 'the admin');
  });
});
