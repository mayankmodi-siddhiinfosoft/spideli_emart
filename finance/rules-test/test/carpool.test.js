// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY
// section 4): rides an approved customer publishes from the Customer app,
// the statuses the apps change (the driver answers, starts, finishes or
// cancels; the passenger cancels), the bookings, checkouts and wallet lines
// only the website's server writes, and users.carpoolDocumentVerify, the
// admin's.
// DRIVER is a customer the admin approved, NEWBIE one not approved yet,
// ALICE / BOB passengers, MALLORY a stranger, FOOD a delivery driver (a
// business actor), ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, read, Client, SERVER_TIME, ALICE, BOB, MALLORY, REGION, day, later } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const ROOT = 'root_admin';
const DRIVER = 'cp_driver';
const NEWBIE = 'cp_newbie';
const FOOD = 'driver_food';
const SEC = 'sec_cp';
const SEC_FOOD = 'sec_food';
const hour = 3600 * 1000;
const guest = new Client(null);

const del = (path) => ({ path, op: 'delete' });
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const without = (o, ...keys) => Object.fromEntries(Object.entries(o).filter(([k]) => !keys.includes(k)));

const YAOUNDE = { name: 'Yaoundé', latitude: 3.848, longitude: 11.5021 };
const EDEA = { name: 'Edéa', latitude: 3.8, longitude: 10.1333 };
const DOUALA = { name: 'Douala', latitude: 4.0511, longitude: 9.7679 };
const rid = (tail) => `cpr_1765000000000_${tail}`;

// What the Customer app writes (CpRules.newRide).
const ride = (id, extra = {}) => ({
  id, driverId: DRIVER, sectionId: SEC, regionId: REGION, currency: 'XAF',
  from: YAOUNDE, stopOvers: [EDEA], to: DOUALA,
  legs: [{ price: 3000 }, { price: 1500 }], pricePerSeat: 4500,
  departureAt: later(2 * day), seats: 3,
  car: { brand: 'Toyota', model: 'Corolla', color: 'Grey', plate: 'LT 123 AB' }, notes: 'Meet at the station',
  status: 'published', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
  ...extra,
});
// A ride as stored, with the server's bookedSeats.
const storedRide = (id, extra = {}) => ({ ...ride(id), bookedSeats: 0, createdAt: new Date(), updatedAt: new Date(), ...extra });

// What the website's server writes at payment (spec 2.3).
const booking = (id, extra = {}) => ({
  id, rideId: 'cpr_pub', passengerId: ALICE, driverId: DRIVER, sectionId: SEC, regionId: REGION, currency: 'XAF',
  seats: 2, pickup: YAOUNDE, dropoff: DOUALA, pickupIndex: 0, dropoffIndex: 2,
  seatPrice: 4500, subTotal: 9000, total: 9000, commission: 900, commissionRate: 10,
  departureAt: later(2 * day), status: 'requested', paymentStatus: 'paid', createdAt: new Date(), updatedAt: new Date(),
  ...extra,
});

const accept = { status: 'accepted', updatedAt: SERVER_TIME };
const refuse = { status: 'refused', updatedAt: SERVER_TIME };
const passengerCancel = { status: 'cancelled', cancelledBy: 'passenger', cancelReason: 'passenger', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME };
const rideCancel = (reason = 'My car broke down') => ({ status: 'cancelled', cancelledBy: 'driver', cancelReason: reason, cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME });
const step = (status) => ({ status, updatedAt: SERVER_TIME });

