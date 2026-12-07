// Event tickets (Spideli F5, APP-SPEC-F5-EVENT-TICKETS sections 2, 3.3, 4):
// the admin's catalogue (events, event_categories, event_organizers: public
// read of what is published, admin writes), the server-written orders and
// tickets (the buyer reads its own), the admin-only organizer payouts, and the
// Customer app's only write, its event_checkouts request.
// SEC is the Event section, ev_pub a published event in REGION, ALICE a
// customer, MALLORY another customer, ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, read, dbl, Client, SERVER_TIME, ALICE, MALLORY, REGION, OTHER_REGION } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const ROOT = 'root_admin';
const SEC = 'sec_events';
const SEC2 = 'sec_events_2';
const guest = new Client(null);

const del = (path) => ({ path, op: 'delete' });
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));

// events/{id} as the admin panel writes it (spec 2.3).
const event = (id, extra = {}) => ({
  id, title: 'Jazz Night', sectionId: SEC, regionId: REGION, currency: 'XAF', timezone: 'Africa/Douala',
  categoryId: 'cat_concert', categoryName: 'Concert', organizerId: 'org_1', organizerName: 'Live Nation CM',
  image: 'https://x.test/jazz.jpg', startAt: new Date('2026-12-24T19:00:00Z'), endAt: null,
  venueName: 'Palais', venueAddress: 'Yaounde', latitude: 3.86, longitude: 11.52,
  description: 'Jazz', program: '', accessInfo: '', practicalInfo: '', conditions: '', documents: [],
  ticketTypes: {
    classic: { id: 'classic', name: 'Classic', price: 5000, quantity: 100, sold: 0, order: 1, isActive: true },
    vip: { id: 'vip', name: 'VIP', price: 20000, quantity: 20, sold: 0, order: 2, isActive: true },
  },
  fromPrice: 5000, totalQuantity: 120, ticketsSold: 0, commission: null, status: 'active', statusNote: '',
  isPublished: true, isFeatured: false, maxPerOrder: 10, createdAt: new Date(), updatedAt: new Date(), statusChangedAt: null,
  ...extra,
});

// The Customer app's checkout request: exactly these 11 fields.
const checkout = (id, extra = {}) => ({
  id, eventId: 'ev_pub', customerId: ALICE, method: 'wallet',
  items: [
    { ticketTypeId: 'vip', quantity: 2, holderNames: ['Alice A', 'Bob B'] },
    { ticketTypeId: 'classic', quantity: 1, holderNames: ['Carol C'] },
  ],
  quantity: 3, regionId: REGION, sectionId: SEC, source: 'app', status: 'created', createdAt: SERVER_TIME,
  ...extra,
});

const order = (id, userId) => ({
  id, eventId: 'ev_pub', eventTitle: 'Jazz Night', sectionId: SEC, regionId: REGION, organizerId: 'org_1', userId, customerName: 'x',
  items: [{ ticketTypeId: 'vip', name: 'VIP', price: 20000, quantity: 2, amount: 40000 }], quantity: 2, total: 40000,
  commission: 4000, organizerAmount: 36000, currency: 'XAF', paymentMethod: 'wallet', paymentReference: '', status: 'paid',
  ticketIds: [`evt_${id}_1`], createdAt: new Date(),
});
const ticket = (id, userId) => ({
  id, orderId: 'evo_1', eventId: 'ev_pub', ticketTypeId: 'vip', ticketTypeName: 'VIP', price: 20000, userId, holderName: 'A',
  code: 'ABCDE12345', qrValue: `SPDEVT:${id}:ABCDE12345`, status: 'valid', usedAt: null, usedBy: null, createdAt: new Date(),
});

