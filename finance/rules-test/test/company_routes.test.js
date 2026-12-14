// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4
// section 4, the Driver app's owner mode): the routes an approved delivery
// company publishes (company B), the handover of one of company A's parcel
// orders to such a route, B's answer and its choice of driver, the
// collection by B's driver in the same write as the order, the money fields
// and wallet lines only the server (or the admin) writes, and on
// parcel_orders the server's handover fields and who changes the delivery
// fields while an order is handed over.
// A and B are approved delivery companies (users.isOwner and
// isDocumentVerify), NEWCO one not approved yet; DRV_A, DRV_B and DRV_B2
// their drivers (users.ownerId); ALICE the customer who sent the parcels,
// MALLORY a stranger, ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, read, Client, SERVER_TIME, union, ALICE, MALLORY, day, later } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const ROOT = 'root_admin';
const A = 'cr_owner_a';
const B = 'cr_owner_b';
const NEWCO = 'cr_owner_new';
const DRV_A = 'cr_drv_a';
const DRV_B = 'cr_drv_b';
const DRV_B2 = 'cr_drv_b2';
const ON = 'cr_cameroon';
const OFF = 'cr_gabon';
const NONE = 'cr_chad';
const hour = 3600 * 1000;
const guest = new Client(null);

const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const without = (o, ...keys) => Object.fromEntries(Object.entries(o).filter(([k]) => !keys.includes(k)));

const YAOUNDE = { name: 'Yaoundé', address: 'Gare routière de Mvan, Yaoundé, Cameroun', latitude: 3.848, longitude: 11.5021 };
const EDEA = { name: 'Edéa', address: 'Edéa, Cameroun', latitude: 3.8, longitude: 10.1333 };
const DOUALA = { name: 'Douala', latitude: 4.0511, longitude: 9.7679 };
const rid = (tail) => `crr_1765000000000_${tail}`;
const hid = (tail) => `crh_1765000000000_${tail}`;

const owner = (id, name, extra = {}) => ({ id, role: 'driver', active: true, firstName: name, companyName: name, isOwner: true, isDocumentVerify: true, wallet_amount: 0, ...extra });
const driver = (id, ownerId) => ({ id, role: 'driver', active: true, firstName: id, ownerId, isOwner: false, wallet_amount: 0 });

// What the Driver app writes for a route (CrRules.newRoute).
const route = (id, extra = {}) => ({
  id, ownerId: B, regionId: ON, currency: 'XAF',
  from: YAOUNDE, stopOvers: [EDEA], to: DOUALA,
  departureAt: later(day), capacityKg: 100, pricePerKg: 500, notes: 'The truck leaves at 6',
  status: 'published', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
  ...extra,
});
// A route as stored, with the server's bookedKg.
const storedRoute = (id, extra = {}) => ({ ...route(id), bookedKg: 0, createdAt: new Date(), updatedAt: new Date(), ...extra });

// What the Driver app writes for a handover (CrRules.newHandover).
const handover = (id, extra = {}) => ({
  id, orderId: 'po_open', routeId: 'crr_pub', fromOwnerId: A, toOwnerId: B, weightKg: 10,
  status: 'requested', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
  ...extra,
});
const storedHandover = (id, extra = {}) => ({ ...handover(id), createdAt: new Date(), updatedAt: new Date(), ...extra });
// The server's fields once B accepted and A paid (spec 2.3).
const paid = () => ({ price: 5000, pricePerKg: 500, total: 5000, commission: 500, commissionRate: 10, currency: 'XAF', paymentStatus: 'paid', paidAt: new Date() });

// One of company A's parcel orders (paid online, nobody on it yet).
const order = (id, extra = {}) => ({
  id, authorID: ALICE, companyOwnerId: A, carrierOwnerId: A, status: 'Order Placed', parcelStatus: 'Paid',
  payment_method: 'wallet', subTotal: '8000', parcelWeight: '10', qrValue: `spideli:parcel:${id}`,
  trackingEvents: [{ status: 'Paid', role: 'customer', by: ALICE, at: new Date() }],
  createdAt: new Date(),
  ...extra,
});

