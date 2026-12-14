// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY
// section 4, with the phase 1 fields of APP-SPEC-CARPOOL-PEOPLE.md): rides an
// approved customer publishes from the Customer app (legs with their
// distances, a copy of one of the driver's cars, seats, luggage, women only),
// the statuses the apps change (the driver answers, starts, finishes or
// cancels; the passenger cancels), the bookings, checkouts and wallet lines
// only the website's server writes, users.carpoolDocumentVerify, the
// admin's; the customer's cars (carpool_vehicles), the reviews and the rating
// they add (carpool_reviews, users.carpoolReview*), the carpool profile.
// Phase 3 (APP-SPEC-CARPOOL-PARCELS-3 section 4): the traveller's answer and
// delivery code, the sender's cancel, and carpool_parcel_codes, read by the
// sender alone. Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 section 4): the
// item types a ride carries (parcelOffers, never parcelBooked, bookedKg nor
// phase 3's parcelSpace), the admin's carpool_item_types, the senders'
// shipping requests and the travellers' offers.
// DRIVER is a customer the admin approved, NEWBIE one not approved yet,
// ALICE / BOB passengers, MALLORY a stranger, FOOD a delivery driver (a
// business actor), ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, read, Client, SERVER_TIME, inc, ALICE, BOB, MALLORY, REGION, day, later } from '../lib/fixtures.js';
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

const YAOUNDE = { name: 'Yaoundé', address: 'Gare routière de Mvan, Yaoundé, Cameroun', latitude: 3.848, longitude: 11.5021 };
const EDEA = { name: 'Edéa', address: 'Edéa, Cameroun', latitude: 3.8, longitude: 10.1333 };
const DOUALA = { name: 'Douala', address: '', latitude: 4.0511, longitude: 9.7679 };
const rid = (tail) => `cpr_1765000000000_${tail}`;
const CAR = 'cpv_1765000000000_aaaaaaaaaa';
const NEWBIE_CAR = 'cpv_1765000000000_bbbbbbbbbb';
const vid = (tail) => `cpv_1765000000000_${tail}`;

// What the Customer app writes for a car (CpRules.vehicleWrite).
const car = (id, extra = {}) => ({
  id, userId: DRIVER, regionId: REGION, vehicleTypeId: 'vt_car', makeId: 'mk_1', makeName: 'Toyota', modelId: 'md_1', modelName: 'Corolla',
  plateNumber: 'LT 123 AB', color: 'Grey', year: 2018, seats: 5, photos: [`https://storage.test/carpool_vehicles/${DRIVER}/${id}_1.jpg`],
  createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
  ...extra,
});
const storedCar = (id, extra = {}) => ({ ...car(id), createdAt: new Date(), updatedAt: new Date(), ...extra });
// The copy a ride carries (CpVehicle.rideCopy).
const copyOf = (c) => ({ makeName: c.makeName, modelName: c.modelName, plateNumber: c.plateNumber, color: c.color, seats: c.seats });
// Leg k from point k to point k + 1, as CpRules.newRide writes them.
const legsOf = (points, prices) => points.slice(0, -1).map((p, k) => ({ from: p, to: points[k + 1], distanceKm: 80 + k, price: prices[k] }));

// What the Customer app writes (CpRules.newRide). [prices]: one per leg.
const ride = (id, { prices, ...extra } = {}) => {
  const from = extra.from ?? YAOUNDE;
  const stopOvers = extra.stopOvers ?? [EDEA];
  const to = extra.to ?? DOUALA;
  const points = [from, ...stopOvers, to];
  const p = prices ?? points.slice(1).map((_, k) => (k === 0 ? 3000 : 1500));
  return {
    id, driverId: DRIVER, sectionId: SEC, regionId: REGION, currency: 'XAF',
    from, stopOvers, to,
    legs: legsOf(points, p), pricePerSeat: p.reduce((a, b) => a + b, 0),
    distanceKm: 241.5, durationMin: 230,
    departureAt: later(2 * day), totalSeats: 3, womenOnly: false, luggage: 1,
    notes: 'Meet at the station', vehicleId: CAR, vehicle: copyOf(car(CAR)),
    status: 'published', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    ...extra,
  };
};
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

const driverDoc = { id: DRIVER, role: 'customer', active: true, firstName: 'Paul', wallet_amount: 0, carpoolDocumentVerify: true, carpoolReviewSum: 9, carpoolReviewCount: 2 };