describe('event tickets (F5)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      'events/ev_pub': event('ev_pub'),
      'events/ev_pub2': event('ev_pub2', { categoryId: 'cat_sport' }),
      'events/ev_sec2': event('ev_sec2', { sectionId: SEC2 }),
      'events/ev_unpub': event('ev_unpub', { isPublished: false }),
      'events/ev_canceled': event('ev_canceled', { status: 'canceled', statusNote: 'Canceled' }),
      'events/ev_postponed': event('ev_postponed', { status: 'postponed', statusNote: 'New date to be announced' }),
      'events/ev_india': event('ev_india', { regionId: OTHER_REGION, currency: 'INR' }),
      'events/ev_nomax': (({ maxPerOrder, ...rest }) => rest)(event('ev_nomax')),
      'events/ev_max4': event('ev_max4', { maxPerOrder: 4 }),
      'events/ev_max200': event('ev_max200', { maxPerOrder: 200 }),
      'event_categories/cat_concert': { id: 'cat_concert', title: 'Concert', description: '', photo: '', order: 1, isActive: true },
      'event_categories/cat_old': { id: 'cat_old', title: 'Old', description: '', photo: '', order: 2, isActive: false },
      'event_organizers/org_1': { id: 'org_1', name: 'Live Nation CM', logo: '', isActive: true },
      'event_organizers/org_off': { id: 'org_off', name: 'Gone', logo: '', isActive: false },
      'event_orders/evo_alice': order('evo_alice', ALICE),
      'event_orders/evo_mallory': order('evo_mallory', MALLORY),
      'event_tickets/evt_alice_1': ticket('evt_alice_1', ALICE),
      'event_tickets/evt_mallory_1': ticket('evt_mallory_1', MALLORY),
      'event_checkouts/evc_mallory': { ...checkout('evc_mallory', { customerId: MALLORY }), createdAt: new Date() },
      'event_organizer_payouts/pay_1': { organizerId: 'org_1', organizerName: 'Live Nation CM', regionId: REGION, currency: 'XAF', amount: 36000, reference: 'r', note: '', createdBy: ROOT, createdAt: new Date() },
    });
  });

  // ---------------------------------------------------------------- the catalogue

  it('a guest and a customer read a published event; an unpublished one is refused; a missing one reads as missing', async () => {
    for (const c of [guest, as(ALICE)]) {
      allowed(await c.get('events/ev_pub'));
      allowed(await c.get('events/ev_canceled'), 'canceled but published (its page shows Canceled)');
      denied(await c.get('events/ev_unpub'), 'unpublished');
      assert.equal((await c.get('events/ev_missing')).status, 404, 'a missing event reads as missing');
    }
    allowed(await as(ROOT).get('events/ev_unpub'), 'the admin');
  });

  it('the app\'s event queries (sectionId / categoryId + isPublished) pass, signed out too; without isPublished they are refused', async () => {
    for (const c of [guest, as(ALICE)]) {
      const home = await c.query('events', { where: [['sectionId', '==', SEC], ['isPublished', '==', true]] });
      allowed(home);
      assert.ok(home.docs.length >= 8 && !home.docs.some((d) => d.id === 'ev_unpub' || d.id === 'ev_sec2'));
      const region = await c.query('events', { where: [['sectionId', '==', SEC], ['isPublished', '==', true], ['regionId', '==', REGION]] });
      allowed(region);
      assert.ok(!region.docs.some((d) => d.id === 'ev_india'));
      const similar = await c.query('events', { where: [['categoryId', '==', 'cat_sport'], ['isPublished', '==', true]] });
      allowed(similar);
      assert.deepEqual(similar.docs.map((d) => d.id), ['ev_pub2']);
      denied(await c.query('events', { where: [['sectionId', '==', SEC]] }), 'without the isPublished filter');
      denied(await c.query('events', { where: [['isPublished', '==', false]] }), 'the unpublished ones');
    }
    const all = await as(ROOT).query('events', { where: [['sectionId', '==', SEC]] });
    allowed(all, 'the admin lists every event');
    assert.ok(all.docs.some((d) => d.id === 'ev_unpub'));
  });

  it('categories and organizers are public (all of them: the app keeps isActive != false)', async () => {
    for (const c of [guest, as(ALICE)]) {
      const cats = await c.query('event_categories', {});
      allowed(cats);
      assert.deepEqual(cats.docs.map((d) => d.id).sort(), ['cat_concert', 'cat_old']);
      const orgs = await c.query('event_organizers', {});
      allowed(orgs);
      assert.equal(orgs.docs.length, 2);
      allowed(await c.get('event_organizers/org_1'));
    }
  });

  it('no client writes an event, a category or an organizer; the admin does', async () => {
    for (const uid of [ALICE, MALLORY]) {
      denied(await write(uid, create('events/ev_new', event('ev_new'))), 'create an event');
      denied(await write(uid, update('events/ev_pub', { 'ticketTypes.vip.sold': 0, ticketsSold: 0 })), 'reset sold');
      denied(await write(uid, update('events/ev_pub', { 'ticketTypes.vip.price': 1 })), 'a price');
      denied(await write(uid, update('events/ev_unpub', { isPublished: true })), 'publish');
      denied(await write(uid, del('events/ev_pub')), 'delete an event');
      denied(await write(uid, create('event_categories/cat_x', { id: 'cat_x', title: 'X', isActive: true })), 'a category');
      denied(await write(uid, update('event_organizers/org_1', { name: 'Mine' })), 'an organizer');
    }
    denied(await guest.commit(rawBatchOf([create('events/ev_new', event('ev_new'))])), 'signed out');
    allowed(await write(ROOT, create('events/ev_new', event('ev_new'))), 'the admin creates');
    allowed(await write(ROOT, update('events/ev_pub', { status: 'canceled' })), 'the admin cancels');
    allowed(await write(ROOT, update('event_categories/cat_old', { isActive: true })));
    allowed(await write(ROOT, del('event_organizers/org_off')));
  });

  // ---------------------------------------------------------------- orders, tickets, payouts

  it('a customer reads only its own tickets and orders (userId == me)', async () => {
    for (const coll of ['event_tickets', 'event_orders']) {
      const r = await as(ALICE).query(coll, { where: [['userId', '==', ALICE]] });
      allowed(r, coll);
      assert.equal(r.docs.length, 1);
      assert.equal(r.docs[0].userId, ALICE);
      denied(await as(ALICE).query(coll, { where: [['userId', '==', MALLORY]] }), `another customer's ${coll}`);
      denied(await as(ALICE).query(coll, {}), `every ${coll}`);
      denied(await guest.query(coll, { where: [['userId', '==', ALICE]] }), `${coll} signed out`);
      allowed(await as(ROOT).query(coll, {}), `the admin lists ${coll}`);
    }
    allowed(await as(ALICE).get('event_tickets/evt_alice_1'));
    allowed(await as(ALICE).get('event_orders/evo_alice'));
    denied(await as(ALICE).get('event_tickets/evt_mallory_1'), 'another customer\'s ticket');
    denied(await as(ALICE).get('event_orders/evo_mallory'), 'another customer\'s order');
  });

  it('no client writes an order or a ticket (not even its own: status, price, usedAt)', async () => {
    denied(await write(ALICE, create('event_orders/evo_new', order('evo_new', ALICE))), 'create an order');
    denied(await write(ALICE, create('event_tickets/evt_new', ticket('evt_new', ALICE))), 'create a ticket');
    denied(await write(ALICE, update('event_orders/evo_alice', { status: 'refunded' })), 'order status');
    denied(await write(ALICE, update('event_orders/evo_alice', { total: 1 })), 'order total');
    denied(await write(ALICE, update('event_tickets/evt_alice_1', { status: 'valid', usedAt: null })), 'un-use a ticket');
    denied(await write(ALICE, update('event_tickets/evt_alice_1', { price: 0 })), 'ticket price');
    denied(await write(ALICE, del('event_tickets/evt_alice_1')), 'delete a ticket');
    denied(await write(MALLORY, update('event_tickets/evt_alice_1', { userId: MALLORY })), 'take someone\'s ticket');
    allowed(await write(ROOT, update('event_tickets/evt_alice_1', { status: 'used', usedAt: new Date(), usedBy: ROOT })), 'the admin\'s Check-in');
  });

  it('organizer payouts are the admin\'s only', async () => {
    denied(await as(ALICE).get('event_organizer_payouts/pay_1'));
    denied(await as(ALICE).query('event_organizer_payouts', {}));
    denied(await write(ALICE, create('event_organizer_payouts/pay_2', { organizerId: 'org_1', amount: 1 })));
    allowed(await as(ROOT).query('event_organizer_payouts', {}));
    allowed(await write(ROOT, create('event_organizer_payouts/pay_2', { organizerId: 'org_1', amount: 1 })));
  });

  // ---------------------------------------------------------------- checkouts

  it('the customer creates its checkout request as the app writes it, then reads it', async () => {
    allowed(await write(ALICE, create('event_checkouts/evc_A1b2C3', checkout('evc_A1b2C3'))));
    allowed(await write(ALICE, create('event_checkouts/evc_A1b2C4', checkout('evc_A1b2C4', {
      method: 'mycoolpay', items: [{ ticketTypeId: 'classic', quantity: 1, holderNames: ['Alice A'] }], quantity: 1,
    }))), 'one ticket by a gateway');
    for (const method of ['mypvit', 'sebpay_cm', 'sebpay_gn', 'pispi']) {
      allowed(await write(ALICE, create(`event_checkouts/evc_${method.replace('_', '')}`, checkout(`evc_${method.replace('_', '')}`, { method }))), method);
    }
    allowed(await as(ALICE).get('event_checkouts/evc_A1b2C3'), 'the live get');
    const stored = await read('event_checkouts/evc_A1b2C3');
    assert.equal(stored.status, 'created');
    assert.equal(stored.items.length, 2);
    assert.equal((await as(ALICE).get('event_checkouts/evc_missing')).status, 404, 'a lost create reads as missing, not refused');
    denied(await as(MALLORY).get('event_checkouts/evc_A1b2C3'), 'another customer');
    denied(await as(ALICE).get('event_checkouts/evc_mallory'), 'another customer\'s request');
    denied(await guest.get('event_checkouts/evc_A1b2C3'), 'signed out');
    denied(await as(ALICE).query('event_checkouts', { where: [['customerId', '==', ALICE]] }), 'lists are the admin\'s');
    allowed(await as(ROOT).query('event_checkouts', {}), 'the admin lists them');
  });

  it('quantity: up to the event\'s maxPerOrder (10 when absent), never above 100', async () => {
    const n = (count) => ({ items: [{ ticketTypeId: 'classic', quantity: count, holderNames: Array(count).fill('A') }], quantity: count });
    allowed(await write(ALICE, create('event_checkouts/evc_m4', checkout('evc_m4', { eventId: 'ev_max4', ...n(4) }))), 'maxPerOrder 4, 4 tickets');
    denied(await write(ALICE, create('event_checkouts/evc_m5', checkout('evc_m5', { eventId: 'ev_max4', ...n(5) }))), 'maxPerOrder 4, 5 tickets');
    allowed(await write(ALICE, create('event_checkouts/evc_d10', checkout('evc_d10', { eventId: 'ev_nomax', ...n(10) }))), 'no maxPerOrder, 10 tickets');
    denied(await write(ALICE, create('event_checkouts/evc_d11', checkout('evc_d11', { eventId: 'ev_nomax', ...n(11) }))), 'no maxPerOrder, 11 tickets');
    allowed(await write(ALICE, create('event_checkouts/evc_h100', checkout('evc_h100', { eventId: 'ev_max200', ...n(100) }))), '100 tickets');
    denied(await write(ALICE, create('event_checkouts/evc_h101', checkout('evc_h101', { eventId: 'ev_max200', ...n(101) }))), '101 tickets');
  });

  it('a postponed event can still be requested (the server decides); 20 items pass, 21 do not', async () => {
    allowed(await write(ALICE, create('event_checkouts/evc_pp', checkout('evc_pp', { eventId: 'ev_postponed' }))));
    const items = (k) => Array.from({ length: k }, (_, i) => ({ ticketTypeId: i % 2 ? 'vip' : 'classic', quantity: 1, holderNames: ['A'] }));
    allowed(await write(ALICE, create('event_checkouts/evc_i20', checkout('evc_i20', { eventId: 'ev_max200', items: items(20), quantity: 20 }))));
    denied(await write(ALICE, create('event_checkouts/evc_i21', checkout('evc_i21', { eventId: 'ev_max200', items: items(21), quantity: 21 }))));
  });

  it('a checkout is refused with a price, for someone else, a wrong method, a bad event or a bad shape', async () => {
    const bad = {
      'a total': { ...checkout('evc_x'), total: 1 },
      'an amount': { ...checkout('evc_x'), amount: 40000 },
      'a price key': { ...checkout('evc_x'), price: 5000 },
      'a missing key': (({ sectionId, ...rest }) => rest)(checkout('evc_x')),
      'no items': (({ items, ...rest }) => rest)(checkout('evc_x')),
      'another customer\'s id': checkout('evc_x', { customerId: MALLORY }),
      'a wrong method': checkout('evc_x', { method: 'stripe' }),
      'the Finance wallet': checkout('evc_x', { method: 'finance_wallet' }),
      'an unpublished event': checkout('evc_x', { eventId: 'ev_unpub' }),
      'a canceled event': checkout('evc_x', { eventId: 'ev_canceled' }),
      'a missing event': checkout('evc_x', { eventId: 'ev_none' }),
      'an event path': checkout('evc_x', { eventId: 'ev_pub/x' }),
      'another region\'s event': checkout('evc_x', { eventId: 'ev_india' }),
      'another region': checkout('evc_x', { regionId: OTHER_REGION }),
      'an empty region': checkout('evc_x', { regionId: '' }),
      'another section': checkout('evc_x', { sectionId: SEC2 }),
      'quantity 0': checkout('evc_x', { quantity: 0 }),
      'quantity negative': checkout('evc_x', { quantity: -1 }),
      'quantity above maxPerOrder': checkout('evc_x', { quantity: 11 }),
      'quantity a float': checkout('evc_x', { quantity: dbl(2.5) }),
      'quantity a string': checkout('evc_x', { quantity: '3' }),
      'an empty items list': checkout('evc_x', { items: [] }),
      'items not a list': checkout('evc_x', { items: { vip: 2 } }),
      'a completed status': checkout('evc_x', { status: 'completed' }),
      'another source': checkout('evc_x', { source: 'website' }),
      'a device time': checkout('evc_x', { createdAt: new Date() }),
      'an id that is not the document id': checkout('evc_y'),
    };
    for (const [what, data] of Object.entries(bad)) denied(await write(ALICE, create('event_checkouts/evc_x', data)), what);
    denied(await write(ALICE, create('event_checkouts/x1', checkout('x1'))), 'an id without evc_');
    denied(await write(ALICE, create('event_checkouts/evo_x1', checkout('evo_x1'))), 'an order prefix');
    denied(await write(ALICE, create('event_checkouts/evc_a_b', checkout('evc_a_b'))), 'an underscore after evc_');
    denied(await write(ALICE, create('event_checkouts/evc_', checkout('evc_'))), 'nothing after evc_');
    denied(await write(MALLORY, create('event_checkouts/evc_x', checkout('evc_x'))), 'a request in Alice\'s name by Mallory');
    denied(await guest.commit(rawBatchOf([create('event_checkouts/evc_x', checkout('evc_x', { customerId: '' }))])), 'signed out');
  });

  it('the customer never overwrites, updates or deletes a checkout; the admin does', async () => {
    allowed(await write(ALICE, create('event_checkouts/evc_A1', checkout('evc_A1'))));
    denied(await write(ALICE, create('event_checkouts/evc_A1', checkout('evc_A1', { method: 'pispi' }))), 'a second set over it');
    denied(await write(ALICE, update('event_checkouts/evc_A1', { status: 'completed' })));
    denied(await write(ALICE, update('event_checkouts/evc_A1', { quantity: 2 })));
    denied(await write(ALICE, del('event_checkouts/evc_A1')));
    denied(await write(ALICE, update('event_checkouts/evc_mallory', { customerId: ALICE })), 'another\'s request');
    allowed(await write(ROOT, update('event_checkouts/evc_A1', { status: 'completed', orderId: 'evo_A1' })), 'the admin');
  });
});