const step = (status) => ({ status, updatedAt: SERVER_TIME });
const assign = (driverId) => ({ assignedDriverId: driverId, updatedAt: SERVER_TIME });
// CompanyRouteService.collect: CrRules.collectHandoverWrite and
// collectOrderWrite, the handover and the order in one transaction.
const collected = (driverId) => ({ status: 'collected', collectedByDriverId: driverId, collectedAt: SERVER_TIME, updatedAt: SERVER_TIME });
const taken = (driverId, extra = {}) => ({
  driverId, driverID: driverId, driver: { id: driverId, firstName: driverId, ownerId: B },
  status: 'In Transit', parcelStatus: 'Collected',
  trackingEvents: union({ status: 'Collected', role: 'driver', by: driverId, at: new Date(), note: 'Handed over to Beta Cargo' }),
  ...extra,
});
const collect = (driverId, h, orderId, { handoverFields = {}, orderFields = {} } = {}) => [
  update(`company_handovers/${h}`, { ...collected(driverId), ...handoverFields }),
  update(`parcel_orders/${orderId}`, taken(driverId, orderFields)),
];

// The server's wallet line (spec 2.5).
const line = (id, user, amount, extra = {}) => ({
  id, user_id: user, amount, isTopUp: amount > 0, order_id: 'po_paid', serviceType: 'company-routes', transactionUser: 'driver',
  note: 'Company route handover', payment_method: 'wallet', payment_status: 'success', date: new Date(), ...extra,
});

