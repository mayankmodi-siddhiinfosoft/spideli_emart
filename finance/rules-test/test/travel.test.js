// Spideli Travel (APP-SPEC-TR-TRAVEL section 4; .claude/FIRESTORE-RULES-DRAFT.md
// section 1.18): the routes and the departures are read by every signed-in
// user (the search: `sectionId == S`, + `date == D` for the departures; a
// departure's page: a get), never signed out; a ticket (tr_bookings) only by
// its customer (My bus tickets: `customerId == me`; a ticket's page: a get),
// a counter ticket (no customerId) and a missing one by nobody but the admin.
// No client writes any tr_* document; tr_companies, tr_checkouts, tr_settings
// and tr_withdrawals are closed to every app (the company's own owner too):
// the admin panel, the Store panel's server and the website's server write
// them. The server-written notices (users/{uid}/notifications, types tr_*)
// are read by their owner under the existing rule.
// RIDER (Alice) and OTHER (Bob) are customers with tickets, MALLORY a
// stranger, OWNER the transport company's owner (authorId), ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, read, rawBatchOf, create, update, Client, ALICE, BOB, MALLORY, REGION, day, later } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const ROOT = 'root_admin';
const RIDER = ALICE;
const OTHER = BOB;
const OWNER = 'tr_owner';
const SEC = 'sec_travel';
const CO = 'trc_express';
const ROUTE = 'trr_yde_dla';
const D1 = '2026-12-23';
const D2 = '2026-12-24';
const DEP = `${ROUTE}_20261223_0700`;
const guest = new Client(null);

const del = (path) => ({ path, op: 'delete' });
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const ids = (r) => r.docs.map((d) => d.id).sort();

const customer = (id, extra = {}) => ({ id, role: 'customer', active: true, firstName: id, wallet_amount: 50000, regionIds: [REGION], ...extra });

// A route as the Store panel writes it (spec 2.3).
const route = (extra = {}) => ({
  companyId: CO, sectionId: SEC, regionId: REGION, currency: 'XAF',
  from: { city: 'Yaounde', place: 'Mvan' }, to: { city: 'Douala', place: 'Bonaberi' }, durationMin: 240,
  classes: [{ key: 'std', name: 'Standard', price: 6000, seats: 40 }, { key: 'vip', name: 'VIP', price: 10000, seats: 20 }],
  times: [{ time: '07:00', days: [] }, { time: '15:30', days: [] }], active: true,
  ...extra,
});
// A departure as the server's job makes it (spec 2.4).
const departure = (date, time, extra = {}) => ({
  routeId: ROUTE, companyId: CO, sectionId: SEC, regionId: REGION, currency: 'XAF',
  from: { city: 'Yaounde', place: 'Mvan' }, to: { city: 'Douala', place: 'Bonaberi' }, durationMin: 240,
  departAt: later(day), date, time, zone: 'Africa/Douala',
  classes: [{ key: 'std', name: 'Standard', price: 6000, seats: 40 }, { key: 'vip', name: 'VIP', price: 10000, seats: 20 }],
  booked: { std: 2 }, nextNumber: 3, status: 'scheduled', companyName: 'Express Voyages',
  ...extra,
});
// A ticket as the website's server writes it (spec 2.5).
const ticket = (code, extra = {}) => ({
  code, companyId: CO, companyName: 'Express Voyages', sectionId: SEC, regionId: REGION, currency: 'XAF', routeId: ROUTE,
  departureId: DEP, departureDate: D1, departureTime: '07:00', departAt: later(day),
  from: { city: 'Yaounde', place: 'Mvan' }, to: { city: 'Douala', place: 'Bonaberi' }, classKey: 'std', className: 'Standard', unitPrice: 6000,
  passengers: [{ number: 1, name: 'Alice', phone: '+237600000001', class: 'std', className: 'Standard' }, { number: 2, name: 'Paul', phone: '', class: 'std', className: 'Standard' }],
  amount: 12000, paidTotal: 12000, commission: 1200, companyShare: 10800, companyShareTotal: 10800,
  channel: 'website', status: 'booked', customerId: RIDER, customerName: 'Alice', paymentMethod: 'wallet', paymentReference: '', checkoutId: 'trk_1766400000000_abcdefghij',
  validUntil: later(90 * day), history: [], createdAt: new Date(),
  ...extra,
});

