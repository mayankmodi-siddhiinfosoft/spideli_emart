import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4),
/// the Driver app: what the owner and driver screens may do and what each
/// write holds (CrRules, the models).
void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 10, 9);
  const CrPoint yaounde = CrPoint(name: 'Yaoundé', latitude: 3.8480, longitude: 11.5021);
  const CrPoint edea = CrPoint(name: 'Edéa', latitude: 3.8000, longitude: 10.1333);
  const CrPoint douala = CrPoint(name: 'Douala', address: 'Akwa, Douala', latitude: 4.0511, longitude: 9.7679);
  const CrRegionSetting on = CrRegionSetting(enabled: true, commission: 10);

  CrRoute route({
    String id = 'crr_1',
    String owner = 'ownerB',
    String region = 'qa_douala',
    List<CrPoint> stops = const [edea],
    num capacity = 100,
    num booked = 0,
    String status = CrRouteStatus.published,
    DateTime? departure,
  }) => CrRoute(
    id: id,
    ownerId: owner,
    regionId: region,
    currency: 'XAF',
    from: yaounde,
    to: douala,
    stopOvers: stops,
    departureAt: departure ?? now.add(const Duration(days: 1)),
    capacityKg: capacity,
    pricePerKg: 500,
    status: status,
    bookedKg: booked,
  );

  CrRouteDraft draft({CrPoint? from = yaounde, CrPoint? to = douala, List<CrPoint> stops = const [], DateTime? departure, num capacity = 100, num price = 500, String notes = ''}) =>
      CrRouteDraft(from: from, to: to, stopOvers: stops, departureAt: departure ?? now.add(const Duration(days: 1)), capacityKg: capacity, pricePerKg: price, notes: notes);

  ParcelOrderModel order(Map<String, dynamic> extra) => ParcelOrderModel.fromJson({
    'id': 'po_1',
    'companyOwnerId': 'ownerA',
    'status': 'Driver Accepted',
    'payment_method': 'wallet',
    'senderLatLong': {'latitude': 3.8667, 'longitude': 11.5167},
    'receiverLatLong': {'latitude': 4.0483, 'longitude': 9.7043},
    ...extra,
  });

  CrHandover handover({String status = CrHandoverStatus.accepted, String payment = CrPayment.paid, String assigned = '', String to = 'ownerB', String refuse = ''}) => CrHandover(
    id: 'crh_1',
    orderId: 'po_1',
    routeId: 'crr_1',
    fromOwnerId: 'ownerA',
    toOwnerId: to,
    weightKg: 10,
    status: status,
    paymentStatus: payment,
    assignedDriverId: assigned,
    price: 5000,
    ownerEarning: 4500,
    refuseReason: refuse,
  );

  group('who and where (D21, spec 2.1)', () {
    test('an approved owner of a delivery company, not a Real Estate one only', () {
      expect(CrRules.approvedOwner(isOwner: true, isDocumentVerify: true), isTrue);
      expect(CrRules.approvedOwner(isOwner: true, isDocumentVerify: true, modules: const ['parcel-service', 'real-estate-service']), isTrue);
      expect(CrRules.approvedOwner(isOwner: true, isDocumentVerify: true, modules: const ['real-estate-service']), isFalse);
      expect(CrRules.approvedOwner(isOwner: true, isDocumentVerify: false), isFalse);
      expect(CrRules.approvedOwner(isOwner: false, isDocumentVerify: true), isFalse);
      expect(CrRules.approvedOwner(isOwner: null, isDocumentVerify: null), isFalse);
    });

    test('the region\'s setting is on only with enabled: true', () {
      expect(CrRegionSetting.fromRegion(null).enabled, isFalse);
      expect(CrRegionSetting.fromRegion({'name': 'x'}).enabled, isFalse);
      expect(
        CrRegionSetting.fromRegion({
          'companyRoutes': {'enabled': 'true'},
        }).enabled,
        isFalse,
      );
      final CrRegionSetting s = CrRegionSetting.fromRegion({
        'companyRoutes': {'enabled': true, 'commissionType': 'fixed', 'commission': 250},
      });
      expect(s.enabled, isTrue);
      expect(s.commissionType, 'fixed');
      expect(s.commission, 250);
      expect(
        CrRegionSetting.fromRegion({
          'companyRoutes': {'enabled': true, 'commissionType': 'odd', 'commission': -3},
        }).commission,
        0,
      );
    });
  });

  group('a route as stored (spec 2.2)', () {
    test('points without a position are left out; the free room never goes below zero', () {
      final CrRoute r = CrRoute.fromJson({
        'ownerId': 'ownerB',
        'from': yaounde.toJson(),
        'to': douala.toJson(),
        'stopOvers': [
          edea.toJson(),
          {'name': 'Nowhere'},
          {'name': 'Far', 'latitude': 95, 'longitude': 10},
        ],
        'departureAt': Timestamp.fromDate(now),
        'capacityKg': '100',
        'bookedKg': 120,
        'status': 'published',
      }, id: 'crr_x');
      expect(r.id, 'crr_x');
      expect(r.stopOvers.map((p) => p.name), ['Edéa']);
      expect(r.points.map((p) => p.name), ['Yaoundé', 'Edéa', 'Douala']);
      expect(r.capacityKg, 100);
      expect(r.freeKg, 0);
      expect(r.departureAt, now);
      expect(r.label, 'Yaoundé → Douala');
      expect(douala.toJson(), {'name': 'Douala', 'address': 'Akwa, Douala', 'latitude': 4.0511, 'longitude': 9.7679});
      expect(yaounde.toJson().containsKey('address'), isFalse);
    });
  });

  group('B publishes a route (spec 3.1)', () {
    test('each problem in the order the form shows them', () {
      String? p(CrRouteDraft d, {CrRegionSetting setting = on, int decimals = 0}) => CrRules.routeProblem(d, now: now, setting: setting, decimals: decimals);
      expect(p(draft(), setting: const CrRegionSetting()), 'Routes between companies are not offered in your region.');
      expect(p(draft(from: null)), 'Choose where the route starts.');
      expect(p(draft(to: null)), 'Choose where the route ends.');
      expect(p(draft(stops: const [yaounde])), 'Two places in a row are the same.');
      expect(p(draft(stops: const [edea, edea])), 'Two places in a row are the same.');
      expect(
        p(
          draft(
            stops: [for (int i = 0; i < 6; i++) CrPoint(name: 'S$i', latitude: 4 + i / 100, longitude: 10)],
          ),
        ),
        'At most 5 stop-overs.',
      );
      expect(p(CrRouteDraft(from: yaounde, to: douala, capacityKg: 100, pricePerKg: 500)), 'Choose the departure day and time.');
      expect(p(draft(departure: now)), 'The departure must be later than now.');
      expect(p(draft(capacity: 0)), 'Enter the room in kg.');
      expect(p(draft(capacity: 100001)), 'A route carries at most 100000 kg.');
      expect(p(draft(price: -1)), 'Enter your price per kg.');
      expect(p(draft(price: 500.5)), 'Prices in this currency are whole numbers.');
      expect(p(draft(price: 2.555), decimals: 2), 'A price has at most 2 decimals.');
      expect(p(draft(notes: 'x' * 501)), 'The notes are too long.');
      expect(p(draft(price: 0)), isNull);
      expect(p(draft(price: 2.55), decimals: 2), isNull);
      expect(p(draft(stops: const [edea], notes: 'Depot at Akwa')), isNull);
    });

    test('the route stored: published, no bookedKg (the server\'s), stop-overs and notes only when given', () {
      final Map<String, dynamic> doc = CrRules.newRoute(
        draft(stops: const [edea], notes: '  Depot  '),
        id: 'crr_1',
        ownerId: 'ownerB',
        regionId: 'qa_douala',
        currency: 'XAF',
      );
      expect(doc.keys.toSet(), {'id', 'ownerId', 'regionId', 'currency', 'from', 'to', 'stopOvers', 'departureAt', 'capacityKg', 'pricePerKg', 'notes', 'status', 'createdAt', 'updatedAt'});
      expect(doc['status'], 'published');
      expect(doc['notes'], 'Depot');
      expect(doc['stopOvers'], [edea.toJson()]);
      expect(doc['departureAt'], Timestamp.fromDate(now.add(const Duration(days: 1))));
      expect(doc['createdAt'], isA<FieldValue>());
      final Map<String, dynamic> bare = CrRules.newRoute(draft(), id: 'crr_2', ownerId: 'ownerB', regionId: 'qa_douala', currency: 'XAF');
      expect(bare.containsKey('stopOvers'), isFalse);
      expect(bare.containsKey('notes'), isFalse);
      expect(bare.containsKey('bookedKg'), isFalse);
    });

    test('ids: crr_ and crh_ with the time and 8 random characters', () {
      expect(CrRules.newRouteId(now, Random(1)), matches(RegExp('^crr_${now.millisecondsSinceEpoch}_[a-z0-9]{8}\$')));
      expect(CrRules.newHandoverId(now, Random(1)), matches(RegExp('^crh_${now.millisecondsSinceEpoch}_[a-z0-9]{8}\$')));
    });

    test('B cancels its published route any time, completes it once it left', () {
      final CrRoute r = route();
      expect(CrRules.canCancelRoute(r, 'ownerB'), isTrue);
      expect(CrRules.canCancelRoute(r, 'ownerA'), isFalse);
      expect(CrRules.canCancelRoute(route(status: CrRouteStatus.cancelled), 'ownerB'), isFalse);
      expect(CrRules.canCompleteRoute(r, 'ownerB', now), isFalse);
      expect(CrRules.canCompleteRoute(r, 'ownerB', now.add(const Duration(days: 2))), isTrue);
      expect(CrRules.canCompleteRoute(route(status: CrRouteStatus.completed), 'ownerB', now.add(const Duration(days: 2))), isFalse);
    });
  });

  group('A finds a route going its order\'s way (spec 3.2, question 3)', () {
    final CrPosition inYaounde = const CrPosition(3.8667, 11.5167);
    final CrPosition inDouala = const CrPosition(4.0483, 9.7043);
    final CrPosition inEdea = const CrPosition(3.81, 10.14);
    CrMatch? m(CrRoute r, {CrPosition? origin, CrPosition? destination, num kg = 10, String region = 'qa_douala', String me = 'ownerA'}) =>
        CrRules.match(r, myUid: me, regionId: region, now: now, weightKg: kg, origin: origin, destination: destination);

    test('it gets on at the nearest point near the parcel, off at a later one near its destination', () {
      final CrMatch? a = m(route(), origin: inYaounde, destination: inDouala);
      expect(a, isNotNull);
      expect(a!.pickupIndex, 0);
      expect(a.dropoffIndex, 2);
      expect(a.located, isTrue);
      final CrMatch? b = m(route(), origin: inEdea, destination: inDouala);
      expect(b!.pickupIndex, 1);
      expect(b.dropoffIndex, 2);
    });

    test('not the other way, not out of the radius', () {
      expect(m(route(), origin: inDouala, destination: inYaounde), isNull);
      expect(m(route(), origin: const CrPosition(5.4778, 10.4176), destination: inDouala), isNull); // Bafoussam
      expect(
        m(
          route(stops: const []),
          origin: inEdea,
          destination: inDouala,
        ),
        isNull,
      );
      expect(
        CrRules.match(
          route(stops: const []),
          myUid: 'ownerA',
          regionId: 'qa_douala',
          now: now,
          weightKg: 10,
          origin: inEdea,
          destination: inDouala,
          radiusKm: 200,
        ),
        isNotNull,
      );
    });

    test('only another company\'s published route of the region, leaving later, with the room', () {
      expect(m(route(), origin: inYaounde, destination: inDouala, me: 'ownerB'), isNull);
      expect(
        m(
          route(region: 'qa_yaounde'),
          origin: inYaounde,
          destination: inDouala,
        ),
        isNull,
      );
      expect(
        m(
          route(status: CrRouteStatus.cancelled),
          origin: inYaounde,
          destination: inDouala,
        ),
        isNull,
      );
      expect(
        m(
          route(departure: now),
          origin: inYaounde,
          destination: inDouala,
        ),
        isNull,
      );
      expect(m(route(booked: 95), origin: inYaounde, destination: inDouala), isNull);
      expect(m(route(booked: 90), origin: inYaounde, destination: inDouala), isNotNull);
      expect(m(route(), origin: inYaounde, destination: inDouala, kg: 0), isNull);
    });

    test('an order without positions matches every such route, marked as not located', () {
      final CrMatch? a = m(route());
      expect(a!.located, isFalse);
      expect(a.pickupIndex, 0);
      expect(a.dropoffIndex, 2);
      expect(CrRules.originOf(order({'senderLatLong': null})), isNull);
      expect(CrRules.originOf(order({}))!.latitude, 3.8667);
      expect(CrRules.destinationOf(order({}))!.longitude, 9.7043);
    });

    test('the price is the price per kg × the weight in the currency\'s decimals', () {
      expect(CrRules.price(route(), 10), 5000);
      expect(CrRules.price(route(), 2.5), 1250);
      expect(CrRules.price(CrRoute(id: 'r', pricePerKg: 1.333), 3, decimals: 2), 4);
      expect(CrRules.price(CrRoute(id: 'r', pricePerKg: 333), 0.7), 233);
    });

    test('the weight: weightKg, else the first number of parcelWeight', () {
      expect(CrRules.orderWeightKg(order({'weightKg': 12})), 12);
      expect(CrRules.orderWeightKg(order({'parcelWeight': '4,5 kg'})), 4.5);
      expect(CrRules.orderWeightKg(order({'parcelWeight': 'Up to 10 kg'})), 10);
      expect(CrRules.orderWeightKg(order({'parcelWeight': 'Small'})), isNull);
      expect(CrRules.kgText(10), '10');
      expect(CrRules.kgText(2.5), '2.5');
    });

    test('the weight A starts from: rounded up to 0.1 kg, never 0 (review)', () {
      expect(CrRules.kgUp(0.04), 0.1);
      expect(CrRules.kgUp(0.05), 0.1);
      expect(CrRules.kgUp(2.25), 2.3);
      expect(CrRules.kgUp(2.2), 2.2);
      expect(CrRules.kgUp(10), 10);
      expect(CrRules.kgText(CrRules.kgUp(10)), '10');
      expect(CrRules.kgText(CrRules.kgUp(0.04)), '0.1');
    });

    test('B\'s earning before the server prices it: the price less the region\'s commission, as the server computes it', () {
      expect(CrRules.earning(5000, const CrRegionSetting(enabled: true, commission: 10)), 4500);
      expect(CrRules.earning(4999, const CrRegionSetting(enabled: true, commission: 10)), 4499);
      expect(CrRules.earning(5000, const CrRegionSetting(enabled: true, commissionType: 'fixed', commission: 300)), 4700);
      expect(CrRules.earning(200, const CrRegionSetting(enabled: true, commissionType: 'fixed', commission: 300)), 0);
      expect(CrRules.earning(12.5, const CrRegionSetting(enabled: true, commission: 10), decimals: 2), 11.25);
    });
  });

  group('A hands an order over (spec 3.2)', () {
    test('its own company\'s paid order, not ended, not in cash, not handed over yet', () {
      String? p(Map<String, dynamic> extra, {Iterable<CrHandover> open = const []}) => CrRules.handOverProblem(order(extra), uid: 'ownerA', open: open);
      expect(p({}), isNull);
      expect(p({'companyOwnerId': null, 'carrierOwnerId': 'ownerA'}), isNull);
      expect(p({'companyOwnerId': 'ownerC'}), 'Only your company\'s parcel orders can be handed over.');
      expect(CrRules.handOverProblem(order({}), uid: ''), 'Only your company\'s parcel orders can be handed over.');
      expect(p({'status': 'Order Completed'}), 'This order is delivered or cancelled.');
      expect(p({'status': 'Order Cancelled'}), 'This order is delivered or cancelled.');
      expect(p({'parcelStatus': 'Delivered'}), 'This order is delivered or cancelled.');
      expect(p({'status': 'Quote Requested'}), 'This order is not paid yet.');
      expect(p({'payment_method': 'cod'}), 'Orders paid in cash cannot be handed over.');
      expect(p({'companyHandoverId': 'crh_9'}), 'This order is already handed over.');
      expect(
        p(
          {},
          open: [handover(status: CrHandoverStatus.requested, payment: '')],
        ),
        'This order is already handed over.',
      );
      expect(
        p(
          {},
          open: [handover(status: CrHandoverStatus.refused, payment: '')],
        ),
        isNull,
      );
      expect(
        p(
          {},
          open: [handover(status: CrHandoverStatus.paymentFailed, payment: '')],
        ),
        isNull,
      );
    });

    test('the handover stored: requested, B as the route\'s owner, no money field', () {
      final Map<String, dynamic> doc = CrRules.newHandover(id: 'crh_1', orderId: 'po_1', route: route(), fromOwnerId: 'ownerA', weightKg: 10);
      expect(doc.keys.toSet(), {'id', 'orderId', 'routeId', 'fromOwnerId', 'toOwnerId', 'weightKg', 'status', 'createdAt', 'updatedAt'});
      expect(doc['toOwnerId'], 'ownerB');
      expect(doc['routeId'], 'crr_1');
      expect(doc['status'], 'requested');
    });

    test('A cancels until collected; B answers a request, then chooses the driver', () {
      expect(CrRules.canCancel(handover(status: CrHandoverStatus.requested), 'ownerA'), isTrue);
      expect(CrRules.canCancel(handover(), 'ownerA'), isTrue);
      expect(CrRules.canCancel(handover(status: CrHandoverStatus.collected), 'ownerA'), isFalse);
      expect(CrRules.canCancel(handover(), 'ownerB'), isFalse);
      expect(CrRules.canAnswer(handover(status: CrHandoverStatus.requested), 'ownerB'), isTrue);
      expect(CrRules.canAnswer(handover(), 'ownerB'), isFalse);
      expect(CrRules.canAnswer(handover(status: CrHandoverStatus.requested), 'ownerA'), isFalse);
      expect(CrRules.canAssignDriver(handover(), 'ownerB'), isTrue);
      expect(CrRules.canAssignDriver(handover(status: CrHandoverStatus.requested), 'ownerB'), isFalse);
      expect(CrRules.statusWrite('accepted').keys, ['status', 'updatedAt']);
      expect(CrRules.assignWrite('drvB')['assignedDriverId'], 'drvB');
    });
  });

  group('B\'s driver collects (spec 3.4)', () {
    CrCollect c(CrHandover? h, {Map<String, dynamic>? o, String uid = 'drvB', String company = 'ownerB'}) =>
        CrRules.collectCheck(h, o ?? {'id': 'po_1', 'status': 'Driver Accepted'}, uid: uid, companyId: company);

    test('a paid, accepted handover of the driver\'s company, for any of its drivers or the chosen one', () {
      expect(c(handover()), CrCollect.ok);
      expect(c(handover(assigned: 'drvB')), CrCollect.ok);
      expect(c(handover(), uid: 'ownerB'), CrCollect.ok);
      expect(c(handover(assigned: 'drvB2')), CrCollect.otherDriver);
      expect(c(handover(payment: CrPayment.unpaid)), CrCollect.notPaid);
      expect(c(handover(payment: '')), CrCollect.notPaid);
      expect(c(handover(status: CrHandoverStatus.requested, payment: '')), CrCollect.notAccepted);
      expect(c(handover(status: CrHandoverStatus.collected)), CrCollect.collected);
      expect(c(handover(status: CrHandoverStatus.cancelled, payment: CrPayment.refunded)), CrCollect.ended);
      expect(c(handover(status: CrHandoverStatus.paymentFailed, payment: '')), CrCollect.ended);
      expect(c(handover(), company: 'ownerC'), CrCollect.none);
      expect(c(null), CrCollect.none);
      expect(c(handover(), o: {'id': 'po_2', 'status': 'Driver Accepted'}), CrCollect.none);
      expect(c(handover(), o: {'id': 'po_1', 'status': 'Order Completed'}), CrCollect.orderEnded);
    });

    test('the order becomes the driver\'s, picked up, with its "Collected" step; a step further on is kept', () {
      final Map<String, dynamic> event = CrRules.collectedEvent(uid: 'drvB', companyName: ' Trans B ', at: now);
      expect(event, {'status': 'Collected', 'role': 'driver', 'by': 'drvB', 'at': Timestamp.fromDate(now), 'note': 'Handed over to Trans B'});
      expect(CrRules.collectedEvent(uid: 'drvB', companyName: '', at: now)['note'], 'Handed over to another company');
      final Map<String, dynamic> w = CrRules.collectOrderWrite({'status': 'Driver Accepted', 'parcelStatus': 'Paid'}, uid: 'drvB', driverJson: {'id': 'drvB'}, event: event);
      expect(w['driverId'], 'drvB');
      expect(w['driverID'], 'drvB');
      expect(w['driver'], {'id': 'drvB'});
      expect(w['status'], 'In Transit');
      expect(w['parcelStatus'], 'Collected');
      expect(w['trackingEvents'], isA<FieldValue>());
      final Map<String, dynamic> later = CrRules.collectOrderWrite({'status': 'Order Shipped', 'parcelStatus': 'In transit'}, uid: 'drvB', driverJson: const {}, event: event);
      expect(later.containsKey('status'), isFalse);
      expect(later.containsKey('parcelStatus'), isFalse);
      expect(CrRules.collectHandoverWrite('drvB').keys.toSet(), {'status', 'collectedByDriverId', 'collectedAt', 'updatedAt'});
    });
  });

  group('what each company reads', () {
    test('A: the status, then what was taken from its wallet or refunded', () {
      expect(CrRules.senderText(handover(status: CrHandoverStatus.requested, payment: '')), 'Waiting for the carrying company to answer.');
      expect(CrRules.senderText(handover(payment: CrPayment.unpaid)), 'Accepted: Spideli takes the price from your wallet within 10 minutes.');
      expect(CrRules.senderText(handover()), 'Paid from your wallet: @amount');
      expect(CrRules.senderText(handover(status: CrHandoverStatus.paymentFailed, payment: '')), 'Your wallet was too low. Top up your wallet and hand the order over again.');
      expect(CrRules.senderText(handover(status: CrHandoverStatus.collected)), 'Collected by the carrying company. Paid from your wallet: @amount');
      expect(CrRules.senderText(handover(status: CrHandoverStatus.cancelled, payment: CrPayment.refunded)), 'Refunded to your wallet: @amount');
      expect(CrRules.senderText(handover(status: CrHandoverStatus.refused, payment: '', refuse: 'no_room')), 'Not enough room left on the route.');
      expect(CrRules.senderText(handover(status: CrHandoverStatus.refused, payment: '')), 'Refused by the carrying company.');
      expect(CrRules.senderText(handover(status: CrHandoverStatus.refused, payment: CrPayment.refunded, refuse: 'route_cancelled')), 'Refunded to your wallet: @amount');
    });

    test('a paid handover refused later keeps its reason above the refund (AVD, 11 Dec 2026)', () {
      expect(CrRules.refundReasonText(handover(status: CrHandoverStatus.refused, payment: CrPayment.refunded, refuse: 'route_cancelled')), 'The route was cancelled.');
      expect(CrRules.refundReasonText(handover(status: CrHandoverStatus.refused, payment: CrPayment.refunded, refuse: 'order_cancelled')), 'The order was cancelled.');
      // Unpaid refusals already read their reason; cancellations say who cancelled.
      expect(CrRules.refundReasonText(handover(status: CrHandoverStatus.refused, payment: '', refuse: 'no_room')), isNull);
      expect(CrRules.refundReasonText(handover(status: CrHandoverStatus.cancelled, payment: CrPayment.refunded)), isNull);
      expect(CrRules.refundReasonText(handover()), isNull);
    });

    test('B: what to do, then its pay', () {
      expect(CrRules.carrierText(handover(status: CrHandoverStatus.requested, payment: '')), 'Accept or refuse this parcel.');
      expect(CrRules.carrierText(handover()), 'Paid, held by Spideli. Your driver can collect the parcel.');
      expect(CrRules.carrierText(handover(payment: CrPayment.unpaid)), 'Accepted: waiting for the sending company\'s payment (within 10 minutes).');
      expect(CrRules.carrierText(handover(status: CrHandoverStatus.delivered, payment: CrPayment.settled)), 'Delivered. Paid to your wallet: @amount');
      expect(CrRules.carrierText(handover(status: CrHandoverStatus.delivered)), 'Delivered: Spideli pays your wallet within 10 minutes.');
      expect(CrRules.carrierText(handover(status: CrHandoverStatus.cancelled, payment: CrPayment.refunded)), 'Refunded to the sending company.');
    });

    test('the labels (translation keys)', () {
      expect(CrRules.statusLabel(handover(status: CrHandoverStatus.requested, payment: '')), 'Requested');
      expect(CrRules.statusLabel(handover(payment: CrPayment.unpaid)), 'cr_status_accepted');
      expect(CrRules.statusLabel(handover()), 'Paid');
      expect(CrRules.statusLabel(handover(status: CrHandoverStatus.paymentFailed)), 'Payment failed');
      expect(CrRules.routeStatusLabel(CrRouteStatus.completed), 'cr_route_completed');
      expect(CrRules.routeStatusLabel(CrRouteStatus.published), 'Published');
    });

    test('the open handovers first, newest first; published routes first, soonest first', () {
      final List<CrHandover> list = [
        CrHandover(id: 'old_closed', status: CrHandoverStatus.refused, createdAt: DateTime(2026, 12, 1)),
        CrHandover(id: 'open_old', status: CrHandoverStatus.requested, createdAt: DateTime(2026, 12, 2)),
        CrHandover(id: 'open_new', status: CrHandoverStatus.accepted, createdAt: DateTime(2026, 12, 3)),
      ]..sort(CrRules.handoverOrder);
      expect(list.map((h) => h.id), ['open_new', 'open_old', 'old_closed']);
      final List<CrRoute> routes = [
        route(id: 'done', status: CrRouteStatus.completed),
        route(id: 'later', departure: now.add(const Duration(days: 3))),
        route(id: 'soon', departure: now.add(const Duration(hours: 3))),
      ]..sort(CrRules.routeOrder);
      expect(routes.map((r) => r.id), ['soon', 'later', 'done']);
    });

    test('the three wallet lines are translated, any other note is shown as it is', () {
      String tr(String k) => 'T:$k';
      expect(CrWalletLine.title('Company route handover', tr), 'T:Company route handover');
      expect(CrWalletLine.title('Company route handover refunded', tr), 'T:Company route handover refunded');
      expect(CrWalletLine.title('Company route earning', tr), 'T:Company route earning');
      expect(CrWalletLine.title('Order Amount credited', tr), 'Order Amount credited');
      expect(CrWalletLine.title(null, tr), '');
    });
  });
}