describe('routes between delivery companies (spec COMPANY-ROUTES-4 4)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${A}`]: owner(A, 'Alpha Express', { wallet_amount: 20000 }),
      [`users/${B}`]: owner(B, 'Beta Cargo'),
      [`users/${NEWCO}`]: owner(NEWCO, 'New Co', { isDocumentVerify: false }),
      [`users/${DRV_A}`]: driver(DRV_A, A),
      [`users/${DRV_B}`]: driver(DRV_B, B),
      [`users/${DRV_B2}`]: driver(DRV_B2, B),
      [`regions/${ON}`]: { id: ON, name: 'Cameroon', companyRoutes: { enabled: true, commissionType: 'percentage', commission: 10 } },
      [`regions/${OFF}`]: { id: OFF, name: 'Gabon', companyRoutes: { enabled: false, commissionType: 'percentage', commission: 10 } },
      [`regions/${NONE}`]: { id: NONE, name: 'Chad' },
      'company_routes/crr_pub': storedRoute('crr_pub'),
      'company_routes/crr_full': storedRoute('crr_full', { capacityKg: 20, bookedKg: 15 }),
      'company_routes/crr_left': storedRoute('crr_left', { departureAt: later(-hour) }),
      'company_routes/crr_off': storedRoute('crr_off', { status: 'cancelled' }),
      'company_routes/crr_gabon': storedRoute('crr_gabon', { regionId: OFF }),
      'company_routes/crr_mine': storedRoute('crr_mine', { ownerId: A }),
      'parcel_orders/po_open': order('po_open'),
      'parcel_orders/po_carried': order('po_carried', { companyOwnerId: '', status: 'Driver Accepted', driverId: DRV_A, driverID: DRV_A }),
      'parcel_orders/po_moving': order('po_moving', { status: 'In Transit', parcelStatus: 'Collected', driverId: DRV_A, driverID: DRV_A }),
      'parcel_orders/po_done': order('po_done', { status: 'Order Completed', parcelStatus: 'Delivered', driverId: DRV_A, driverID: DRV_A }),
      'parcel_orders/po_other': order('po_other', { companyOwnerId: NEWCO, carrierOwnerId: NEWCO }),
      'parcel_orders/po_paid': order('po_paid', { status: 'Driver Accepted', driverId: DRV_A, driverID: DRV_A, companyHandoverId: 'crh_paid', handedOverToOwnerId: B }),
      'parcel_orders/po_chosen': order('po_chosen', { companyHandoverId: 'crh_chosen', handedOverToOwnerId: B }),
      'parcel_orders/po_taken': order('po_taken', { status: 'In Transit', parcelStatus: 'Collected', driverId: DRV_B, driverID: DRV_B, companyHandoverId: 'crh_taken', handedOverToOwnerId: B }),
      'company_handovers/crh_req': storedHandover('crh_req'),
      'company_handovers/crh_unpaid': storedHandover('crh_unpaid', { orderId: 'po_moving', status: 'accepted', paymentStatus: 'unpaid' }),
      'company_handovers/crh_paid': storedHandover('crh_paid', { orderId: 'po_paid', status: 'accepted', ...paid() }),
      'company_handovers/crh_chosen': storedHandover('crh_chosen', { orderId: 'po_chosen', status: 'accepted', assignedDriverId: DRV_B2, ...paid() }),
      'company_handovers/crh_taken': storedHandover('crh_taken', { orderId: 'po_taken', status: 'collected', collectedByDriverId: DRV_B, collectedAt: new Date(), ...paid() }),
      'company_handovers/crh_other': storedHandover('crh_other', { orderId: 'po_other', routeId: 'crr_mine', fromOwnerId: NEWCO, toOwnerId: A }),
      'wallet/company_handover_crh_paid_c': line('company_handover_crh_paid_c', A, -5000),
    });
  });

  // ---------------------------------------------------------------- routes

  it('a route is read by any signed-in user: the region\'s published routes, My routes', async () => {
    denied(await guest.get('company_routes/crr_pub'), 'signed out');
    allowed(await as(ALICE).get('company_routes/crr_off'), 'any status');
    const region = await as(A).query('company_routes', { where: [['regionId', '==', ON], ['status', '==', 'published']] });
    allowed(region, 'the routes A may hand an order to');
    assert.deepEqual(region.docs.map((d) => d.id).sort(), ['crr_full', 'crr_left', 'crr_mine', 'crr_pub']);
    const mine = await as(B).query('company_routes', { where: [['ownerId', '==', B]] });
    allowed(mine, 'My routes');
    assert.equal(mine.docs.length, 5);
  });

  it('publish: an approved delivery company, the app\'s fields exactly, in a region where routes are on', async () => {
    allowed(await write(B, create(`company_routes/${rid('a')}`, route(rid('a')))));
    const stored = await read(`company_routes/${rid('a')}`);
    assert.equal(stored.status, 'published');
    assert.equal(stored.bookedKg, undefined);
    allowed(await write(B, create(`company_routes/${rid('b')}`, without(route(rid('b')), 'stopOvers', 'notes'))), 'no stop-over, no notes');
    const five = [EDEA, YAOUNDE, EDEA, YAOUNDE, EDEA];
    allowed(await write(B, create(`company_routes/${rid('c')}`, route(rid('c'), { stopOvers: five }))), '5 stop-overs');
    allowed(await write(B, create(`company_routes/${rid('d')}`, route(rid('d'), { pricePerKg: 0, capacityKg: 0.5, currency: 'EUR' }))), 'free, half a kilo, another currency');
    allowed(await write(A, create(`company_routes/${rid('e')}`, route(rid('e'), { ownerId: A }))), 'company A publishes too');

    denied(await write(NEWCO, create(`company_routes/${rid('f')}`, route(rid('f'), { ownerId: NEWCO }))), 'not approved yet');
    denied(await write(DRV_B, create(`company_routes/${rid('f')}`, route(rid('f'), { ownerId: DRV_B }))), 'a driver, not a company');
    denied(await write(MALLORY, create(`company_routes/${rid('f')}`, route(rid('f'), { ownerId: MALLORY }))), 'a customer');
    denied(await guest.commit(rawBatchOf([create(`company_routes/${rid('f')}`, route(rid('f')))])), 'signed out');
    const bad = {
      'for another company': { ownerId: A },
      'routes off in the region': { regionId: OFF },
      'a region without the setting': { regionId: NONE },
      'a region that does not exist': { regionId: 'cr_nowhere' },
      'booked kg': { bookedKg: 0 },
      'a money field': { commission: 10 },
      'completed at once': { status: 'completed' },
      'left already': { departureAt: later(-hour) },
      'a departure that is no time': { departureAt: 'tomorrow' },
      'no room': { capacityKg: 0 },
      'more than 100 t': { capacityKg: 100001 },
      'room as text': { capacityKg: '100' },
      'a negative price': { pricePerKg: -1 },
      '6 stop-overs': { stopOvers: [EDEA, EDEA, EDEA, EDEA, EDEA, EDEA] },
      'a stop-over without its position': { stopOvers: [{ name: 'Edéa' }] },
      'a place with another key': { from: { ...YAOUNDE, city: 'Yaoundé' } },
      'a place without a name': { to: { ...DOUALA, name: '' } },
      'notes of 501 characters': { notes: 'x'.repeat(501) },
      'a client time': { createdAt: new Date() },
      'another id': { id: rid('zzz') },
    };
    for (const [what, change] of Object.entries(bad)) {
      denied(await write(B, create(`company_routes/${rid('g')}`, route(rid('g'), change))), what);
    }
  });

  it('B cancels its published route, or completes it once it left; nothing else changes', async () => {
    allowed(await write(B, update('company_routes/crr_pub', step('cancelled'))), 'cancel');
    assert.equal((await read('company_routes/crr_pub')).status, 'cancelled');
    denied(await write(B, update('company_routes/crr_pub', step('published'))), 'published again');
    allowed(await write(B, update('company_routes/crr_left', step('completed'))), 'completed once it left');
    denied(await write(B, update('company_routes/crr_full', step('completed'))), 'completed before it left');
    denied(await write(B, update('company_routes/crr_off', step('completed'))), 'a cancelled route');
    const bad = {
      'booked kg': { bookedKg: 0, updatedAt: SERVER_TIME },
      'the room': { capacityKg: 200, updatedAt: SERVER_TIME },
      'the price': { pricePerKg: 400, updatedAt: SERVER_TIME },
      'the departure': { departureAt: later(2 * day), updatedAt: SERVER_TIME },
      'the owner': { ownerId: A, updatedAt: SERVER_TIME },
      'cancel with a client time': { status: 'cancelled', updatedAt: new Date() },
    };
    for (const [what, change] of Object.entries(bad)) denied(await write(B, update('company_routes/crr_full', change)), what);
    denied(await write(A, update('company_routes/crr_full', step('cancelled'))), 'another company');
    denied(await write(DRV_B, update('company_routes/crr_full', step('cancelled'))), 'B\'s driver');
    denied(await write(B, { path: 'company_routes/crr_full', op: 'delete' }), 'no app deletes a route');
    allowed(await write(ROOT, update('company_routes/crr_full', { bookedKg: 20 })), 'the admin (the server: bookedKg)');
    allowed(await write(ROOT, { path: 'company_routes/crr_full', op: 'delete' }), 'the admin deletes');
    await seed({ [`users/${B}`]: owner(B, 'Beta Cargo', { isDocumentVerify: false }) });
    denied(await write(B, update('company_routes/crr_gabon', step('cancelled'))), 'B no longer approved');
  });

  // ------------------------------------------------------------- handovers

  it('hand over: one of A\'s orders, to another company\'s route that takes it, requested, no money field', async () => {
    allowed(await write(A, create(`company_handovers/${hid('a')}`, handover(hid('a')))));
    const stored = await read(`company_handovers/${hid('a')}`);
    assert.equal(stored.status, 'requested');
    assert.equal(stored.paymentStatus, undefined);
    allowed(await write(A, create(`company_handovers/${hid('b')}`, handover(hid('b'), { orderId: 'po_carried' }))), 'an order A carries for another company (carrierOwnerId)');
    allowed(await write(A, create(`company_handovers/${hid('c')}`, handover(hid('c'), { orderId: 'po_moving', routeId: 'crr_full', weightKg: 5 }))), 'exactly the free room');
    allowed(await write(A, create(`company_handovers/${hid('d')}`, handover(hid('d'), { weightKg: 2.5 }))), 'a weight with decimals');

    const bad = {
      'more than the free room': { routeId: 'crr_full', weightKg: 6 },
      'no weight': { weightKg: 0 },
      'a weight as text': { weightKg: '10' },
      'a price': { price: 5000 },
      'paid': { paymentStatus: 'paid' },
      'a commission': { commission: 0 },
      'a driver chosen': { assignedDriverId: DRV_B },
      'accepted at once': { status: 'accepted' },
      'for another company': { fromOwnerId: NEWCO },
      'to its own route': { routeId: 'crr_mine', toOwnerId: A },
      'to someone other than the route\'s company': { toOwnerId: NEWCO },
      'a cancelled route': { routeId: 'crr_off' },
      'a route that left': { routeId: 'crr_left' },
      'routes off in the route\'s region': { routeId: 'crr_gabon' },
      'a route that does not exist': { routeId: 'crr_nowhere' },
      'another company\'s order': { orderId: 'po_other' },
      'a delivered order': { orderId: 'po_done' },
      'an order handed over already': { orderId: 'po_paid' },
      'an order that does not exist': { orderId: 'po_nowhere' },
      'a client time': { createdAt: new Date() },
      'another id': { id: hid('zzz') },
    };
    for (const [what, change] of Object.entries(bad)) {
      denied(await write(A, create(`company_handovers/${hid('e')}`, handover(hid('e'), change))), what);
    }
    denied(await write(NEWCO, create(`company_handovers/${hid('e')}`, handover(hid('e'), { fromOwnerId: NEWCO, orderId: 'po_other' }))), 'not approved yet');
    denied(await write(DRV_A, create(`company_handovers/${hid('e')}`, handover(hid('e'), { fromOwnerId: DRV_A }))), 'A\'s driver');
    denied(await write(MALLORY, create(`company_handovers/${hid('e')}`, handover(hid('e'), { fromOwnerId: MALLORY }))), 'a stranger');
  });

  it('A cancels until the parcel is collected; B accepts or refuses a request; the money fields stay the server\'s', async () => {
    allowed(await write(A, update('company_handovers/crh_req', step('cancelled'))), 'A cancels a request');
    allowed(await write(A, update('company_handovers/crh_paid', step('cancelled'))), 'A cancels once accepted (refunded by the server)');
    denied(await write(A, update('company_handovers/crh_taken', step('cancelled'))), 'collected already');
    denied(await write(A, update('company_handovers/crh_other', step('cancelled'))), 'another company\'s handover');

    await seed({ 'company_handovers/crh_req': storedHandover('crh_req') });
    denied(await write(A, update('company_handovers/crh_req', step('accepted'))), 'A accepts its own');
    denied(await write(DRV_B, update('company_handovers/crh_req', step('accepted'))), 'B\'s driver answers');
    denied(await write(B, update('company_handovers/crh_req', step('cancelled'))), 'B cancels');
    denied(await write(B, update('company_handovers/crh_req', step('collected'))), 'B jumps to collected');
    denied(await write(B, update('company_handovers/crh_req', { ...step('accepted'), paymentStatus: 'paid' })), 'B marks it paid');
    denied(await write(B, update('company_handovers/crh_req', { ...step('accepted'), price: 1 })), 'B writes the price');
    denied(await write(B, update('company_handovers/crh_req', { status: 'accepted', updatedAt: new Date() })), 'a client time');
    denied(await write(A, update('company_handovers/crh_req', { paymentStatus: 'refunded', updatedAt: SERVER_TIME })), 'A writes the payment');
    denied(await write(A, update('company_handovers/crh_req', { weightKg: 1, updatedAt: SERVER_TIME })), 'A changes the weight');
    allowed(await write(B, update('company_handovers/crh_req', step('accepted'))), 'B accepts');
    denied(await write(B, update('company_handovers/crh_req', step('refused'))), 'B refuses once it accepted');
    await seed({ 'company_handovers/crh_req': storedHandover('crh_req') });
    allowed(await write(B, update('company_handovers/crh_req', step('refused'))), 'B refuses');
    denied(await write(B, update('company_handovers/crh_other', step('accepted'))), 'B answers for A');
    allowed(await write(ROOT, update('company_handovers/crh_taken', { status: 'delivered', paymentStatus: 'settled', ownerEarning: 4500, settledAt: new Date() })), 'the admin (the server)');
    denied(await write(A, { path: 'company_handovers/crh_req', op: 'delete' }), 'no app deletes a handover');
  });

  it('B chooses one of its own drivers to collect, once it accepted', async () => {
    allowed(await write(B, update('company_handovers/crh_paid', assign(DRV_B2))), 'one of B\'s drivers');
    allowed(await write(B, update('company_handovers/crh_paid', assign(DRV_B))), 'another one, later');
    allowed(await write(B, update('company_handovers/crh_unpaid', assign(DRV_B))), 'before the server charged A');
    denied(await write(B, update('company_handovers/crh_paid', assign(DRV_A))), 'A\'s driver');
    denied(await write(B, update('company_handovers/crh_paid', assign(MALLORY))), 'a customer');
    denied(await write(B, update('company_handovers/crh_paid', assign(''))), 'nobody');
    denied(await write(B, update('company_handovers/crh_req', assign(DRV_B))), 'not accepted yet');
    denied(await write(B, update('company_handovers/crh_taken', assign(DRV_B2))), 'collected already');
    denied(await write(B, update('company_handovers/crh_paid', { ...assign(DRV_B), status: 'collected' })), 'with another change');
    denied(await write(A, update('company_handovers/crh_paid', assign(DRV_A))), 'A chooses');
    denied(await write(DRV_B, update('company_handovers/crh_paid', assign(DRV_B))), 'B\'s driver chooses itself');
  });

  it('B\'s driver scans the order: the handover becomes collected and the order theirs, in one write; then the usual delivery', async () => {
    allowed(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid')));
    const h = await read('company_handovers/crh_paid');
    assert.equal(h.status, 'collected');
    assert.equal(h.collectedByDriverId, DRV_B);
    assert.ok(h.collectedAt instanceof Date);
    const o = await read('parcel_orders/po_paid');
    assert.equal(o.driverId, DRV_B);
    assert.equal(o.status, 'In Transit');
    assert.equal(o.parcelStatus, 'Collected');
    assert.equal(o.trackingEvents.at(-1).note, 'Handed over to Beta Cargo');
    assert.equal(o.handedOverToOwnerId, B, 'the server\'s fields stay');
    // The existing completion (ParcelTrackingService): B's driver delivers.
    allowed(await write(DRV_B, update('parcel_orders/po_paid', {
      status: 'Order Completed', parcelStatus: 'Delivered', deliveryProof: { type: 'otp', at: new Date() },
      trackingEvents: union({ status: 'Delivered', role: 'driver', by: DRV_B, at: new Date() }),
    })), 'the usual completion');
    // The chosen driver; a step already further on is kept (Order Shipped stays).
    await seed({ 'parcel_orders/po_chosen': order('po_chosen', { status: 'Order Shipped', parcelStatus: 'In transit', companyHandoverId: 'crh_chosen', handedOverToOwnerId: B }) });
    const keep = [
      update('company_handovers/crh_chosen', collected(DRV_B2)),
      update('parcel_orders/po_chosen', without(taken(DRV_B2), 'status', 'parcelStatus')),
    ];
    allowed(await write(DRV_B2, ...keep), 'the chosen driver, the order shipped already');
    assert.equal((await read('parcel_orders/po_chosen')).status, 'Order Shipped');
  });

  it('company B collects itself', async () => {
    allowed(await write(B, ...collect(B, 'crh_paid', 'po_paid')));
    assert.equal((await read('parcel_orders/po_paid')).driverId, B);
  });

  it('collect: only a paid, accepted handover, by B\'s company (the chosen driver), the handover and the order together', async () => {
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_unpaid', 'po_moving')), 'accepted, not paid yet');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_req', 'po_open')), 'not accepted');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_taken', 'po_taken')), 'collected already');
    denied(await write(DRV_A, ...collect(DRV_A, 'crh_paid', 'po_paid')), 'A\'s driver');
    denied(await write(A, ...collect(A, 'crh_paid', 'po_paid')), 'company A');
    denied(await write(MALLORY, ...collect(MALLORY, 'crh_paid', 'po_paid')), 'a stranger');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_chosen', 'po_chosen')), 'B chose another driver');
    denied(await write(DRV_B, collect(DRV_B, 'crh_paid', 'po_paid')[0]), 'the handover alone');
    denied(await write(DRV_B, collect(DRV_B, 'crh_paid', 'po_paid')[1]), 'the order alone');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid', { handoverFields: { collectedByDriverId: DRV_B2 } })), 'in another driver\'s name');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid', { handoverFields: { collectedAt: new Date() } })), 'a client time');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid', { handoverFields: { paymentStatus: 'settled' } })), 'with a money field');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid', { orderFields: { driverId: DRV_B2 } })), 'the order given to another driver');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid', { orderFields: { status: 'Order Completed' } })), 'delivered at once');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid', { orderFields: { subTotal: '1' } })), 'another order field');
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid', { orderFields: { companyHandoverId: '' } })), 'the server\'s order field');
    await seed({ 'company_handovers/crh_paid': storedHandover('crh_paid', { orderId: 'po_open', status: 'accepted', ...paid() }) });
    denied(await write(DRV_B, ...collect(DRV_B, 'crh_paid', 'po_paid')), 'a handover of another order');
  });

  it('the handovers are read by A, B, B\'s drivers and the admin; each list the app runs', async () => {
    for (const who of [A, B, DRV_B, DRV_B2, ROOT]) allowed(await as(who).get('company_handovers/crh_paid'), who);
    for (const who of [DRV_A, NEWCO, MALLORY, ALICE]) denied(await as(who).get('company_handovers/crh_paid'), who);
    denied(await guest.get('company_handovers/crh_paid'), 'signed out');
    assert.equal((await as(A).get(`company_handovers/${hid('new')}`)).status, 404, 'a handover not created yet (the app\'s transaction): allowed, not found');

    const received = await as(B).query('company_handovers', { where: [['toOwnerId', '==', B]] });
    allowed(received, 'B\'s requests');
    assert.equal(received.docs.length, 5);
    allowed(await as(DRV_B).query('company_handovers', { where: [['toOwnerId', '==', B]] }), 'B\'s driver looks up the order it scanned');
    denied(await as(DRV_A).query('company_handovers', { where: [['toOwnerId', '==', B]] }), 'A\'s driver');
    denied(await as(A).query('company_handovers', { where: [['toOwnerId', '==', B]] }), 'A lists B\'s requests');
    const sent = await as(A).query('company_handovers', { where: [['fromOwnerId', '==', A]] });
    allowed(sent, 'A\'s handovers');
    assert.equal(sent.docs.length, 5);
    denied(await as(B).query('company_handovers', { where: [['fromOwnerId', '==', A]] }), 'B lists A\'s handovers');
    const mine = await as(DRV_B2).query('company_handovers', { where: [['assignedDriverId', '==', DRV_B2]] });
    allowed(mine, 'Parcels to collect');
    assert.deepEqual(mine.docs.map((d) => d.id), ['crh_chosen']);
    denied(await as(DRV_A).query('company_handovers', { where: [['assignedDriverId', '==', DRV_B2]] }), 'someone else\'s parcels');
    denied(await as(MALLORY).query('company_handovers', { where: [['orderId', '==', 'po_paid']] }), 'by order, without the company');
  });

  // ----------------------------------------------------------- parcel_orders

  it('parcel orders: no app writes the server\'s handover fields', async () => {
    allowed(await write(ALICE, create('parcel_orders/po_new', order('po_new'))), 'a new order');
    denied(await write(ALICE, create('parcel_orders/po_new2', order('po_new2', { companyHandoverId: 'crh_paid' }))), 'created handed over');
    denied(await write(ALICE, create('parcel_orders/po_new2', order('po_new2', { handedOverToOwnerId: '' }))), 'even empty');
    denied(await write(A, update('parcel_orders/po_open', { companyHandoverId: 'crh_req' })), 'company A');
    denied(await write(DRV_A, update('parcel_orders/po_moving', { handedOverToOwnerId: B })), 'A\'s driver');
    denied(await write(B, update('parcel_orders/po_paid', { handedOverToOwnerId: null, companyHandoverId: null })), 'B clears them');
    denied(await write(DRV_B, update('parcel_orders/po_taken', { companyHandoverId: 'crh_paid' })), 'B\'s driver');
    allowed(await write(ROOT, update('parcel_orders/po_paid', { handedOverToOwnerId: null, companyHandoverId: null })), 'the admin (the server\'s refund)');
  });

  it('while an order is handed over, only company B, its drivers, the customer and the admin change its delivery fields', async () => {
    allowed(await write(DRV_A, update('parcel_orders/po_moving', { parcelStatus: 'In transit' })), 'not handed over: A\'s driver as before');
    denied(await write(DRV_A, update('parcel_orders/po_paid', { parcelStatus: 'Collected' })), 'A\'s driver, still named on it');
    denied(await write(DRV_A, update('parcel_orders/po_paid', { status: 'In Transit' })), 'A\'s driver moves it on');
    denied(await write(DRV_A, update('parcel_orders/po_paid', { trackingEvents: union({ status: 'Collected', role: 'driver', by: DRV_A, at: new Date() }) })), 'A\'s driver adds a step');
    denied(await write(A, update('parcel_orders/po_paid', { driverId: DRV_A, driverID: DRV_A, parcelStatus: 'Collected' })), 'company A');
    denied(await write(MALLORY, update('parcel_orders/po_taken', { parcelStatus: 'Delivered' })), 'a stranger');
    allowed(await write(DRV_B, update('parcel_orders/po_taken', { parcelStatus: 'In transit' })), 'B\'s driver on it');
    allowed(await write(DRV_B2, update('parcel_orders/po_taken', { parcelStatus: 'Arrived destination' })), 'another of B\'s drivers');
    allowed(await write(B, update('parcel_orders/po_taken', { parcelStatus: 'Out for delivery' })), 'company B');
    allowed(await write(ALICE, update('parcel_orders/po_chosen', { status: 'Order Cancelled' })), 'the customer cancels (the server refunds A)');
    allowed(await write(ROOT, update('parcel_orders/po_taken', { status: 'Order Completed' })), 'the admin');
  });

  // ----------------------------------------------------------------- money

  it('the wallet lines of a handover are the server\'s', async () => {
    denied(await write(A, create('wallet/company_handover_crh_req_c', line('company_handover_crh_req_c', A, -5000))), 'the charge');
    denied(await write(A, create('wallet/refund_company_handover_crh_paid', line('refund_company_handover_crh_paid', A, 5000, { note: 'Company route handover refunded' }))), 'the refund');
    denied(await write(B, create('wallet/earning_company_handover_crh_taken', line('earning_company_handover_crh_taken', B, 4500, { note: 'Company route earning' }))), 'the earning');
    denied(await write(DRV_B, create('wallet/row_x', line('row_x', B, 4500))), 'any line of the service');
    denied(await write(B, create('wallet/earning_company_handover_crh_x', line('earning_company_handover_crh_x', B, 4500, { serviceType: 'parcel_delivery' }))), 'the id alone');
    denied(await write(DRV_B, update('wallet/company_handover_crh_paid_c', { amount: -1 })), 'a business actor changes one');
    allowed(await write(ROOT, create('wallet/earning_company_handover_crh_taken', line('earning_company_handover_crh_taken', B, 4500))), 'the admin (the server)');
    // The order's own earnings at completion, credited to company A (ParcelAmounts.walletUserFor).
    allowed(await write(DRV_B, create('wallet/row_parcel_po_taken', { id: 'row_parcel_po_taken', user_id: A, amount: 7200, isTopUp: true, order_id: 'po_taken', note: 'Parcel Amount credited', payment_method: 'wallet', payment_status: 'success', date: new Date() })), 'the order\'s earnings for A');
  });
});