describe('carpool for people (spec CARPOOL-PEOPLE-2 4, CARPOOL-PEOPLE 2)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${DRIVER}`]: driverDoc,
      [`users/${NEWBIE}`]: { id: NEWBIE, role: 'customer', active: true, firstName: 'Awa', wallet_amount: 0, carpoolDocumentVerify: false },
      [`users/${FOOD}`]: { id: FOOD, role: 'driver', active: true, sectionIds: [SEC_FOOD], serviceTypes: ['delivery-service'], wallet_amount: 0 },
      [`sections/${SEC}`]: { id: SEC, name: 'Carpool', serviceTypeFlag: 'carpool-service', carpoolSettings: { freeCancelHours: 24 } },
      [`sections/${SEC_FOOD}`]: { id: SEC_FOOD, name: 'Food', serviceTypeFlag: 'delivery-service' },
      [`carpool_vehicles/${CAR}`]: storedCar(CAR),
      [`carpool_vehicles/${NEWBIE_CAR}`]: storedCar(NEWBIE_CAR, { userId: NEWBIE, plateNumber: 'CE 777 XY' }),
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
      'carpool_bookings/cpb_done': booking('cpb_done', { rideId: 'cpr_done', status: 'accepted', departureAt: later(-day) }),
      'carpool_bookings/cpb_closed': booking('cpb_closed', { rideId: 'cpr_done', passengerId: BOB, status: 'completed', paymentStatus: 'settled', departureAt: later(-day) }),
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
    assert.deepEqual(stored.legs[1], { from: EDEA, to: DOUALA, distanceKm: 81, price: 1500 });
    // The most stop-overs: 5, so 6 legs (and 7 points, each leg repeating two).
    const five = [EDEA, YAOUNDE, EDEA, YAOUNDE, EDEA];
    allowed(await write(DRIVER, create(`carpool_rides/${rid('bbbbbbbbbb')}`, ride(rid('bbbbbbbbbb'), { stopOvers: five, prices: [1000, 1000, 1000, 1000, 1000, 1000] }))), '5 stop-overs');
    allowed(await write(DRIVER, create(`carpool_rides/${rid('cccccccccc')}`, ride(rid('cccccccccc'), { stopOvers: [], prices: [15.5], currency: 'EUR' }))), 'no stop-over, a price with decimals');
    const unmeasured = ride(rid('gggggggggg'));
    allowed(await write(DRIVER, create(`carpool_rides/${rid('gggggggggg')}`, { ...unmeasured, distanceKm: null, durationMin: null, legs: unmeasured.legs.map((l) => ({ ...l, distanceKm: null })) })), 'Google did not measure it');
    const old = { name: 'Yaoundé', latitude: 3.848, longitude: 11.5021 };
    allowed(await write(DRIVER, create(`carpool_rides/${rid('hhhhhhhhhh')}`, ride(rid('hhhhhhhhhh'), { from: old }))), 'a place without an address');
    allowed(await write(DRIVER, create(`carpool_rides/${rid('iiiiiiiiii')}`, ride(rid('iiiiiiiiii'), { totalSeats: 4, luggage: 0, notes: '' }))), 'every seat the car leaves, no luggage');
    // A leg's points and length are the ride's own description: not compared
    // with the route (the 1000-expression budget of a 5-stop-over ride).
    allowed(await write(DRIVER, create(`carpool_rides/${rid('jjjjjjjjjj')}`, ride(rid('jjjjjjjjjj'), { legs: legsOf([YAOUNDE, YAOUNDE, DOUALA], [3000, 1500]).map((l) => ({ ...l, distanceKm: null })) }))), 'legs not checked against the route');

    denied(await write(NEWBIE, create(`carpool_rides/${rid('dddddddddd')}`, ride(rid('dddddddddd'), { driverId: NEWBIE, vehicleId: NEWBIE_CAR, vehicle: copyOf(storedCar(NEWBIE_CAR, { plateNumber: 'CE 777 XY' })) }))), 'not approved yet');
    denied(await write(MALLORY, create(`carpool_rides/${rid('dddddddddd')}`, ride(rid('dddddddddd'), { driverId: MALLORY }))), 'no approval, no car');
    const bad = {
      'for someone else': { driverId: NEWBIE },
      'booked seats': { bookedSeats: 0 },
      'completed by': { completedBy: 'admin' },
      'a money field': { commission: 0 },
      'ongoing at once': { status: 'ongoing' },
      'a client time': { createdAt: new Date() },
      'departed': { departureAt: later(-hour) },
      'over 6 months ahead': { departureAt: later(200 * day) },
      'more seats than the car leaves': { totalSeats: 5 },
      'no seat': { totalSeats: 0 },
      'the old seats field': { seats: 3 },
      'the old car field': { car: { brand: 'Toyota', model: 'Corolla', color: '', plate: 'LT 1' } },
      'a leg missing': { legs: legsOf([YAOUNDE, DOUALA], [4500]) },
      'a free leg': { prices: [3000, 0] },
      'a leg with more': { legs: legsOf([YAOUNDE, EDEA, DOUALA], [3000, 1500]).map((l, k) => (k === 1 ? { ...l, seats: 1 } : l)) },
      'a leg that is no map': { legs: [3000, 1500] },
      'a free ride': { pricePerSeat: 0 },
      'a ride of no length': { distanceKm: 0 },
      'minutes with decimals': { durationMin: 12.5 },
      '6 stop-overs': { stopOvers: [EDEA, EDEA, EDEA, EDEA, EDEA, EDEA] },
      'a stop-over without a place': { stopOvers: [{ name: '', address: '', latitude: 3.8, longitude: 10.1 }] },
      'a point with more': { to: { ...DOUALA, region: 'Littoral' } },
      'another car\'s plate': { vehicle: { ...copyOf(car(CAR)), plateNumber: 'XX 999' } },
      'more seats in the copy': { vehicle: { ...copyOf(car(CAR)), seats: 9 }, totalSeats: 8 },
      'a copy with more': { vehicle: { ...copyOf(car(CAR)), vin: 'X' } },
      'someone else\'s car': { vehicleId: NEWBIE_CAR, vehicle: copyOf(storedCar(NEWBIE_CAR, { plateNumber: 'CE 777 XY' })) },
      'a missing car': { vehicleId: vid('zzzzzzzzzz') },
      '6 bags': { luggage: 6 },
      'bags with decimals': { luggage: 1.5 },
      'women only, not a woman': { womenOnly: true },
      'long notes': { notes: 'x'.repeat(501) },
      'no region': { regionId: '' },
      'a food section': { sectionId: SEC_FOOD },
      'a missing section': { sectionId: 'sec_none' },
    };
    for (const [what, extra] of Object.entries(bad)) {
      denied(await write(DRIVER, create(`carpool_rides/${rid('eeeeeeeeee')}`, ride(rid('eeeeeeeeee'), extra))), what);
    }
    for (const key of ['notes', 'vehicle', 'luggage', 'womenOnly', 'totalSeats']) {
      denied(await write(DRIVER, create(`carpool_rides/${rid('eeeeeeeeee')}`, without(ride(rid('eeeeeeeeee')), key))), `${key} missing`);
    }
    denied(await write(DRIVER, create('carpool_rides/cpr_x', ride('cpr_x'))), 'not a ride id');
    denied(await write(DRIVER, create(`carpool_rides/${rid('ffffffffff')}`, ride(rid('eeeeeeeeee')))), 'the id is the document\'s');
    allowed(await write(ROOT, create('carpool_rides/cpr_admin', storedRide('cpr_admin'))), 'the admin');
  });

  it('publish: women only by a woman; without approval where the section does not ask for it (Verify Publish)', async () => {
    await seed({ [`users/${DRIVER}`]: { ...driverDoc, gender: 'female' } });
    allowed(await write(DRIVER, create(`carpool_rides/${rid('aaaaaaaaaa')}`, ride(rid('aaaaaaaaaa'), { womenOnly: true }))), 'a woman');
    const newbieRide = ride(rid('bbbbbbbbbb'), { driverId: NEWBIE, vehicleId: NEWBIE_CAR, vehicle: copyOf(storedCar(NEWBIE_CAR, { plateNumber: 'CE 777 XY' })) });
    denied(await write(NEWBIE, create(`carpool_rides/${rid('bbbbbbbbbb')}`, newbieRide)), 'the section asks for approval when it says nothing');
    await seed({ [`sections/${SEC}`]: { id: SEC, name: 'Carpool', serviceTypeFlag: 'carpool-service', carpoolSettings: { freeCancelHours: 24, publishNeedsVerification: false } } });
    allowed(await write(NEWBIE, create(`carpool_rides/${rid('bbbbbbbbbb')}`, newbieRide)), 'Verify Publish off');
    denied(await write(MALLORY, create(`carpool_rides/${rid('cccccccccc')}`, ride(rid('cccccccccc'), { driverId: MALLORY }))), 'still with a car of one\'s own');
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
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { totalSeats: 4, updatedAt: SERVER_TIME })), 'the seats');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { womenOnly: true, updatedAt: SERVER_TIME })), 'women only');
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
    assert.equal(trips.docs.length, 7);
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

  // ---------------------------------------------------------------- catalogue

  it('Carpool\'s own vehicle catalogue (phase 6): read by signed-in users, written by the admin only', async () => {
    for (const col of ['carpool_vehicle_types', 'carpool_vehicle_brands', 'carpool_vehicle_models']) {
      allowed(await write(ROOT, create(`${col}/qa_x`, { name: 'X', active: true })), `${col}: the admin`);
      allowed(await as(DRIVER).get(`${col}/qa_x`), `${col}: a signed-in user`);
      allowed(await as(DRIVER).query(col, {}), `${col}: the list`);
      denied(await guest.get(`${col}/qa_x`), `${col}: signed out`);
      denied(await write(DRIVER, create(`${col}/qa_y`, { name: 'Y', active: true })), `${col}: a customer adds`);
      denied(await write(DRIVER, update(`${col}/qa_x`, { active: false })), `${col}: a customer changes`);
    }
  });

  // ---------------------------------------------------------------- cars

  it('the cars: written by their owner with the app\'s fields, read by the owner and the admin only', async () => {
    const id = vid('cccccccccc');
    allowed(await write(DRIVER, create(`carpool_vehicles/${id}`, car(id))), 'added');
    allowed(await write(DRIVER, create(`carpool_vehicles/${vid('dddddddddd')}`, car(vid('dddddddddd'), { vehicleTypeId: '', makeId: '', modelId: '', year: null, seats: 2, source: 'website' }))), 'typed make and model, no year, no type (none set by the admin yet, phase 6), 2 seats, from the website');
    allowed(await as(DRIVER).get(`carpool_vehicles/${id}`));
    assert.equal((await as(DRIVER).get(`carpool_vehicles/${vid('zzzzzzzzzz')}`)).status, 404, 'a missing car reads as missing');
    const mine = await as(DRIVER).query('carpool_vehicles', { where: [['userId', '==', DRIVER]] });
    allowed(mine, 'My cars');
    assert.equal(mine.docs.length, 3);
    denied(await as(ALICE).get(`carpool_vehicles/${id}`), 'a passenger');
    denied(await as(ALICE).query('carpool_vehicles', { where: [['userId', '==', DRIVER]] }), 'someone else\'s cars');
    allowed(await as(ROOT).get(`carpool_vehicles/${id}`), 'the admin');

    allowed(await write(DRIVER, update(`carpool_vehicles/${id}`, { color: 'Blue', photos: Array(3).fill('https://storage.test/a.jpg'), updatedAt: SERVER_TIME })), 'changed, 3 photos');
    const bad = {
      'for someone else': { userId: NEWBIE },
      'no make': { makeName: '' },
      'no model': { modelName: '' },
      'no plate': { plateNumber: '' },
      'a long plate': { plateNumber: 'X'.repeat(21) },
      'no colour': { color: '' },
      'a year in the past': { year: 1900 },
      '1 seat': { seats: 1 },
      '10 seats': { seats: 10 },
      'no photo (phase 6: 1 to 3)': { photos: [] },
      '4 photos': { photos: Array(4).fill('https://storage.test/a.jpg') },
      'a source other than the app or the website': { source: 'admin' },
      'a photo that is no link': { photos: ['carpool_vehicles/a.jpg'] },
      'more': { mileage: 120000 },
      'a client time': { updatedAt: new Date() },
    };
    for (const [what, extra] of Object.entries(bad)) {
      denied(await write(DRIVER, create(`carpool_vehicles/${vid('eeeeeeeeee')}`, car(vid('eeeeeeeeee'), extra))), what);
    }
    denied(await write(DRIVER, create('carpool_vehicles/cpv_x', car('cpv_x'))), 'not a car id');
    denied(await write(DRIVER, update(`carpool_vehicles/${id}`, { createdAt: new Date(), updatedAt: SERVER_TIME })), 'its creation time');
    denied(await write(DRIVER, update(`carpool_vehicles/${id}`, { userId: NEWBIE, updatedAt: SERVER_TIME })), 'given away');
    denied(await write(NEWBIE, update(`carpool_vehicles/${id}`, { color: 'Red', updatedAt: SERVER_TIME })), 'someone else\'s');
    denied(await write(NEWBIE, del(`carpool_vehicles/${id}`)), 'someone else\'s removed');
    allowed(await write(DRIVER, del(`carpool_vehicles/${id}`)), 'removed by its owner');
  });

  // ---------------------------------------------------------------- reviews

  const review = (bookingId, fromId, toId, extra = {}) => ({
    id: `${bookingId}_${fromId}`, rideId: 'cpr_done', bookingId, fromId, toId, rating: 4, comment: 'Smooth ride', regionId: REGION, createdAt: SERVER_TIME, ...extra,
  });
  const bump = (reviewId, rating = 4) => ({ carpoolReviewSum: inc(rating), carpoolReviewCount: inc(1), carpoolReviewLast: reviewId });
  const rate = (uid, bookingId, toId, { r = {}, b, rating = 4 } = {}) => write(uid,
    create(`carpool_reviews/${bookingId}_${uid}`, review(bookingId, uid, toId, { rating, ...r })),
    update(`users/${toId}`, b ?? bump(`${bookingId}_${uid}`, rating)));

  it('a review once the ride is completed, with the rating it adds in the same write; once per booking and person', async () => {
    denied(await rate(ALICE, 'cpb_acc', DRIVER, { r: { rideId: 'cpr_pub' } }), 'the ride is not completed');
    denied(await rate(MALLORY, 'cpb_done', DRIVER), 'not the passenger');
    denied(await rate(ALICE, 'cpb_done', NEWBIE), 'about someone else than the driver');
    denied(await rate(ALICE, 'cpb_done', DRIVER, { rating: 6 }), '6 stars');
    denied(await rate(ALICE, 'cpb_done', DRIVER, { rating: 0 }), 'no star');
    denied(await rate(ALICE, 'cpb_done', DRIVER, { r: { comment: 'x'.repeat(501) } }), 'a long comment');
    denied(await rate(ALICE, 'cpb_done', DRIVER, { r: { removed: false } }), 'a field more');
    denied(await rate(ALICE, 'cpb_done', DRIVER, { b: bump('cpb_done_alice', 5) }), 'a sum bigger than the stars');
    denied(await rate(ALICE, 'cpb_done', DRIVER, { b: { ...bump('cpb_done_alice'), carpoolReviewCount: inc(2) } }), 'counted twice');
    denied(await write(ALICE, create('carpool_reviews/cpb_done_alice', review('cpb_done', ALICE, DRIVER))), 'without the rating');
    denied(await write(ALICE, update(`users/${DRIVER}`, bump('cpb_done_alice'))), 'the rating without a review');
    denied(await write(ALICE, create('carpool_reviews/cpb_done_bob', review('cpb_done', BOB, DRIVER)), update(`users/${DRIVER}`, bump('cpb_done_bob'))), 'in another\'s name');

    allowed(await rate(ALICE, 'cpb_done', DRIVER), 'the passenger rates the driver');
    const d = await read(`users/${DRIVER}`);
    assert.deepEqual([d.carpoolReviewSum, d.carpoolReviewCount, d.carpoolReviewLast], [13, 3, 'cpb_done_alice']);
    denied(await rate(ALICE, 'cpb_done', DRIVER), 'twice');
    denied(await write(ALICE, update(`users/${DRIVER}`, bump('cpb_done_alice'))), 'the same review counted again');
    allowed(await rate(DRIVER, 'cpb_done', ALICE, { rating: 5 }), 'the driver rates the passenger');
    allowed(await rate(BOB, 'cpb_closed', DRIVER, { rating: 2 }), 'a completed booking');
    assert.equal((await read(`users/${DRIVER}`)).carpoolReviewSum, 15);

    allowed(await as(ALICE).get('carpool_reviews/cpb_done_alice'), 'its writer');
    allowed(await as(DRIVER).get('carpool_reviews/cpb_done_alice'), 'the person rated');
    denied(await as(BOB).get('carpool_reviews/cpb_done_alice'), 'someone else');
    assert.equal((await as(BOB).get('carpool_reviews/cpb_acc_bob')).status, 404, 'a missing review reads as missing');
    allowed(await as(DRIVER).query('carpool_reviews', { where: [['toId', '==', DRIVER]] }), 'the reviews about me');
    denied(await as(BOB).query('carpool_reviews', { where: [['toId', '==', DRIVER]] }), 'the reviews about someone else');
    denied(await write(ALICE, update('carpool_reviews/cpb_done_alice', { rating: 5 })), 'changed');
    denied(await write(DRIVER, del('carpool_reviews/cpb_done_alice')), 'removed by the person rated');
    allowed(await write(ROOT, update('carpool_reviews/cpb_done_alice', { removed: true })), 'the admin hides it');
  });

  it('the rating is never set by hand: not on one\'s own account, nor at sign-up, nor by a manager', async () => {
    denied(await write(DRIVER, update(`users/${DRIVER}`, { carpoolReviewSum: 50 })), 'one\'s own sum');
    denied(await write(DRIVER, update(`users/${DRIVER}`, { carpoolReviewCount: 0, carpoolReviewSum: 0 })), 'one\'s own reset');
    denied(await write(ALICE, update(`users/${DRIVER}`, { carpoolReviewCount: 99 })), 'someone else\'s count');
    denied(await write('cp_new', create('users/cp_new', { id: 'cp_new', role: 'customer', active: true, firstName: 'New', wallet_amount: 0, carpoolReviewSum: 50, carpoolReviewCount: 10 })), 'at sign-up');
    allowed(await write(DRIVER, update(`users/${DRIVER}`, { firstName: 'Paul N.' })), 'an ordinary save keeps them');
    allowed(await write(ROOT, update(`users/${DRIVER}`, { carpoolReviewSum: 0, carpoolReviewCount: 0 })), 'the admin');
  });

  // ---------------------------------------------------------------- profile

  it('the carpool profile is the account\'s own: the bio, the preference codes, the gender', async () => {
    const profile = { carpoolBio: 'I drive to Douala every Friday.', carpoolPreferences: { chattiness: 'quiet', music: 'playlist', pets: 'no', smoking: 'breaks_ok' }, gender: 'female' };
    allowed(await write(ALICE, update(`users/${ALICE}`, profile)));
    allowed(await write(ALICE, update(`users/${ALICE}`, { carpoolPreferences: { music: 'silence' }, carpoolBio: '' })), 'fewer preferences, no bio');
    const bad = {
      'a long bio': { carpoolBio: 'x'.repeat(501) },
      'a bio that is no text': { carpoolBio: 5 },
      'an unknown code': { carpoolPreferences: { music: 'loud' } },
      'an unknown preference': { carpoolPreferences: { food: 'yes' } },
      'preferences that are no map': { carpoolPreferences: 'quiet' },
      'another gender code': { gender: 'F' },
    };
    for (const [what, extra] of Object.entries(bad)) denied(await write(BOB, update(`users/${BOB}`, extra)), what);
    for (const [what, extra] of Object.entries({ 'the gender': { gender: 'male' }, 'the bio': { carpoolBio: 'Rude' }, 'the preferences': { carpoolPreferences: { smoking: 'fine' } } })) {
      denied(await write(DRIVER, update(`users/${ALICE}`, extra)), `someone else's: ${what}`);
    }
    allowed(await write(DRIVER, update(`users/${ALICE}`, { reviewsCount: 3 })), 'other keys as before');
    const a = await read(`users/${ALICE}`);
    assert.equal(a.gender, 'female');
  });

  // ---------------------------------------------------------------- parcels (phases 3 and 5)

  const parcelsOn = { freeCancelHours: 24, parcel: { enabled: true, commissionType: 'percentage', commission: 10 } };
  const sectionWith = (settings, extra = {}) => ({ id: SEC, name: 'Carpool', serviceTypeFlag: 'carpool-service', regionIds: [REGION], carpoolSettings: settings, ...extra });
  // The admin's item types (spec 2.1): per kg (Documents, at most 2 kg), per
  // item (Electronics), per bag of 23 kg (Suitcase, no limit in this
  // region), one not published, one without limits at all.
  const itemTypes = {
    'carpool_item_types/cpit_docs': { id: 'cpit_docs', title: 'Documents', icon: 'fa-file-text', unit: 'kg', bagKg: null, maxWeightKg: 2, publish: true, order: 1, priceLimits: { [REGION]: { min: 400, max: 2000 } } },
    'carpool_item_types/cpit_tech': { id: 'cpit_tech', title: 'Electronics', icon: 'fa-mobile', unit: 'item', bagKg: null, maxWeightKg: null, publish: true, order: 2, priceLimits: { [REGION]: { min: 1000, max: 10000 } } },
    'carpool_item_types/cpit_bag': { id: 'cpit_bag', title: 'Suitcase', icon: 'fa-suitcase', unit: 'bag', bagKg: 23, maxWeightKg: null, publish: true, order: 3, priceLimits: { [REGION]: null } },
    'carpool_item_types/cpit_off': { id: 'cpit_off', title: 'Plants', icon: 'fa-leaf', unit: 'item', bagKg: null, maxWeightKg: null, publish: false, order: 4, priceLimits: {} },
    'carpool_item_types/cpit_free': { id: 'cpit_free', title: 'Gifts', icon: 'fa-gift', unit: 'item', bagKg: null, maxWeightKg: null, publish: true, order: 5 },
  };
  const lines = (n) => Array.from({ length: n }, (_, k) => ({ categoryId: `cpit_${k}`, price: 1000 + k, quantity: k + 1 }));
  const OFFERS = [{ categoryId: 'cpit_docs', price: 1000, quantity: 10 }, { categoryId: 'cpit_tech', price: 5000, quantity: 3 }];
  // What the website's server writes for a parcel booked on a ride (spec 2.4).
  const parcel = (id, extra = {}) => booking(id, {
    kind: 'parcel', seats: null, seatPrice: null, categoryId: 'cpit_docs', categoryTitle: 'Documents', unit: 'kg', bagKg: null, quantity: 1.5,
    unitPrice: 1000, weightKg: 1.5, subTotal: 1500, total: 1500, commission: 150, contents: 'Two books', receiver: { name: 'Joseph', phone: '+237 690000000' },
    deliveryCodeEntered: '', deliveryCodeAttempts: 0, deliveryCodeLocked: false,
    ...extra,
  });
  const code = (c) => ({ deliveryCodeEntered: c, updatedAt: SERVER_TIME });

  it('item types: read by everyone, signed out too; written by the admin only', async () => {
    await seed(itemTypes);
    allowed(await guest.get('carpool_item_types/cpit_docs'), 'signed out (the website\'s lists)');
    allowed(await guest.query('carpool_item_types', {}), 'listed signed out');
    allowed(await as(ALICE).query('carpool_item_types', { where: [['publish', '==', true]] }));
    denied(await write(ALICE, create('carpool_item_types/cpit_new', { id: 'cpit_new', title: 'Food', icon: 'fa-cutlery', unit: 'kg', publish: true, order: 9 })), 'a customer creates one');
    denied(await write(DRIVER, update('carpool_item_types/cpit_docs', { priceLimits: { [REGION]: { min: 0, max: 99999 } } })), 'a traveller widens the limits');
    denied(await write(ALICE, del('carpool_item_types/cpit_off')), 'deleted');
    allowed(await write(ROOT, update('carpool_item_types/cpit_off', { publish: true })), 'the admin');
  });

  it('parcels: item type lines offered when publishing where the section takes parcels, its price checked; never parcelBooked, bookedKg nor parcelSpace', async () => {
    denied(await write(DRIVER, create(`carpool_rides/${rid('pppppppppp')}`, ride(rid('pppppppppp'), { parcelOffers: OFFERS }))), 'parcels off in the section');
    await seed({ [`sections/${SEC}`]: sectionWith(parcelsOn) });
    allowed(await write(DRIVER, create(`carpool_rides/${rid('pppppppppp')}`, ride(rid('pppppppppp'), { parcelOffers: OFFERS }))));
    allowed(await write(DRIVER, create(`carpool_rides/${rid('oooooooooo')}`, ride(rid('oooooooooo')))), 'without parcels, as before');
    allowed(await write(DRIVER, create(`carpool_rides/${rid('nnnnnnnnnn')}`, ride(rid('nnnnnnnnnn'), { parcelOffers: [{ categoryId: 'cpit_docs', price: 0, quantity: 2.5 }] }))), 'free, 2.5 kg');
    allowed(await write(DRIVER, create(`carpool_rides/${rid('mmmmmmmmmm')}`, ride(rid('mmmmmmmmmm'), { parcelOffers: [{ categoryId: '', price: 1000, quantity: 0, booked: 1 }] }))), 'no item type, no quantity, another key: only the price is checked (the budget)');
    // The most stop-overs and lines, women only by a woman (the most
    // expressions a ride evaluates): within the 1000-expression budget.
    const five = [EDEA, EDEA, EDEA, EDEA, EDEA];
    for (const n of [1, 5, 6, 9, 10]) {
      const id = rid(`qqqqqqqq${String(n).padStart(2, '0')}`);
      allowed(await write(DRIVER, create(`carpool_rides/${id}`, ride(id, { stopOvers: five, prices: [1000, 1000, 1000, 1000, 1000, 1000], parcelOffers: lines(n) }))), `5 stop-overs and ${n} line(s)`);
    }
    await seed({ [`users/${DRIVER}`]: { ...driverDoc, gender: 'female' } });
    allowed(await write(DRIVER, create(`carpool_rides/${rid('wwwwwwwwww')}`, ride(rid('wwwwwwwwww'), { stopOvers: five, prices: [1000, 1000, 1000, 1000, 1000, 1000], womenOnly: true, parcelOffers: lines(10) }))), '5 stop-overs, 10 lines, women only');
    const bad = {
      'parcelBooked (the server\'s)': { parcelOffers: OFFERS, parcelBooked: { cpit_docs: 0 } },
      'bookedKg (the server\'s)': { parcelOffers: OFFERS, bookedKg: 0 },
      'parcelSpace (phase 3, no longer written)': { parcelSpace: { maxKg: 30, pricePerKg: 1000 } },
      'no line': { parcelOffers: [] },
      '11 lines': { parcelOffers: lines(11) },
      'no list': { parcelOffers: OFFERS[0] },
      'a line that is no map': { parcelOffers: ['cpit_docs'] },
      'a price missing': { parcelOffers: [{ categoryId: 'cpit_docs', quantity: 2 }] },
      'a negative price': { parcelOffers: [{ categoryId: 'cpit_docs', price: -1, quantity: 2 }] },
      'a price that is no number': { parcelOffers: [{ categoryId: 'cpit_docs', price: '1000', quantity: 2 }] },
      'a bad second price': { parcelOffers: [OFFERS[0], { categoryId: 'cpit_tech', price: -5, quantity: 1 }] },
      'a bad sixth price': { parcelOffers: [...lines(5), { categoryId: 'cpit_5', price: -1, quantity: 1 }] },
      'a bad tenth price': { parcelOffers: [...lines(9), { categoryId: 'cpit_9', price: -1, quantity: 1 }] },
    };
    let n = 0;
    for (const [what, extra] of Object.entries(bad)) {
      const id = rid(`r${String(n++).padStart(9, '0')}`);
      denied(await write(DRIVER, create(`carpool_rides/${id}`, ride(id, extra))), what);
    }
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { parcelOffers: OFFERS, updatedAt: SERVER_TIME })), 'not added to a published ride');
    denied(await write(DRIVER, update('carpool_rides/cpr_pub', { parcelBooked: { cpit_docs: 0 }, updatedAt: SERVER_TIME })), 'never parcelBooked');
    const r = await read(`carpool_rides/${rid('pppppppppp')}`);
    assert.deepEqual(r.parcelOffers, OFFERS);
  });

  it('parcels: the traveller answers, then types the 6-digit code once per check, never locked; the sender cancels as for seats', async () => {
    await seed({
      'carpool_bookings/cpb_p_req': parcel('cpb_p_req'),
      'carpool_bookings/cpb_p_req2': parcel('cpb_p_req2'),
      'carpool_bookings/cpb_p_acc': parcel('cpb_p_acc', { status: 'accepted' }),
      'carpool_bookings/cpb_p_checking': parcel('cpb_p_checking', { status: 'accepted', deliveryCodeEntered: '111111' }),
      'carpool_bookings/cpb_p_locked': parcel('cpb_p_locked', { status: 'accepted', deliveryCodeAttempts: 5, deliveryCodeLocked: true }),
      'carpool_bookings/cpb_p_cancel': parcel('cpb_p_cancel', { status: 'accepted' }),
      // Phase 5: a parcel from an accepted offer starts accepted, on the request's places.
      'carpool_bookings/cpb_p_offer': parcel('cpb_p_offer', {
        status: 'accepted', requestId: qid('reqopenaaa'), offerId: oid('pendingaaa'), pickupIndex: null, dropoffIndex: null,
        categoryId: 'cpit_tech', categoryTitle: 'Electronics', unit: 'item', quantity: 2, unitPrice: 4500, weightKg: null, subTotal: 9000, total: 9000, commission: 900,
      }),
    });
    denied(await write(DRIVER, update('carpool_bookings/cpb_p_req', code('482913'))), 'not accepted yet');
    allowed(await write(DRIVER, update('carpool_bookings/cpb_p_req', accept)), 'accept');
    allowed(await write(DRIVER, update('carpool_bookings/cpb_p_req2', refuse)), 'refuse');
    denied(await write(DRIVER, update('carpool_bookings/cpb_p_req2', code('482913'))), 'refused');
    for (const [what, c] of Object.entries({ '5 digits': '48291', '7 digits': '4829133', 'a letter': '48291a', 'a number': 482913, 'empty': '' })) {
      denied(await write(DRIVER, update('carpool_bookings/cpb_p_acc', code(c))), what);
    }
    denied(await write(ALICE, update('carpool_bookings/cpb_p_acc', code('482913'))), 'the sender never types it');
    denied(await write(MALLORY, update('carpool_bookings/cpb_p_acc', code('482913'))), 'a stranger');
    denied(await write(DRIVER, update('carpool_bookings/cpb_p_acc', { ...code('482913'), status: 'delivered' })), 'never delivered by the app');
    allowed(await write(DRIVER, update('carpool_bookings/cpb_p_acc', code('482913'))));
    allowed(await write(DRIVER, update('carpool_bookings/cpb_p_offer', code('135790'))), 'a parcel from an offer, accepted from the start');
    denied(await write(DRIVER, update('carpool_bookings/cpb_p_checking', code('222222'))), 'being checked');
    denied(await write(DRIVER, update('carpool_bookings/cpb_p_locked', code('222222'))), 'locked after 5 wrong codes');
    denied(await write(DRIVER, update('carpool_bookings/cpb_acc', code('482913'))), 'a seat booking');
    const servers = {
      'delivered': { status: 'delivered', deliveredBy: 'code', deliveredAt: SERVER_TIME },
      'the attempts': { deliveryCodeAttempts: 0 },
      'unlocked': { deliveryCodeLocked: false },
      'the quantity': { quantity: 1 },
      'the unit price': { unitPrice: 1 },
      'the weight': { weightKg: 1 },
      'the payment': { paymentStatus: 'settled' },
      'the total': { total: 1 },
      'the code cleared': { deliveryCodeEntered: '' },
    };
    for (const [what, extra] of Object.entries(servers)) {
      denied(await write(DRIVER, update('carpool_bookings/cpb_p_checking', { ...extra, updatedAt: SERVER_TIME })), `the traveller: ${what}`);
      denied(await write(ALICE, update('carpool_bookings/cpb_p_checking', { ...extra, updatedAt: SERVER_TIME })), `the sender: ${what}`);
    }
    allowed(await write(ALICE, update('carpool_bookings/cpb_p_cancel', passengerCancel)), 'the sender cancels as for seats');
    allowed(await write(ROOT, update('carpool_bookings/cpb_p_locked', { status: 'delivered', deliveredBy: 'admin', deliveredAt: SERVER_TIME, updatedAt: SERVER_TIME })), 'the admin marks it delivered');
    assert.equal((await read('carpool_bookings/cpb_p_acc')).deliveryCodeEntered, '482913');
  });

  it('parcels: the delivery code is read by its sender alone, never listed; the server writes it', async () => {
    await seed({ 'carpool_parcel_codes/cpb_p': { code: '482913', bookingId: 'cpb_p', senderId: ALICE, rideId: 'cpr_pub', createdAt: new Date() } });
    const mine = await as(ALICE).get('carpool_parcel_codes/cpb_p');
    allowed(mine, 'the sender');
    assert.equal(mine.data.code, '482913');
    denied(await as(DRIVER).get('carpool_parcel_codes/cpb_p'), 'never the traveller');
    denied(await as(MALLORY).get('carpool_parcel_codes/cpb_p'), 'a stranger');
    denied(await guest.get('carpool_parcel_codes/cpb_p'), 'signed out');
    assert.equal((await as(ALICE).get('carpool_parcel_codes/cpb_none')).status, 404, 'a missing code reads as missing');
    denied(await as(ALICE).query('carpool_parcel_codes', { where: [['senderId', '==', ALICE]] }), 'never listed');
    denied(await write(ALICE, create('carpool_parcel_codes/cpb_x', { code: '000000', bookingId: 'cpb_x', senderId: ALICE })), 'the server makes it');
    denied(await write(ALICE, update('carpool_parcel_codes/cpb_p', { code: '000000' })), 'the sender changes it');
    denied(await write(DRIVER, update('carpool_parcel_codes/cpb_p', { code: '000000' })), 'the traveller changes it');
    denied(await write(ALICE, del('carpool_parcel_codes/cpb_p')), 'deleted');
    allowed(await as(ROOT).get('carpool_parcel_codes/cpb_p'), 'the admin');
  });

  // ---------------------------------------------------------------- shipping requests and offers (phase 5)

  const qid = (tail) => `cpr_1765000000001_${tail}`;
  const oid = (tail) => `cpo_1765000000001_${tail}`;
  // What the Customer app writes when posting a request (spec 2.5, 3.4.2).
  const req = (id, extra = {}) => ({
    id, senderId: ALICE, sectionId: SEC, regionId: REGION, currency: 'XAF', from: YAOUNDE, to: DOUALA,
    dateFrom: later(-hour), dateTo: later(5 * day), categoryId: 'cpit_tech', categoryTitle: 'Electronics', categoryIcon: 'fa-mobile',
    unit: 'item', bagKg: null, quantity: 2, contents: 'Two phones\nin their boxes', receiver: { name: 'Joseph Mvondo', phone: '+237 650112233' },
    budget: 9000, status: 'open', source: 'app', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    ...extra,
  });
  const storedReq = (id, extra = {}) => ({ ...req(id), createdAt: new Date(), updatedAt: new Date(), ...extra });
  // What the Customer app writes when making an offer (spec 2.6, 3.4.3).
  const offer = (id, extra = {}) => ({
    id, requestId: qid('reqopenaaa'), travellerId: DRIVER, rideId: 'cpr_pub', price: 9000, currency: 'XAF', note: 'I leave from Mvan at 8',
    status: 'pending', source: 'app', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    ...extra,
  });
  const storedOffer = (id, extra = {}) => ({ ...offer(id), createdAt: new Date(), updatedAt: new Date(), ...extra });
  const marketplace = () => seed({
    [`sections/${SEC}`]: sectionWith(parcelsOn),
    ...itemTypes,
    [`carpool_parcel_requests/${qid('reqopenaaa')}`]: storedReq(qid('reqopenaaa')),
    [`carpool_parcel_requests/${qid('reqexpired')}`]: storedReq(qid('reqexpired'), { dateFrom: later(-3 * day), dateTo: later(-hour) }),
    [`carpool_parcel_requests/${qid('reqclosedd')}`]: storedReq(qid('reqclosedd'), { status: 'cancelled', cancelledBy: 'sender' }),
    [`carpool_parcel_requests/${qid('reqacceptd')}`]: storedReq(qid('reqacceptd'), { status: 'accepted', acceptedOfferId: oid('acceptedxx'), bookingId: 'cpb_p_offer' }),
    [`carpool_parcel_requests/${qid('reqdriverr')}`]: storedReq(qid('reqdriverr'), { senderId: DRIVER }),
    [`carpool_parcel_requests/${qid('reqkgdocsx')}`]: storedReq(qid('reqkgdocsx'), { senderId: BOB, categoryId: 'cpit_docs', categoryTitle: 'Documents', categoryIcon: 'fa-file-text', unit: 'kg', quantity: 1.5, budget: null }),
    [`carpool_parcel_requests/${qid('reqbagsxxx')}`]: storedReq(qid('reqbagsxxx'), { senderId: BOB, categoryId: 'cpit_bag', categoryTitle: 'Suitcase', categoryIcon: 'fa-suitcase', unit: 'bag', bagKg: 23, quantity: 2 }),
    [`carpool_parcel_requests/${qid('reqgiftsxx')}`]: storedReq(qid('reqgiftsxx'), { senderId: BOB, categoryId: 'cpit_free', categoryTitle: 'Gifts', categoryIcon: 'fa-gift' }),
    // Its item type deleted by the admin since (the title kept).
    [`carpool_parcel_requests/${qid('reqgoneyyy')}`]: storedReq(qid('reqgoneyyy'), { senderId: BOB, categoryId: 'cpit_gone', categoryTitle: 'Shoes', categoryIcon: 'fa-shopping-bag' }),
    [`carpool_parcel_offers/${oid('pendingaaa')}`]: storedOffer(oid('pendingaaa')),
    [`carpool_parcel_offers/${oid('websitexxx')}`]: storedOffer(oid('websitexxx'), { travellerId: NEWBIE, rideId: 'cpr_other', price: 8000, source: 'website' }),
    [`carpool_parcel_offers/${oid('acceptedxx')}`]: storedOffer(oid('acceptedxx'), { requestId: qid('reqacceptd'), status: 'accepted', bookingId: 'cpb_p_offer' }),
  });

  it('shipping requests: posted by a customer with the app\'s fields, in a section taking parcels and one of its regions', async () => {
    await marketplace();
    allowed(await write(ALICE, create(`carpool_parcel_requests/${qid('newaaaaaaa')}`, req(qid('newaaaaaaa')))));
    allowed(await write(BOB, create(`carpool_parcel_requests/${qid('newkgaaaaa')}`, req(qid('newkgaaaaa'), {
      senderId: BOB, categoryId: 'cpit_docs', categoryTitle: 'Documents', categoryIcon: 'fa-file-text', unit: 'kg', quantity: 1.5, budget: null,
    }))), 'per kg, 1.5 kg, no budget');
    allowed(await write(BOB, create(`carpool_parcel_requests/${qid('newbagaaaa')}`, req(qid('newbagaaaa'), {
      senderId: BOB, categoryId: 'cpit_bag', categoryTitle: 'Suitcase', categoryIcon: 'fa-suitcase', unit: 'bag', bagKg: 23, quantity: 1,
    }))), 'per bag of 23 kg');
    allowed(await write(BOB, create(`carpool_parcel_requests/${qid('newonedayy')}`, req(qid('newonedayy'), { senderId: BOB, dateFrom: later(2 * day), dateTo: later(2 * day) }))), 'a one-day window');
    const bad = {
      'someone else\'s': { senderId: BOB },
      'accepted': { status: 'accepted' },
      'from the website': { source: 'website' },
      'acceptedOfferId (the server\'s)': { acceptedOfferId: oid('pendingaaa') },
      'bookingId (the server\'s)': { bookingId: 'cpb_x' },
      'another key': { regionName: 'Yaounde' },
      'the window ends before it starts': { dateFrom: later(3 * day), dateTo: later(2 * day) },
      'the window is over': { dateFrom: later(-3 * day), dateTo: later(-hour) },
      'a date that is no timestamp': { dateTo: '2026-12-31' },
      'an item type not published': { categoryId: 'cpit_off', categoryTitle: 'Plants', categoryIcon: 'fa-leaf' },
      'a missing item type': { categoryId: 'cpit_none' },
      'another unit than the type\'s': { unit: 'kg' },
      'an unknown unit': { unit: 'box' },
      'no quantity': { quantity: 0 },
      'no contents': { contents: '' },
      'long contents': { contents: 'x'.repeat(501) },
      'no receiver name': { receiver: { name: '', phone: '+237 650112233' } },
      'a phone without its code': { receiver: { name: 'Joseph', phone: '650112233' } },
      'a phone without the space': { receiver: { name: 'Joseph', phone: '+237650112233' } },
      'a short phone': { receiver: { name: 'Joseph', phone: '+237 1234' } },
      'letters in the phone': { receiver: { name: 'Joseph', phone: '+237 65011a233' } },
      'another key in the receiver': { receiver: { name: 'Joseph', phone: '+237 650112233', email: 'j@x.test' } },
      'a budget of 0': { budget: 0 },
      'another region than the section\'s': { regionId: 'reg_india' },
      'a long currency': { currency: 'XAFXAF' },
      'a point without a name': { from: { ...YAOUNDE, name: '' } },
      'not the server\'s time': { createdAt: new Date() },
      'a food section': { sectionId: SEC_FOOD },
    };
    let n = 0;
    for (const [what, extra] of Object.entries(bad)) {
      const id = qid(`bad${String(n++).padStart(7, '0')}`);
      denied(await write(ALICE, create(`carpool_parcel_requests/${id}`, req(id, extra))), what);
    }
    for (const key of ['budget', 'bagKg', 'categoryIcon', 'source', 'receiver', 'dateFrom']) {
      const id = qid(`miss${key.toLowerCase().slice(0, 6).padEnd(6, 'x')}`);
      denied(await write(ALICE, create(`carpool_parcel_requests/${id}`, without(req(id), key))), `${key} missing`);
    }
    denied(await write(ALICE, create(`carpool_parcel_requests/${qid('otherbbbbb')}`, req(qid('notthesame')))), 'an id that is not the document\'s');
    denied(await write(ALICE, create('carpool_parcel_requests/req_1', req('req_1'))), 'another id format');
    denied(await guest.commit(rawBatchOf([create(`carpool_parcel_requests/${qid('guestaaaaa')}`, req(qid('guestaaaaa')))])), 'signed out');
    await seed({ [`sections/${SEC}`]: sectionWith({ freeCancelHours: 24, parcel: { enabled: false } }) });
    denied(await write(ALICE, create(`carpool_parcel_requests/${qid('offaaaaaaa')}`, req(qid('offaaaaaaa')))), 'parcels off in the section');
  });

  it('shipping requests: read by signed-in users; the sender closes their own open one; accepted is the server\'s', async () => {
    await marketplace();
    denied(await guest.get(`carpool_parcel_requests/${qid('reqopenaaa')}`), 'signed out');
    allowed(await as(BOB).get(`carpool_parcel_requests/${qid('reqopenaaa')}`), 'someone else\'s, to make an offer');
    const open = await as(DRIVER).query('carpool_parcel_requests', { where: [['sectionId', '==', SEC], ['regionId', '==', REGION], ['status', '==', 'open']] });
    allowed(open, 'the Shipping requests list');
    assert.equal(open.docs.length, 7);
    allowed(await as(ALICE).query('carpool_parcel_requests', { where: [['senderId', '==', ALICE]] }), 'My shipping requests');
    const close = { status: 'cancelled', cancelledBy: 'sender', updatedAt: SERVER_TIME };
    denied(await write(BOB, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, close)), 'someone else\'s');
    denied(await write(ALICE, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, { ...close, cancelledBy: 'admin' })), 'as the admin');
    denied(await write(ALICE, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, { ...close, cancelReason: 'No longer needed' })), 'with the admin\'s reason');
    denied(await write(ALICE, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, { status: 'accepted', acceptedOfferId: oid('pendingaaa'), bookingId: 'cpb_x', updatedAt: SERVER_TIME })), 'accepted by the sender');
    denied(await write(DRIVER, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, { status: 'accepted', updatedAt: SERVER_TIME })), 'accepted by a traveller');
    denied(await write(ALICE, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, { budget: 20000, updatedAt: SERVER_TIME })), 'the budget changed');
    allowed(await write(ALICE, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, close)), 'the sender closes it');
    denied(await write(ALICE, update(`carpool_parcel_requests/${qid('reqopenaaa')}`, { status: 'open', updatedAt: SERVER_TIME })), 'reopened');
    denied(await write(ALICE, update(`carpool_parcel_requests/${qid('reqacceptd')}`, close)), 'closed once accepted');
    denied(await write(ALICE, del(`carpool_parcel_requests/${qid('reqexpired')}`)), 'deleted');
    allowed(await write(ROOT, update(`carpool_parcel_requests/${qid('reqexpired')}`, { status: 'cancelled', cancelledBy: 'admin', cancelReason: 'Abusive', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME })), 'the admin closes one with a reason');
    const r = await read(`carpool_parcel_requests/${qid('reqopenaaa')}`);
    assert.equal(r.status, 'cancelled');
    assert.equal(r.cancelledBy, 'sender');
  });

  it('offers: by an approved traveller on someone else\'s open request, on one of their published future rides, priced within the item type\'s limits', async () => {
    await marketplace();
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('newaaaaaaa')}`, offer(oid('newaaaaaaa')))), '9 000 for 2 items: 4 500 each');
    // Electronics: 1 000 to 10 000 per item, so 2 000 to 20 000 for 2.
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('min2000aaa')}`, offer(oid('min2000aaa'), { price: 2000 }))), 'the minimum');
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('max2000aaa')}`, offer(oid('max2000aaa'), { price: 20000, note: '' }))), 'the maximum, no note');
    // Documents: 400 to 2 000 per kg, so 600 to 3 000 for 1.5 kg.
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('kgaaaaaaaa')}`, offer(oid('kgaaaaaaaa'), { requestId: qid('reqkgdocsx'), price: 600 }))), 'per kg: 600 for 1.5 kg');
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('kgbbbbbbbb')}`, offer(oid('kgbbbbbbbb'), { requestId: qid('reqkgdocsx'), price: 3000 }))), 'per kg: 3 000 for 1.5 kg');
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('bagaaaaaaa')}`, offer(oid('bagaaaaaaa'), { requestId: qid('reqbagsxxx'), price: 1 }))), 'no limit in this region (null)');
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('giftaaaaaa')}`, offer(oid('giftaaaaaa'), { requestId: qid('reqgiftsxx'), price: 99999 }))), 'an item type without limits');
    allowed(await write(DRIVER, create(`carpool_parcel_offers/${oid('goneaaaaaa')}`, offer(oid('goneaaaaaa'), { requestId: qid('reqgoneyyy'), price: 50 }))), 'an item type deleted since: no limit');
    const bad = {
      '22 000 for 2 items (11 000 each)': { price: 22000 },
      '1 000 for 2 items (500 each)': { price: 1000 },
      'per kg: 599 for 1.5 kg': { requestId: qid('reqkgdocsx'), price: 599 },
      'per kg: 3 001 for 1.5 kg': { requestId: qid('reqkgdocsx'), price: 3001 },
      'a request whose window is over': { requestId: qid('reqexpired') },
      'a closed request': { requestId: qid('reqclosedd') },
      'an accepted request': { requestId: qid('reqacceptd') },
      'one\'s own request': { requestId: qid('reqdriverr') },
      'a missing request': { requestId: qid('reqnoneeee') },
      'someone else\'s ride': { rideId: 'cpr_other' },
      'a ride under way': { rideId: 'cpr_ongoing' },
      'a ride that has left': { rideId: 'cpr_left' },
      'a cancelled ride': { rideId: 'cpr_off' },
      'another currency': { currency: 'EUR' },
      'no price': { price: 0 },
      'a price that is no number': { price: '9000' },
      'accepted': { status: 'accepted' },
      'from the website': { source: 'website' },
      'bookingId (the server\'s)': { bookingId: 'cpb_x' },
      'a long note': { note: 'x'.repeat(301) },
      'someone else as the traveller': { travellerId: BOB },
      'not the server\'s time': { createdAt: new Date() },
    };
    let n = 0;
    for (const [what, extra] of Object.entries(bad)) {
      const id = oid(`bad${String(n++).padStart(7, '0')}`);
      denied(await write(DRIVER, create(`carpool_parcel_offers/${id}`, offer(id, extra))), what);
    }
    denied(await write(NEWBIE, create(`carpool_parcel_offers/${oid('newbieaaaa')}`, offer(oid('newbieaaaa'), { travellerId: NEWBIE, rideId: 'cpr_other' }))), 'a traveller the admin has not approved');
    denied(await write(DRIVER, create(`carpool_parcel_offers/${oid('otherbbbbb')}`, offer(oid('notthesame')))), 'an id that is not the document\'s');
    // A ride in another section than the request's.
    await seed({ 'carpool_rides/cpr_elsewhere': storedRide('cpr_elsewhere', { sectionId: 'sec_cp2' }), 'sections/sec_cp2': sectionWith(parcelsOn, { id: 'sec_cp2' }) });
    denied(await write(DRIVER, create(`carpool_parcel_offers/${oid('elsewhereq')}`, offer(oid('elsewhereq'), { rideId: 'cpr_elsewhere' }))), 'a ride of another section');
    // Without Verify Publish, an unapproved traveller may offer.
    await seed({ [`sections/${SEC}`]: sectionWith({ ...parcelsOn, publishNeedsVerification: false }) });
    allowed(await write(NEWBIE, create(`carpool_parcel_offers/${oid('newbiebbbb')}`, offer(oid('newbiebbbb'), { travellerId: NEWBIE, rideId: 'cpr_other' }))), 'Verify Publish off');
  });

  it('offers: read by their traveller and the request\'s sender; withdrawn by the traveller, also in the batch making a new one; accepted and declined are the server\'s', async () => {
    await marketplace();
    allowed(await as(DRIVER).get(`carpool_parcel_offers/${oid('pendingaaa')}`), 'its traveller');
    allowed(await as(ALICE).get(`carpool_parcel_offers/${oid('pendingaaa')}`), 'the request\'s sender');
    denied(await as(BOB).get(`carpool_parcel_offers/${oid('pendingaaa')}`), 'another customer');
    denied(await as(NEWBIE).get(`carpool_parcel_offers/${oid('pendingaaa')}`), 'another traveller on the same request');
    denied(await guest.get(`carpool_parcel_offers/${oid('pendingaaa')}`), 'signed out');
    const theirs = await as(ALICE).query('carpool_parcel_offers', { where: [['requestId', '==', qid('reqopenaaa')]] });
    allowed(theirs, 'the sender lists the offers on their request');
    assert.deepEqual(theirs.docs.map((d) => d.id).sort(), [oid('pendingaaa'), oid('websitexxx')]);
    denied(await as(BOB).query('carpool_parcel_offers', { where: [['requestId', '==', qid('reqopenaaa')]] }), 'someone else\'s request');
    denied(await as(DRIVER).query('carpool_parcel_offers', { where: [['requestId', '==', qid('reqopenaaa')]] }), 'a traveller lists the other offers');
    const mine = await as(DRIVER).query('carpool_parcel_offers', { where: [['travellerId', '==', DRIVER]] });
    allowed(mine, 'a traveller\'s own offers');
    assert.equal(mine.docs.length, 2);
    allowed(await as(DRIVER).query('carpool_parcel_offers', { where: [['requestId', '==', qid('reqopenaaa')], ['travellerId', '==', DRIVER]] }), 'their offer on one request');
    // One pending offer per traveller and request: the older one withdrawn in the same batch.
    const withdraw = { status: 'withdrawn', updatedAt: SERVER_TIME };
    allowed(await write(DRIVER, update(`carpool_parcel_offers/${oid('pendingaaa')}`, withdraw), create(`carpool_parcel_offers/${oid('secondaaaa')}`, offer(oid('secondaaaa'), { price: 8500 }))), 'withdraw and make a new one');
    assert.equal((await read(`carpool_parcel_offers/${oid('pendingaaa')}`)).status, 'withdrawn');
    allowed(await write(DRIVER, update(`carpool_parcel_offers/${oid('secondaaaa')}`, withdraw)), 'withdraw');
    denied(await write(DRIVER, update(`carpool_parcel_offers/${oid('secondaaaa')}`, { status: 'pending', updatedAt: SERVER_TIME })), 'made pending again');
    denied(await write(DRIVER, update(`carpool_parcel_offers/${oid('websitexxx')}`, withdraw)), 'someone else\'s');
    denied(await write(ALICE, update(`carpool_parcel_offers/${oid('websitexxx')}`, withdraw)), 'by the sender');
    denied(await write(DRIVER, update(`carpool_parcel_offers/${oid('acceptedxx')}`, withdraw)), 'once accepted');
    denied(await write(NEWBIE, update(`carpool_parcel_offers/${oid('websitexxx')}`, { status: 'withdrawn', price: 1, updatedAt: SERVER_TIME })), 'the price changed with it');
    for (const [what, extra] of Object.entries({ accepted: { status: 'accepted' }, declined: { status: 'declined' }, 'a booking': { bookingId: 'cpb_x' } })) {
      denied(await write(NEWBIE, update(`carpool_parcel_offers/${oid('websitexxx')}`, { ...extra, updatedAt: SERVER_TIME })), `the traveller: ${what}`);
      denied(await write(ALICE, update(`carpool_parcel_offers/${oid('websitexxx')}`, { ...extra, updatedAt: SERVER_TIME })), `the sender: ${what}`);
    }
    denied(await write(NEWBIE, del(`carpool_parcel_offers/${oid('websitexxx')}`)), 'deleted');
    allowed(await write(ROOT, update(`carpool_parcel_offers/${oid('websitexxx')}`, { status: 'declined', updatedAt: SERVER_TIME })), 'the server (admin rights)');
  });
});