describe('carpool for people (spec CARPOOL-PEOPLE-2 4)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${DRIVER}`]: { id: DRIVER, role: 'customer', active: true, firstName: 'Paul', wallet_amount: 0, carpoolDocumentVerify: true },
      [`users/${NEWBIE}`]: { id: NEWBIE, role: 'customer', active: true, firstName: 'Awa', wallet_amount: 0, carpoolDocumentVerify: false },
      [`users/${FOOD}`]: { id: FOOD, role: 'driver', active: true, sectionIds: [SEC_FOOD], serviceTypes: ['delivery-service'], wallet_amount: 0 },
      [`sections/${SEC}`]: { id: SEC, name: 'Carpool', serviceTypeFlag: 'carpool-service', carpoolSettings: { freeCancelHours: 24 } },
      [`sections/${SEC_FOOD}`]: { id: SEC_FOOD, name: 'Food', serviceTypeFlag: 'delivery-service' },
      'carpool_rides/cpr_pub': storedRide('cpr_pub', { bookedSeats: 2 }),
      'carpool_rides/cpr_soon': storedRide('cpr_soon', { departureAt: later(hour) }),
      'carpool_rides/cpr_ongoing': storedRide('cpr_ongoing', { status: 'ongoing', departureAt: later(-hour) }),
      'carpool_rides/cpr_done': storedRide('cpr_done', { status: 'completed', departureAt: later(-day) }),
      'carpool_rides/cpr_left': storedRide('cpr_left', { departureAt: later(-hour) }),
      'carpool_rides/cpr_off': storedRide('cpr_off', { status: 'cancelled', cancelledBy: 'driver', cancelReason: 'Sick', cancelledAt: new Date() }),
      'carpool_rides/cpr_other': storedRide('cpr_other', { driverId: NEWBIE }),
      'carpool_bookings/cpb_req': booking('cpb_req'),
      'carpool_bookings/cpb_acc': booking('cpb_acc', { status: 'accepted' }),
      'carpool_bookings/cpb_bob': booking('cpb_bob', { passengerId: BOB }),
      'carpool_bookings/cpb_ref': booking('cpb_ref', { status: 'refused', paymentStatus: 'refunded', refundReason: 'refused' }),
      'carpool_bookings/cpb_left': booking('cpb_left', { rideId: 'cpr_left', departureAt: later(-hour) }),
      'carpool_bookings/cpb_ongoing': booking('cpb_ongoing', { rideId: 'cpr_ongoing', status: 'accepted', departureAt: later(-hour) }),
      'carpool_bookings/cpb_off': booking('cpb_off', { rideId: 'cpr_off' }),
      'carpool_checkouts/cpc_1': { id: 'cpc_1', rideId: 'cpr_pub', passengerId: ALICE, seats: 2, total: 9000, status: 'paid' },
      'wallet/cpb_req_c': { id: 'cpb_req_c', user_id: ALICE, amount: -9000, isTopUp: false, order_id: 'cpb_req', serviceType: 'carpool-service', note: 'Carpool seat', payment_method: 'wallet', payment_status: 'success', date: new Date() },
      'wallet/row_food': { id: 'row_food', user_id: ALICE, amount: 500, isTopUp: true, order_id: 'ord_1', note: 'Refund', payment_method: 'wallet', payment_status: 'success', date: new Date() },
    });
  });

  // ---------------------------------------------------------------- rides

  it('a ride is read by any signed-in user; the search lists published rides, My rides the driver\'s own', async () => {
    denied(await guest.get('carpool_rides/cpr_pub'), 'signed out');
    allowed(await as(ALICE).get('carpool_rides/cpr_done'), 'a booking\'s ride, whatever its status');
    const search = await as(ALICE).query('carpool_rides', { where: [['sectionId', '==', SEC], ['status', '==', 'published']] });
    allowed(search);
    assert.deepEqual(search.docs.map((d) => d.id).sort(), ['cpr_left', 'cpr_other', 'cpr_pub', 'cpr_soon']);
    denied(await as(ALICE).query('carpool_rides', { where: [['sectionId', '==', SEC]] }), 'without the status filter');
    const mine = await as(DRIVER).query('carpool_rides', { where: [['driverId', '==', DRIVER]] });
    allowed(mine, 'My rides');
    assert.equal(mine.docs.length, 6);
    denied(await as(MALLORY).query('carpool_rides', { where: [['driverId', '==', DRIVER]] }), 'someone else\'s rides');
    allowed(await as(ROOT).query('carpool_rides', {}), 'the admin');
  });

  it('publish: a customer the admin approved, the app\'s fields exactly, in a Carpool section', async () => {
    allowed(await write(DRIVER, create(`carpool_rides/${rid('aaaaaaaaaa')}`, ride(rid('aaaaaaaaaa')))));
    const stored = await read(`carpool_rides/${rid('aaaaaaaaaa')}`);
    assert.equal(stored.status, 'published');
    assert.equal(stored.bookedSeats, undefined);
    // The most stop-overs: 5, so 6 legs.
    const five = [EDEA, YAOUNDE, EDEA, YAOUNDE, EDEA];
    allowed(await write(DRIVER, create(`carpool_rides/${rid('bbbbbbbbbb')}`, ride(rid('bbbbbbbbbb'), { stopOvers: five, legs: five.concat([DOUALA]).map(() => ({ price: 1000 })), pricePerSeat: 6000 }))), '5 stop-overs');
    allowed(await write(DRIVER, create(`carpool_rides/${rid('cccccccccc')}`, ride(rid('cccccccccc'), { stopOvers: [], legs: [{ price: 15.5 }], pricePerSeat: 15.5, currency: 'EUR' }))), 'no stop-over, a price with decimals');

    denied(await write(NEWBIE, create(`carpool_rides/${rid('dddddddddd')}`, ride(rid('dddddddddd'), { driverId: NEWBIE }))), 'not approved yet');
    denied(await write(MALLORY, create(`carpool_rides/${rid('dddddddddd')}`, ride(rid('dddddddddd'), { driverId: MALLORY }))), 'no approval at all');
    const bad = {
      'for someone else': { driverId: NEWBIE },
      'booked seats': { bookedSeats: 0 },
      'completed by': { completedBy: 'admin' },
      'a money field': { commission: 0 },
      'ongoing at once': { status: 'ongoing' },
      'a client time': { createdAt: new Date() },
      'departed': { departureAt: later(-hour) },
      'over 6 months ahead': { departureAt: later(200 * day) },
      '9 seats': { seats: 9 },
      'no seat': { seats: 0 },
      'a leg missing': { legs: [{ price: 4500 }] },
      'a free leg': { legs: [{ price: 3000 }, { price: 0 }] },
      'a leg with more': { legs: [{ price: 3000 }, { price: 1500, seats: 1 }] },
      'a free ride': { pricePerSeat: 0 },
      '6 stop-overs': { stopOvers: [EDEA, EDEA, EDEA, EDEA, EDEA, EDEA], legs: Array(7).fill({ price: 100 }) },
      'a stop-over without a place': { stopOvers: [{ name: '', latitude: 3.8, longitude: 10.1 }] },
      'a point with more': { to: { ...DOUALA, region: 'Littoral' } },
      'a car with more': { car: { brand: 'Toyota', model: 'Corolla', color: '', plate: 'LT 1', vin: 'X' } },
      'no plate': { car: { brand: 'Toyota', model: 'Corolla', color: '', plate: '' } },
      'no make': { car: { brand: '', model: 'Corolla', color: '', plate: 'LT 1' } },
      'long notes': { notes: 'x'.repeat(501) },
      'no region': { regionId: '' },
      'a food section': { sectionId: SEC_FOOD },
      'a missing section': { sectionId: 'sec_none' },
    };
    for (const [what, extra] of Object.entries(bad)) {
      denied(await write(DRIVER, create(`carpool_rides/${rid('eeeeeeeeee')}`, ride(rid('eeeeeeeeee'), extra))), what);
    }
    denied(await write(DRIVER, create(`carpool_rides/${rid('eeeeeeeeee')}`, without(ride(rid('eeeeeeeeee')), 'notes'))), 'a field missing');
    denied(await write(DRIVER, create('carpool_rides/cpr_x', ride('cpr_x'))), 'not a ride id');
    denied(await write(DRIVER, create(`carpool_rides/${rid('ffffffffff')}`, ride(rid('eeeeeeeeee')))), 'the id is the document\'s');
    allowed(await write(ROOT, create('carpool_rides/cpr_admin', storedRide('cpr_admin'))), 'the admin');
  });

  it('the driver starts from 2 hours before departure, finishes once started, cancels with a reason; statuses only', async () => {
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', step('ongoing'))), 'two days before');
    allowed(await write(DRIVER, update('carpool_rides/cpr_soon', step('ongoing'))), 'an hour before');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', step('completed'))), 'not started');
    denied(await write(DRIVER, update('carpool_rides/cpr_ongoing', { ...step('completed'), completedBy: 'driver' })), 'completedBy');
    denied(await write(DRIVER, update('carpool_rides/cpr_ongoing', { ...step('completed'), bookedSeats: 1 })), 'bookedSeats');
    denied(await write(DRIVER, update('carpool_rides/cpr_ongoing', { status: 'completed', updatedAt: new Date() })), 'a client time');
    denied(await write(NEWBIE, update('carpool_rides/cpr_ongoing', step('completed'))), 'not the driver');
    allowed(await write(DRIVER, update('carpool_rides/cpr_ongoing', step('completed'))));
    denied(await write(DRIVER, update('carpool_rides/cpr_done', step('ongoing'))), 'never back');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { pricePerSeat: 100, updatedAt: SERVER_TIME })), 'the price');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { seats: 8, updatedAt: SERVER_TIME })), 'the seats');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', step('published'))), 'nothing to do');

    denied(await write(DRIVER, update('carpool_rides/cpr_pub', rideCancel(''))), 'no reason');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', rideCancel('x'.repeat(301)))), 'a reason too long');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { ...rideCancel(), cancelledBy: 'admin' })), 'as the admin');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { ...rideCancel(), cancelledAt: new Date() })), 'a client time');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { ...rideCancel(), bookedSeats: 1 })), 'bookedSeats');
    denied(await write(MALLORY, update('carpool_rides/cpr_pub', rideCancel())), 'not the driver');
    denied(await write(DRIVER, update('carpool_rides/cpr_done', rideCancel())), 'completed');
    allowed(await write(DRIVER, update('carpool_rides/cpr_pub', rideCancel())));
    allowed(await write(DRIVER, update('carpool_rides/cpr_soon', rideCancel('Late'))), 'under way');
    const r = await read('carpool_rides/cpr_pub');
    assert.equal(r.status, 'cancelled');
    assert.equal(r.bookedSeats, 2, 'the server\'s, untouched');
    denied(await write(DRIVER, del('carpool_rides/cpr_left')), 'never deleted');
    allowed(await write(ROOT, update('carpool_rides/cpr_left', { status: 'completed', completedBy: 'admin', completedAt: new Date(), updatedAt: new Date() })), 'the admin completes a forgotten ride');
  });

  // ---------------------------------------------------------------- bookings

  it('a booking is read by its passenger and its driver; only the server creates one; the checkouts are the server\'s', async () => {
    allowed(await as(ALICE).get('carpool_bookings/cpb_req'));
    allowed(await as(DRIVER).get('carpool_bookings/cpb_req'));
    denied(await as(BOB).get('carpool_bookings/cpb_req'), 'another passenger');
    denied(await guest.get('carpool_bookings/cpb_req'), 'signed out');
    assert.equal((await as(ALICE).get('carpool_bookings/cpb_missing')).status, 404, 'a missing booking reads as missing');
    const trips = await as(ALICE).query('carpool_bookings', { where: [['passengerId', '==', ALICE]] });
    allowed(trips, 'My trips');
    assert.equal(trips.docs.length, 6);
    allowed(await as(ALICE).query('carpool_bookings', { where: [['passengerId', '==', ALICE], ['rideId', '==', 'cpr_pub']] }), 'mine on a ride');
    allowed(await as(DRIVER).query('carpool_bookings', { where: [['driverId', '==', DRIVER], ['rideId', '==', 'cpr_pub']] }), 'a ride\'s bookings');
    denied(await as(ALICE).query('carpool_bookings', { where: [['rideId', '==', 'cpr_pub']] }), 'everyone\'s on a ride');
    denied(await as(MALLORY).query('carpool_bookings', { where: [['driverId', '==', DRIVER]] }), 'someone else\'s');

    for (const uid of [ALICE, DRIVER]) {
      denied(await write(uid, create('carpool_bookings/cpb_new', booking('cpb_new', { createdAt: SERVER_TIME, updatedAt: SERVER_TIME }))), `${uid} books without paying`);
      denied(await write(uid, del('carpool_bookings/cpb_req')), `${uid} deletes`);
      denied(await as(uid).get('carpool_checkouts/cpc_1'), 'a checkout');
      denied(await write(uid, create('carpool_checkouts/cpc_2', { id: 'cpc_2', passengerId: uid })), 'a checkout');
    }
    allowed(await write(ROOT, create('carpool_bookings/cpb_new', booking('cpb_new'))), 'the admin');
  });

  it('the driver accepts a request before departure on a live ride, or refuses it; status and updatedAt only', async () => {
    denied(await write(ALICE, update('carpool_bookings/cpb_req', accept)), 'the passenger');
    denied(await write(MALLORY, update('carpool_bookings/cpb_req', accept)), 'a stranger');
    denied(await write(DRIVER, update('carpool_bookings/cpb_req', { ...accept, paymentStatus: 'settled' })), 'paymentStatus');
    denied(await write(DRIVER, update('carpool_bookings/cpb_req', { ...accept, seats: 3 })), 'the seats');
    denied(await write(DRIVER, update('carpool_bookings/cpb_req', { ...accept, total: 1 })), 'the total');
    denied(await write(DRIVER, update('carpool_bookings/cpb_req', { status: 'accepted', updatedAt: new Date() })), 'a client time');
    denied(await write(DRIVER, update('carpool_bookings/cpb_req', step('completed'))), 'completed');
    denied(await write(DRIVER, update('carpool_bookings/cpb_req', { ...passengerCancel, cancelledBy: 'driver' })), 'cancelled');
    allowed(await write(DRIVER, update('carpool_bookings/cpb_req', accept)));
    allowed(await write(DRIVER, update('carpool_bookings/cpb_bob', refuse)));
    denied(await write(DRIVER, update('carpool_bookings/cpb_acc', refuse)), 'already accepted');
    denied(await write(DRIVER, update('carpool_bookings/cpb_ref', accept)), 'already refused');
    denied(await write(DRIVER, update('carpool_bookings/cpb_left', accept)), 'departed');
    allowed(await write(DRIVER, update('carpool_bookings/cpb_left', refuse)), 'refused after departure');
    denied(await write(DRIVER, update('carpool_bookings/cpb_off', accept)), 'the ride is cancelled');
    const b = await read('carpool_bookings/cpb_req');
    assert.equal(b.status, 'accepted');
    assert.equal(b.paymentStatus, 'paid');
    assert.equal(b.total, 9000);
  });

  it('the passenger cancels an open booking while its ride is published and has not left', async () => {
    denied(await write(BOB, update('carpool_bookings/cpb_req', passengerCancel)), 'someone else\'s');
    denied(await write(DRIVER, update('carpool_bookings/cpb_req', passengerCancel)), 'the driver');
    denied(await write(ALICE, update('carpool_bookings/cpb_req', { ...passengerCancel, cancelledBy: 'driver' })), 'as the driver');
    denied(await write(ALICE, update('carpool_bookings/cpb_req', { ...passengerCancel, cancelledAt: new Date() })), 'a client time');
    denied(await write(ALICE, update('carpool_bookings/cpb_req', { ...passengerCancel, paymentStatus: 'refunded' })), 'the refund');
    denied(await write(ALICE, update('carpool_bookings/cpb_req', { ...passengerCancel, refundReason: 'passenger_cancelled' })), 'the refund reason');
    denied(await write(ALICE, update('carpool_bookings/cpb_req', { ...passengerCancel, status: 'refused' })), 'refused');
    denied(await write(ALICE, update('carpool_bookings/cpb_req', without(passengerCancel, 'cancelReason'))), 'no reason field');
    allowed(await write(ALICE, update('carpool_bookings/cpb_req', passengerCancel)), 'requested');
    allowed(await write(ALICE, update('carpool_bookings/cpb_acc', passengerCancel)), 'accepted');
    denied(await write(ALICE, update('carpool_bookings/cpb_ref', passengerCancel)), 'refused already');
    denied(await write(ALICE, update('carpool_bookings/cpb_left', passengerCancel)), 'the ride left');
    denied(await write(ALICE, update('carpool_bookings/cpb_ongoing', passengerCancel)), 'the ride is under way');
    denied(await write(ALICE, update('carpool_bookings/cpb_off', passengerCancel)), 'the ride is cancelled');
    denied(await write(ALICE, update('carpool_bookings/cpb_req', passengerCancel)), 'twice');
    const b = await read('carpool_bookings/cpb_acc');
    assert.equal(b.status, 'cancelled');
    assert.equal(b.cancelledBy, 'passenger');
    assert.equal(b.paymentStatus, 'paid', 'the server refunds');
  });

  // ---------------------------------------------------------------- users and wallet

  it('the approval is the admin\'s: nobody raises carpoolDocumentVerify, at sign-up neither', async () => {
    denied(await write(NEWBIE, update(`users/${NEWBIE}`, { carpoolDocumentVerify: true })), 'self-approval');
    allowed(await write(NEWBIE, update(`users/${NEWBIE}`, { firstName: 'Awa B.' })), 'an ordinary save');
    allowed(await write(DRIVER, update(`users/${DRIVER}`, { carpoolDocumentVerify: false })), 'dropping it');
    denied(await write(FOOD, update(`users/${NEWBIE}`, { carpoolDocumentVerify: true })), 'another account');
    denied(await write('cp_new', create('users/cp_new', { id: 'cp_new', role: 'customer', active: true, firstName: 'New', wallet_amount: 0, carpoolDocumentVerify: true })), 'at sign-up');
    allowed(await write('cp_new', create('users/cp_new', { id: 'cp_new', role: 'customer', active: true, firstName: 'New', wallet_amount: 0 })), 'a plain sign-up');
    allowed(await write(ROOT, update(`users/${NEWBIE}`, { carpoolDocumentVerify: true })), 'the admin approves');
  });

  it('the carpool wallet lines are the server\'s; other lines as before', async () => {
    const line = (id, extra = {}) => ({ id, user_id: ALICE, amount: 9000, isTopUp: true, order_id: '', note: 'Wallet Top-up', payment_method: 'wallet', payment_status: 'success', date: new Date(), ...extra });
    const bad = {
      'refund_carpool_cpb_req': line('refund_carpool_cpb_req', { order_id: 'cpb_req' }),
      'earning_carpool_cpb_req': line('earning_carpool_cpb_req'),
      'cpb_x_c': line('cpb_x_c'),
      'cpc_1_r': line('cpc_1_r'),
      'tx_service': line('tx_service', { serviceType: 'carpool-service' }),
      'tx_order': line('tx_order', { order_id: 'cpb_req' }),
    };
    for (const [id, data] of Object.entries(bad)) denied(await write(ALICE, create(`wallet/${id}`, data)), id);
    allowed(await write(ALICE, create('wallet/tx_topup', line('tx_topup'))), 'a top-up line');
    allowed(await write(ALICE, create('wallet/tx_num', line('tx_num', { order_id: 12345 }))), 'a legacy numeric order id');
    denied(await write(FOOD, update('wallet/cpb_req_c', { amount: -1 })), 'a paying app on a carpool line');
    allowed(await write(FOOD, update('wallet/row_food', { amount: 600 })), 'a paying app on its line');
    denied(await write(FOOD, update('wallet/row_food', { serviceType: 'carpool-service' })), 'made a carpool line');
    allowed(await write(ROOT, create('wallet/refund_carpool_cpb_req', bad.refund_carpool_cpb_req)), 'the admin');
  });
});
