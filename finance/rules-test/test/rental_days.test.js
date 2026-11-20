// Car rental by the day and the booking note (client point 112, APP-SPEC-112
// section 5) on rental_orders, beside the driver-dispatch guards: the Customer
// app's creates (hourly, daily, an older version without rentalType), what the
// customer may change afterwards (payment, cancel, accepting the driver's
// counter-offer) and may not (days, package, price, return date, note), and the
// Driver app's writes (proposal answers, the trip save re-sending the order).
// ALICE is the customer, MALLORY another customer, DRV / DRV2 drivers, ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, merge, ALICE, MALLORY } from '../lib/fixtures.js';
import { allowed, denied } from '../lib/expect.js';

const DRV = 'drv_one';
const DRV2 = 'drv_two';
const ROOT = 'root_admin';
const H = 3600 * 1000;
const PICKUP = new Date('2026-12-01T08:00:00.123Z');
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const del = (path) => ({ path, op: 'delete' });

// RentalPackageModel.toJson in the Customer app (strings, like the package).
const hourlyPackage = { id: 'pk_h', vehicleTypeId: 'vt1', description: '4 h', ordering: '1', published: true, extraKmFare: '150', includedHours: '4', extraMinuteFare: '20', baseFare: '15000', createdAt: new Date('2026-01-01'), name: '4 hours', includedDistance: '40' };
// RentalDays.scaledPackage for 3 days of a 15000 / 200 km a day package.
const dailyPackage = {
  ...hourlyPackage, id: 'pk_d', name: 'By the day', includedHours: '72', baseFare: '45000', includedDistance: '600',
  packageType: 'daily', minDays: '1', maxDays: '30', dayFare: '15000', kmPerDay: '200',
};

// RentalOrderModel.toJson at creation (setKnownFields of the whole order).
function order(id, extra = {}) {
  return {
    status: 'Order Placed', couponId: null, bookingDateTime: PICKUP, paymentStatus: false, discount: '0.0', authorID: ALICE,
    createdAt: new Date(), adminCommissionType: 'Percent', sourceLocationName: 'Bastos', taxSetting: [], id, adminCommission: '10',
    couponCode: null, sectionId: 'sec_rental', tip_amount: null, vehicleId: 'vt1', paymentMethod: 'cod', driverId: null,
    rentalVehicleType: { id: 'vt1', name: 'Sedan' }, rentalPackageModel: hourlyPackage, otpCode: '1234',
    sourceLocation: { latitude: 3.8, longitude: 11.5 }, author: { id: ALICE, firstName: 'Alice' }, subTotal: '15000',
    startTime: null, endTime: null, startKitoMetersReading: '0.0', endKitoMetersReading: '0.0', zoneId: 'z1',
    sourcePoint: { geohash: 's0', geopoint: null }, platformFee: '0.0', platformTax: [], regionId: 'reg_yaounde', rentalType: 'hourly',
    ...extra,
  };
}

const daily = (id, extra = {}) => order(id, {
  rentalType: 'daily', rentalDays: 3, returnDateTime: new Date(PICKUP.getTime() + 72 * H), rentalPackageModel: dailyPackage,
  subTotal: '45000', bookingNote: 'Child seat please', ...extra,
});

// The order once the driver countered the customer's proposal (Driver app counter()).
const countered = (by = DRV) => ({
  amount: 35000, message: '', status: 'countered', counterAmount: 40000, counteredBy: by, respondedBy: 'driver',
  history: [{ by: 'customer', amount: 35000, at: new Date() }, { by: 'driver', amount: 40000, at: new Date() }],
});

// Customer RentalProposalService.acceptCounter.
const acceptCounter = (subTotal = '40000', extra = {}) => ({
  priceProposal: { ...countered(), status: 'accepted', history: [...countered().history, { by: 'customer', amount: 40000, message: 'accepted', at: new Date() }] },
  subTotal, listedPrice: '45000', ...extra,
});