const CLOSED = {
  [`tr_companies/${CO}`]: { name: 'Express Voyages', logo: 'https://storage.test/travel/trc_express/logo.png', sectionId: SEC, regionId: REGION, isActive: true,
    verification: { status: 'approved' }, isDocumentVerify: true, adminCommission: { type: 'percentage', commission: 10 },
    rebookingFee: { type: 'fixed', value: 500 }, rescheduleFee: { type: 'percentage', value: 5 }, validityDays: 90, authorId: OWNER,
    documents: [{ name: 'Licence', url: 'https://storage.test/travel_private/trc_express/licence.pdf' }] },
  'tr_checkouts/trk_1766400000000_abcdefghij': { kind: 'book', flow: 'travel_ticket', userId: RIDER, departureId: DEP, amount: 12000, status: 'paid' },
  [`tr_settings/${REGION}`]: { commission: { type: 'percentage', commission: 10 }, validityDays: 90, openDays: 30, zone: 'Africa/Douala' },
  'tr_withdrawals/trw_1': { companyId: CO, userId: OWNER, amount: 10000, status: 'pending', createdAt: new Date() },
};

describe('Spideli Travel (spec TR 4)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${RIDER}`]: customer(RIDER),
      [`users/${OTHER}`]: customer(OTHER),
      [`users/${OWNER}`]: { id: OWNER, role: 'vendor', active: true, firstName: 'Owner', wallet_amount: 0 },
      [`sections/${SEC}`]: { id: SEC, name: 'Spideli Travel', serviceTypeFlag: 'travel-service', serviceType: 'Travel Service', isActive: true, regionIds: [REGION] },
      [`tr_routes/${ROUTE}`]: route(),
      'tr_routes/trr_dla_yde': route({ from: { city: 'Douala', place: 'Bonaberi' }, to: { city: 'Yaounde', place: 'Mvan' } }),
      'tr_routes/trr_other_sec': route({ sectionId: 'sec_other' }),
      [`tr_departures/${DEP}`]: departure(D1, '07:00'),
      [`tr_departures/${ROUTE}_20261223_1530`]: departure(D1, '15:30', { status: 'cancelled', cancelReason: 'Bus broken' }),
      [`tr_departures/${ROUTE}_20261224_0700`]: departure(D2, '07:00', { departAt: later(2 * day) }),
      'tr_departures/trr_other_sec_20261223_0700': departure(D1, '07:00', { sectionId: 'sec_other', routeId: 'trr_other_sec' }),
      'tr_bookings/TRV-ABC234': ticket('TRV-ABC234'),
      'tr_bookings/TRV-DEF567': ticket('TRV-DEF567', { status: 'open', departAt: later(-day), history: [{ kind: 'cancel', at: new Date(), by: RIDER, fee: 0, diff: 0 }] }),
      'tr_bookings/TRV-GHJ789': ticket('TRV-GHJ789', { customerId: OTHER, customerName: 'Bob' }),
      // A counter ticket has no customerId (spec 2.5).
      'tr_bookings/TRV-KLM234': ticket('TRV-KLM234', { channel: 'counter', customerId: null, customerName: '', paymentMethod: 'cash', checkoutId: null }),
      'tr_bookings/TRV-NPQ567': (() => { const t = ticket('TRV-NPQ567', { channel: 'counter' }); delete t.customerId; return t; })(),
      ...CLOSED,
      [`users/${RIDER}/notifications/tr_n_1`]: { id: 'tr_n_1', type: 'tr_ticket_booked', title: 'Your travel ticket', body: 'Spideli Travel TRV-ABC234: Yaounde - Douala', bookingId: 'TRV-ABC234', read: false, createdAt: new Date() },
      [`users/${RIDER}/notifications/tr_n_2`]: { id: 'tr_n_2', type: 'tr_departure_cancelled', title: 'Your trip was cancelled', body: 'Ticket TRV-DEF567 was refunded', bookingId: 'TRV-DEF567', read: false, createdAt: new Date() },
    });
  });

  // ---------------------------------------------------------------- routes and departures

  it("routes and departures: read by signed-in users exactly as the app queries them (sectionId, + date), and by id; never signed out", async () => {
    const routes = await as(RIDER).query('tr_routes', { where: [['sectionId', '==', SEC]] });
    allowed(routes, 'the cities (routes of the section)');
    assert.deepEqual(ids(routes), ['trr_dla_yde', ROUTE]);
    const deps = await as(RIDER).query('tr_departures', { where: [['sectionId', '==', SEC], ['date', '==', D1]] });
    allowed(deps, "the search (a section's departures of one day)");
    assert.deepEqual(ids(deps), [DEP, `${ROUTE}_20261223_1530`]);
    allowed(await as(RIDER).get(`tr_departures/${DEP}`), "a departure's page");
    allowed(await as(RIDER).get(`tr_routes/${ROUTE}`), 'a route by id');
    assert.equal((await as(RIDER).get(`tr_departures/${ROUTE}_20261225_0700`)).status, 404, 'a missing departure reads as missing');
    allowed(await as(OWNER).query('tr_departures', { where: [['sectionId', '==', SEC], ['date', '==', D1]] }), 'any signed-in account (a vendor)');
    allowed(await as(ROOT).query('tr_departures', {}), 'the admin, unfiltered');
    for (const [what, r] of [
      ['routes', await guest.query('tr_routes', { where: [['sectionId', '==', SEC]] })],
      ['departures', await guest.query('tr_departures', { where: [['sectionId', '==', SEC], ['date', '==', D1]] })],
      ['a departure', await guest.get(`tr_departures/${DEP}`)],
      ['a route', await guest.get(`tr_routes/${ROUTE}`)],
      ['a missing departure', await guest.get(`tr_departures/${ROUTE}_20261225_0700`)],
    ]) denied(r, `a guest: ${what}`);
  });

  it('no client writes a route or a departure (a seat, a status, a new one, a delete); the admin does', async () => {
    for (const uid of [RIDER, OWNER]) {
      denied(await write(uid, create('tr_routes/trr_new', route())), `${uid}: a new route`);
      denied(await write(uid, update(`tr_routes/${ROUTE}`, { active: false })), `${uid}: a route changed`);
      denied(await write(uid, del(`tr_routes/${ROUTE}`)), `${uid}: a route deleted`);
      denied(await write(uid, create(`tr_departures/${ROUTE}_20261225_0700`, departure('2026-12-25', '07:00'))), `${uid}: a new departure`);
      denied(await write(uid, update(`tr_departures/${DEP}`, { booked: { std: 3 }, nextNumber: 4 })), `${uid}: a seat taken`);
      denied(await write(uid, update(`tr_departures/${DEP}`, { status: 'cancelled' })), `${uid}: a departure cancelled`);
      denied(await write(uid, del(`tr_departures/${DEP}`)), `${uid}: a departure deleted`);
    }
    denied(await guest.commit(rawBatchOf([update(`tr_departures/${DEP}`, { booked: { std: 0 } })])), 'a guest');
    assert.deepEqual((await read(`tr_departures/${DEP}`)).booked, { std: 2 }, 'the seats are unchanged');
    allowed(await write(ROOT, update(`tr_departures/${DEP}`, { status: 'departed' })), 'the admin');
    allowed(await write(ROOT, update(`tr_routes/${ROUTE}`, { active: false })), 'the admin, a route');
  });

  // ---------------------------------------------------------------- tickets

  it("a ticket: get and list by its customer only (customerId == me); a counter ticket, a missing one and someone else's are refused", async () => {
    allowed(await as(RIDER).get('tr_bookings/TRV-ABC234'), 'its customer');
    allowed(await as(RIDER).get('tr_bookings/TRV-DEF567'), 'its customer, a cancelled ticket');
    const mine = await as(RIDER).query('tr_bookings', { where: [['customerId', '==', RIDER]] });
    allowed(mine, 'My bus tickets');
    assert.deepEqual(ids(mine), ['TRV-ABC234', 'TRV-DEF567']);
    allowed(await as(RIDER).query('tr_bookings', { where: [['customerId', '==', RIDER]], orderBy: [['departAt', 'desc']] }), 'My bus tickets, latest first');
    allowed(await as(RIDER).query('tr_bookings', { where: [['customerId', '==', RIDER], ['status', '==', 'booked']] }), 'mine, one status');
    denied(await as(RIDER).query('tr_bookings', {}), 'a list without the customerId filter');
    denied(await as(RIDER).query('tr_bookings', { where: [['departureId', '==', DEP]] }), "a departure's tickets (the passenger list)");
    denied(await as(RIDER).query('tr_bookings', { where: [['companyId', '==', CO]] }), "a company's tickets");
    denied(await as(RIDER).query('tr_bookings', { where: [['customerId', '==', OTHER]] }), "someone else's tickets");
    denied(await as(RIDER).query('tr_bookings', { where: [['channel', '==', 'counter']] }), 'the counter tickets');
    denied(await as(RIDER).get('tr_bookings/TRV-GHJ789'), "someone else's ticket");
    denied(await as(MALLORY).get('tr_bookings/TRV-ABC234'), 'a stranger who knows the code');
    denied(await as(OWNER).get('tr_bookings/TRV-ABC234'), "the company's owner (the Store panel reads through its server)");
    denied(await as(RIDER).get('tr_bookings/TRV-KLM234'), 'a counter ticket (customerId null)');
    denied(await as(RIDER).get('tr_bookings/TRV-NPQ567'), 'a counter ticket (no customerId)');
    denied(await as(RIDER).get('tr_bookings/TRV-ZZZ999'), 'a missing ticket is refused, not read as missing');
    denied(await guest.get('tr_bookings/TRV-ABC234'), 'a guest');
    denied(await guest.query('tr_bookings', { where: [['customerId', '==', RIDER]] }), 'a guest, the list');
    allowed(await as(ROOT).get('tr_bookings/TRV-KLM234'), 'the admin, a counter ticket');
    allowed(await as(ROOT).query('tr_bookings', {}), 'the admin, unfiltered');
  });

  it('no client writes a ticket (book, cancel, move, board, a passenger, a delete), its own neither; the admin does', async () => {
    denied(await write(RIDER, create('tr_bookings/TRV-RST234', ticket('TRV-RST234', { channel: 'app', paymentMethod: 'wallet' }))), 'booked from the app');
    denied(await write(MALLORY, create('tr_bookings/TRV-RST235', ticket('TRV-RST235', { customerId: MALLORY }))), 'a stranger books');
    denied(await write(RIDER, update('tr_bookings/TRV-ABC234', { status: 'open' })), 'cancelled');
    denied(await write(RIDER, update('tr_bookings/TRV-DEF567', { status: 'booked', departureId: `${ROUTE}_20261224_0700`, departureDate: D2 })), 'rebooked');
    denied(await write(RIDER, update('tr_bookings/TRV-ABC234', { validUntil: later(365 * day) })), 'its validity');
    denied(await write(RIDER, update('tr_bookings/TRV-ABC234', { passengers: [{ number: 1, name: 'Eve', phone: '', class: 'vip', className: 'VIP' }] })), 'a passenger');
    denied(await write(RIDER, update('tr_bookings/TRV-ABC234', { classKey: 'vip', className: 'VIP' })), 'its class');
    denied(await write(OWNER, update('tr_bookings/TRV-ABC234', { status: 'boarded', boardedAt: new Date(), boardedBy: OWNER })), 'boarded by the owner');
    denied(await write(RIDER, update('tr_bookings/TRV-KLM234', { customerId: RIDER })), 'a counter ticket claimed');
    denied(await write(RIDER, del('tr_bookings/TRV-ABC234')), 'deleted');
    denied(await guest.commit(rawBatchOf([update('tr_bookings/TRV-ABC234', { status: 'open' })])), 'a guest');
    assert.equal((await read('tr_bookings/TRV-ABC234')).status, 'booked', 'the ticket is unchanged');
    assert.equal((await read('tr_bookings/TRV-KLM234')).customerId, null, 'the counter ticket is unchanged');
    allowed(await write(ROOT, update('tr_bookings/TRV-ABC234', { status: 'boarded', boardedAt: new Date(), boardedBy: ROOT })), 'the admin');
  });

  // ---------------------------------------------------------------- closed

  it("companies, checkouts, settings and withdrawals: closed to every app (the company's own owner too), read and written by the admin", async () => {
    for (const path of Object.keys(CLOSED)) {
      const col = path.split('/')[0];
      for (const uid of [RIDER, OWNER]) {
        denied(await as(uid).get(path), `${col}: ${uid} reads`);
        denied(await as(uid).query(col, {}), `${col}: ${uid} lists`);
        denied(await write(uid, update(path, { status: 'x' })), `${col}: ${uid} changes`);
        denied(await write(uid, create(`${col}/qa_new`, { ...CLOSED[path] })), `${col}: ${uid} adds`);
        denied(await write(uid, del(path)), `${col}: ${uid} deletes`);
      }
      denied(await guest.get(path), `${col}: a guest`);
      denied(await guest.query(col, {}), `${col}: a guest lists`);
      denied(await as(RIDER).get(`${col}/qa_missing`), `${col}: a missing one`);
      allowed(await as(ROOT).get(path), `${col}: the admin reads`);
      allowed(await write(ROOT, update(path, { checkedAt: new Date() })), `${col}: the admin writes`);
    }
    // Lists filtered as a panel would: still closed.
    denied(await as(OWNER).query('tr_companies', { where: [['authorId', '==', OWNER]] }), "tr_companies: the owner's own company");
    denied(await as(RIDER).query('tr_checkouts', { where: [['userId', '==', RIDER]] }), "tr_checkouts: the customer's own checkout");
    denied(await as(OWNER).query('tr_withdrawals', { where: [['userId', '==', OWNER]] }), "tr_withdrawals: the owner's own");
    denied(await as(RIDER).query('tr_companies', { where: [['sectionId', '==', SEC]] }), "tr_companies: a section's companies");
    assert.equal((await read(`tr_companies/${CO}`)).authorId, OWNER, 'the company is unchanged');
  });

  // ---------------------------------------------------------------- notices

  it('the server-written tr_* notices: read and listed by their owner (the existing users/{uid}/notifications rule), who only flips read', async () => {
    allowed(await as(RIDER).get(`users/${RIDER}/notifications/tr_n_1`), 'tr_ticket_booked');
    allowed(await as(RIDER).get(`users/${RIDER}/notifications/tr_n_2`), 'tr_departure_cancelled (only saved, no push)');
    const list = await as(RIDER).query('notifications', {}, `users/${RIDER}`);
    allowed(list, 'the Notification Center');
    assert.deepEqual(ids(list), ['tr_n_1', 'tr_n_2']);
    denied(await as(OTHER).get(`users/${RIDER}/notifications/tr_n_1`), 'another customer');
    denied(await guest.get(`users/${RIDER}/notifications/tr_n_1`), 'a guest');
    allowed(await write(RIDER, update(`users/${RIDER}/notifications/tr_n_1`, { read: true })), 'marked read');
    denied(await write(RIDER, update(`users/${RIDER}/notifications/tr_n_2`, { bookingId: 'TRV-GHJ789' })), 'its ticket changed');
  });
});