describe('rental by the day (#112)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${DRV}`]: { id: DRV, role: 'driver', firstName: 'Dan', wallet_amount: 0 },
      [`users/${DRV2}`]: { id: DRV2, role: 'driver', firstName: 'Don', wallet_amount: 0 },
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      // Offered to DRV, who countered the customer's proposal.
      'rental_orders/r_offer': daily('r_offer', { status: 'Driver Pending', driverId: DRV, driverID: DRV, priceProposal: countered(), listedPrice: null }),
      // Accepted by DRV, before the trip.
      'rental_orders/r_acc': daily('r_acc', { status: 'Driver Accepted', driverId: DRV, driverID: DRV }),
      // Open, with the customer's pending proposal.
      'rental_orders/r_open': daily('r_open', { priceProposal: { amount: 35000, message: '', status: 'pending', history: [] }, listedPrice: '45000' }),
    });
  });

  // ---------------------------------------------------------------- create

  it('the customer creates an hourly booking, a daily one, and an old-version one without rentalType', async () => {
    allowed(await write(ALICE, create('rental_orders/n1', order('n1'))), 'hourly, no note');
    allowed(await write(ALICE, create('rental_orders/n2', order('n2', { bookingNote: 'Call me' }))), 'hourly with a note');
    allowed(await write(ALICE, create('rental_orders/n3', daily('n3'))), 'daily, 3 days');
    allowed(await write(ALICE, merge('rental_orders/n3b', daily('n3b'))), 'daily, as setKnownFields sends it');
    allowed(await write(ALICE, create('rental_orders/n4', daily('n4', { rentalDays: 365, returnDateTime: new Date(PICKUP.getTime() + 365 * 24 * H), bookingNote: 'x'.repeat(500) }))), '365 days, 500-character note');
    const { rentalType, ...old } = order('n5');
    allowed(await write(ALICE, create('rental_orders/n5', old)), 'older app, no rentalType');
    allowed(await write(ALICE, create('rental_orders/n6', order('n6', { priceProposal: { amount: 12000, status: 'pending', history: [] }, listedPrice: '15000' }))), 'with a price proposal');
  });

  it('a create is refused with bad days, a wrong return date, an unknown type or a long note', async () => {
    const bad = {
      'days 0': daily('b', { rentalDays: 0, returnDateTime: PICKUP }),
      'days 366': daily('b', { rentalDays: 366, returnDateTime: new Date(PICKUP.getTime() + 366 * 24 * H) }),
      'days a string': daily('b', { rentalDays: '3' }),
      'days a fraction': daily('b', { rentalDays: 2.5, returnDateTime: new Date(PICKUP.getTime() + 60 * H) }),
      'daily without days': (({ rentalDays, ...rest }) => rest)(daily('b')),
      'daily without a return date': (({ returnDateTime, ...rest }) => rest)(daily('b')),
      'a return date 2 days out for 3 days': daily('b', { returnDateTime: new Date(PICKUP.getTime() + 48 * H) }),
      'a return date as a string': daily('b', { returnDateTime: '2026-12-04T08:00:00Z' }),
      'rentalType weekly': order('b', { rentalType: 'weekly' }),
      'hourly with days': order('b', { rentalDays: 3 }),
      'a note of 501 characters': order('b', { bookingNote: 'x'.repeat(501) }),
      'a note that is not text': order('b', { bookingNote: 42 }),
    };
    for (const [what, data] of Object.entries(bad)) denied(await write(ALICE, create('rental_orders/b', data)), what);
  });

  it('a non-admin create is the caller\'s own new booking: authorID me, status Order Placed, no driver', async () => {
    const bad = {
      'another customer\'s authorID': order('c', { authorID: MALLORY }),
      'no authorID': (({ authorID, ...rest }) => rest)(order('c')),
      'a driver set (driverId)': order('c', { driverId: DRV }),
      'a driver set (driverID)': order('c', { driverID: DRV }),
      'status In Transit': order('c', { status: 'In Transit' }),
      'status Driver Accepted': daily('c', { status: 'Driver Accepted', driverId: DRV, driverID: DRV }),
      'status Order Completed': order('c', { status: 'Order Completed' }),
      'no status': (({ status, ...rest }) => rest)(order('c')),
    };
    for (const [what, data] of Object.entries(bad)) denied(await write(ALICE, create('rental_orders/c', data)), what);
    denied(await write(DRV, create('rental_orders/c', order('c', { authorID: DRV, status: 'Driver Accepted', driverId: DRV }))), 'a driver booking for itself, accepted');
    allowed(await write(ROOT, create('rental_orders/c', order('c', { authorID: MALLORY, status: 'Driver Accepted', driverId: DRV, driverID: DRV }))), 'the admin');
  });

  it('the app\'s real creates (hourly, daily, "Propose my price") still pass', async () => {
    allowed(await write(ALICE, merge('rental_orders/a1', order('a1'))), 'hourly');
    allowed(await write(ALICE, merge('rental_orders/a2', daily('a2'))), 'daily');
    // RentalConformationController.proposePrice: RentalProposalService.initial + listedPrice.
    allowed(await write(ALICE, merge('rental_orders/a3', daily('a3', {
      priceProposal: { amount: 35000, message: 'Long trip', status: 'pending', history: [{ by: 'customer', amount: 35000, message: 'Long trip', at: new Date() }] },
      listedPrice: '45000.0',
    }))), 'with a price proposal');
  });

  it('only the admin deletes a rental order; a booking cannot be deleted and re-booked cheaper', async () => {
    denied(await write(ALICE, del('rental_orders/r_open')), 'the customer');
    denied(await write(DRV, del('rental_orders/r_acc')), 'the driver');
    denied(await write(MALLORY, del('rental_orders/r_open')), 'a stranger');
    // A "re-create" over the existing 3-day booking is an update: the days stay.
    denied(await write(ALICE, create('rental_orders/r_open', order('r_open', { subTotal: '15000' }))), 'overwritten as 1 hourly booking');
    denied(await write(ALICE, create('rental_orders/r_open', daily('r_open', { rentalDays: 1, returnDateTime: new Date(PICKUP.getTime() + 24 * H), subTotal: '15000' }))), 'overwritten as 1 day');
    allowed(await write(ROOT, del('rental_orders/r_open')), 'the admin');
  });

  // ---------------------------------------------------------------- the customer afterwards

  it('the customer pays, fills the region and cancels as before', async () => {
    allowed(await write(ALICE, update('rental_orders/r_acc', { paymentMethod: 'wallet', paymentStatus: true, regionId: 'reg_yaounde' })), 'payment');
    allowed(await write(ALICE, update('rental_orders/r_open', { regionId: 'reg_douala' })), 'region fill');
    allowed(await write(ALICE, update('rental_orders/r_offer', {
      status: 'Order Cancelled', driverId: null, driverID: null, cancelReason: 'Plans changed', cancelReasonCode: 'plans_changed',
      cancelledBy: ALICE, cancelledByName: 'Alice', cancelledAt: new Date(), cancelAction: 'customer_cancel',
    })), 'cancel while offered');
  });

  it('the customer never changes the days, package, return date, type or note once booked', async () => {
    const bad = {
      rentalDays: { rentalDays: 1 },
      'rentalPackageModel.baseFare': { 'rentalPackageModel.baseFare': '15000' },
      'the whole rentalPackageModel': { rentalPackageModel: hourlyPackage },
      returnDateTime: { returnDateTime: new Date(PICKUP.getTime() + 24 * H) },
      rentalType: { rentalType: 'hourly' },
      bookingNote: { bookingNote: 'Changed' },
      'subTotal on a pending proposal': { subTotal: '35000' },
      listedPrice: { listedPrice: '1' },
    };
    for (const [what, data] of Object.entries(bad)) denied(await write(ALICE, update('rental_orders/r_open', data)), what);
    denied(await write(ALICE, update('rental_orders/r_acc', { subTotal: '100' })), 'subTotal once accepted');
  });

  it('the customer accepts the counter-offer: subTotal = the counter and listedPrice once', async () => {
    allowed(await write(ALICE, update('rental_orders/r_offer', acceptCounter())));
  });

  it('a counter-offer acceptance is refused with another amount, a stale counter, or a package change', async () => {
    denied(await write(ALICE, update('rental_orders/r_offer', acceptCounter('30000'))), 'not the counter amount');
    denied(await write(ALICE, update('rental_orders/r_offer', acceptCounter('40000', { listedPrice: '1' }))), 'listedPrice not the old subTotal');
    denied(await write(ALICE, update('rental_orders/r_offer', acceptCounter('40000', { 'rentalPackageModel.baseFare': '40000' }))), 'the package too');
    denied(await write(ALICE, update('rental_orders/r_offer', acceptCounter('40000', { rentalDays: 1 }))), 'the days too');
    await seed({ 'rental_orders/r_stale': daily('r_stale', { status: 'Driver Pending', driverId: DRV2, driverID: DRV2, priceProposal: countered(DRV), listedPrice: null }) });
    denied(await write(ALICE, update('rental_orders/r_stale', acceptCounter())), 'countered by a driver no longer offered the booking');
    await seed({ 'rental_orders/r_rej': daily('r_rej', { status: 'Driver Rejected', driverId: null, driverID: null, priceProposal: countered(DRV), listedPrice: null }) });
    denied(await write(ALICE, update('rental_orders/r_rej', acceptCounter())), 'after the driver let it go');
    denied(await write(MALLORY, update('rental_orders/r_offer', acceptCounter())), 'another customer');
  });

  // ---------------------------------------------------------------- drivers

  it('a driver accepts the customer\'s proposal on an open booking (subTotal, listedPrice), as before', async () => {
    allowed(await write(DRV2, update('rental_orders/r_open', {
      priceProposal: { amount: 35000, message: '', status: 'accepted', respondedBy: 'driver', respondedAt: new Date(), history: [] },
      subTotal: '35000',
    })));
  });

  it('the driver\'s trip save re-sends the whole order with rentalPackageModel (12 keys, null for a missing one)', async () => {
    const { packageType, minDays, maxDays, dayFare, kmPerDay, ...twelve } = dailyPackage;
    const { rentalDays, returnDateTime, bookingNote, rentalType, ...rest } = daily('r_acc', { status: 'Driver Accepted', driverId: DRV, driverID: DRV });
    allowed(await write(DRV, merge('rental_orders/r_acc', {
      ...rest, status: 'In Transit', startKitoMetersReading: '1000', startTime: new Date(),
      rentalPackageModel: { ...twelve, ordering: null }, subTotal: '45000',
    })), 'start of the trip');
    allowed(await write(DRV, merge('rental_orders/r_acc', {
      ...rest, status: 'Order Completed', startKitoMetersReading: '1000', endKitoMetersReading: '1650', endTime: new Date(), paymentStatus: true,
      rentalPackageModel: { ...twelve, ordering: null }, subTotal: '45000',
    })), 'end of the trip');
  });

  it('nobody but the admin changes the days, return date, type or note; a customer account never the price', async () => {
    denied(await write(DRV, update('rental_orders/r_acc', { rentalDays: 1 })), 'the driver: days');
    denied(await write(DRV, update('rental_orders/r_acc', { bookingNote: '' })), 'the driver: note');
    denied(await write(MALLORY, update('rental_orders/r_acc', { subTotal: '1' })), 'another customer: price');
    allowed(await write(ROOT, update('rental_orders/r_acc', { rentalDays: 2, returnDateTime: new Date(PICKUP.getTime() + 48 * H) })), 'the admin');
  });
});
