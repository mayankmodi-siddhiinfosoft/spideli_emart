import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/services/parcel_tracking_service.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4),
/// the Driver app: what CompanyRouteService reads and writes for company B
/// (its routes, the handovers it answers), company A (handing an order over,
/// cancelling) and B's driver (collecting the parcel).
void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 10, 9);
  const CrPoint yaounde = CrPoint(name: 'Yaoundé', latitude: 3.8480, longitude: 11.5021);
  const CrPoint edea = CrPoint(name: 'Edéa', latitude: 3.8000, longitude: 10.1333);
  const CrPoint douala = CrPoint(name: 'Douala', latitude: 4.0511, longitude: 9.7679);
  late FakeFirebaseFirestore db;
  late String current;

  final Map<String, Map<String, dynamic>> users = {
    'ownerA': {
      'id': 'ownerA',
      'isOwner': true,
      'isDocumentVerify': true,
      'regionId': 'qa_douala',
      'companyName': 'Trans A',
      'wallet_amount': 20000,
      'serviceTypes': ['parcel-service'],
    },
    'ownerB': {
      'id': 'ownerB',
      'isOwner': true,
      'isDocumentVerify': true,
      'regionId': 'qa_douala',
      'companyName': 'Trans B',
      'wallet_amount': 0,
      'serviceTypes': ['parcel-service'],
    },
    'ownerC': {'id': 'ownerC', 'isOwner': true, 'isDocumentVerify': false, 'regionId': 'qa_douala', 'companyName': 'Trans C'},
    'ownerOff': {'id': 'ownerOff', 'isOwner': true, 'isDocumentVerify': true, 'regionId': 'qa_off', 'companyName': 'Trans Off'},
    'drvB': {'id': 'drvB', 'isOwner': false, 'ownerId': 'ownerB', 'firstName': 'Bob', 'lastName': 'B', 'regionId': 'qa_douala'},
    'drvB2': {'id': 'drvB2', 'isOwner': false, 'ownerId': 'ownerB', 'firstName': 'Ben', 'lastName': 'B'},
    'drvA': {'id': 'drvA', 'isOwner': false, 'ownerId': 'ownerA', 'firstName': 'Ann', 'lastName': 'A', 'regionId': 'qa_douala'},
  };

  Map<String, dynamic> orderDoc(String id, [Map<String, dynamic> extra = const {}]) => {
    'id': id,
    'companyOwnerId': 'ownerA',
    'carrierOwnerId': 'ownerA',
    'status': 'Driver Accepted',
    'parcelStatus': 'Paid',
    'payment_method': 'wallet',
    'regionId': 'qa_douala',
    'weightKg': 10,
    'senderLatLong': {'latitude': 3.8667, 'longitude': 11.5167},
    'receiverLatLong': {'latitude': 4.0483, 'longitude': 9.7043},
    'trackingEvents': [],
    ...extra,
  };

  Future<ParcelOrderModel> order(String id) async => ParcelOrderModel.fromJson((await db.collection('parcel_orders').doc(id).get()).data()!);

  Future<void> putRoute(
    String id, {
    String owner = 'ownerB',
    String region = 'qa_douala',
    num capacity = 100,
    num booked = 0,
    String status = 'published',
    Duration leaves = const Duration(days: 1),
  }) => db.collection(CrCollections.routes).doc(id).set({
    'id': id,
    'ownerId': owner,
    'regionId': region,
    'currency': 'XAF',
    'from': yaounde.toJson(),
    'stopOvers': [edea.toJson()],
    'to': douala.toJson(),
    'departureAt': Timestamp.fromDate(now.add(leaves)),
    'capacityKg': capacity,
    'pricePerKg': 500,
    'bookedKg': booked,
    'status': status,
  });

  Future<void> putHandover(String id, {String status = 'accepted', String? payment = 'paid', String assigned = '', String order = 'po_1', String to = 'ownerB'}) =>
      db.collection(CrCollections.handovers).doc(id).set({
        'id': id,
        'orderId': order,
        'routeId': 'crr_b',
        'fromOwnerId': 'ownerA',
        'toOwnerId': to,
        'weightKg': 10,
        'status': status,
        'paymentStatus': ?payment,
        if (assigned.isNotEmpty) 'assignedDriverId': assigned,
        'createdAt': Timestamp.fromDate(now),
      });

  Future<Map<String, dynamic>> handoverDoc(String id) async => (await db.collection(CrCollections.handovers).doc(id).get()).data()!;

  Future<String?> refusal(Future<Object?> Function() run) async {
    try {
      await run();
      return null;
    } on CrException catch (e) {
      return e.message;
    }
  }

  void signIn(String uid) {
    current = uid;
  }

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    current = 'ownerB';
    CompanyRouteService.uidSource = () => current;
    CompanyRouteService.meSource = () => users[current] == null ? null : UserModel.fromJson(users[current]!);
    CompanyRouteService.now = () => now;
    CompanyRouteService.random = Random(7);
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    for (final MapEntry<String, Map<String, dynamic>> u in users.entries) {
      await db.collection('users').doc(u.key).set(u.value);
    }
    await db.collection('regions').doc('qa_douala').set({
      'name': 'Douala',
      'companyRoutes': {'enabled': true, 'commissionType': 'percentage', 'commission': 10},
    });
    await db.collection('regions').doc('qa_off').set({'name': 'Off'});
    await db.collection('parcel_orders').doc('po_1').set(orderDoc('po_1'));
    await db.collection('parcel_orders').doc('po_cod').set(orderDoc('po_cod', {'payment_method': 'cod'}));
  });

  group('who sees the company routes (D21, spec 2.1)', () {
    test('an approved delivery company or a company\'s driver, in a region where they are on', () async {
      signIn('ownerA');
      expect(await CompanyRouteService.offeredToMe(asOwner: true), isTrue);
      expect(await CompanyRouteService.offeredToMe(asOwner: false), isFalse);
      signIn('drvB');
      expect(await CompanyRouteService.offeredToMe(asOwner: false), isTrue);
      expect(await CompanyRouteService.offeredToMe(asOwner: true), isFalse);
      signIn('ownerC');
      expect(await CompanyRouteService.offeredToMe(asOwner: true), isFalse);
      signIn('ownerOff');
      expect(await CompanyRouteService.offeredToMe(asOwner: true), isFalse);
      expect(CompanyRouteService.companyIdOf(UserModel.fromJson(users['drvB']!)), 'ownerB');
      signIn('ownerB');
      expect(CompanyRouteService.companyIdOf(UserModel.fromJson(users['ownerB']!)), 'ownerB');
    });
  });

  group('B publishes and closes its routes (spec 3.1)', () {
    CrRouteDraft draft({DateTime? departure}) =>
        CrRouteDraft(from: yaounde, to: douala, stopOvers: const [edea], departureAt: departure ?? now.add(const Duration(days: 1)), capacityKg: 100, pricePerKg: 500);

    test('stored as published, in its region and currency, without bookedKg; a retry with the same id changes nothing', () async {
      await CompanyRouteService.publishRoute(draft(), id: 'crr_1', regionId: 'qa_douala', currency: 'XAF');
      final Map<String, dynamic> r = (await db.collection(CrCollections.routes).doc('crr_1').get()).data()!;
      expect(r['ownerId'], 'ownerB');
      expect(r['regionId'], 'qa_douala');
      expect(r['currency'], 'XAF');
      expect(r['status'], 'published');
      expect(r['capacityKg'], 100);
      expect(r['pricePerKg'], 500);
      expect(r.containsKey('bookedKg'), isFalse);
      expect((r['stopOvers'] as List).single['name'], 'Edéa');
      await CompanyRouteService.publishRoute(
        draft(departure: now.add(const Duration(days: 2))),
        id: 'crr_1',
        regionId: 'qa_douala',
        currency: 'XAF',
      );
      expect(((await db.collection(CrCollections.routes).doc('crr_1').get()).data()!['departureAt'] as Timestamp).toDate(), now.add(const Duration(days: 1)));
      final List<CrRoute> mine = await CompanyRouteService.myRoutes().first;
      expect(mine.map((x) => x.id), ['crr_1']);
    });

    test('refused to an owner not approved, in a region where they are off, or for a problem of the form', () async {
      signIn('ownerC');
      expect(await refusal(() => CompanyRouteService.publishRoute(draft(), id: 'crr_c', regionId: 'qa_douala', currency: 'XAF')), 'Only approved delivery companies can publish routes.');
      signIn('ownerB');
      expect(await refusal(() => CompanyRouteService.publishRoute(draft(), id: 'crr_o', regionId: 'qa_off', currency: 'XAF')), 'Routes between companies are not offered in your region.');
      expect(
        await refusal(
          () => CompanyRouteService.publishRoute(
            draft(departure: now),
            id: 'crr_p',
            regionId: 'qa_douala',
            currency: 'XAF',
          ),
        ),
        'The departure must be later than now.',
      );
      expect((await db.collection(CrCollections.routes).get()).docs, isEmpty);
    });

    test('B cancels its route; completes it only once it left; nobody else changes it', () async {
      await putRoute('crr_b');
      signIn('ownerA');
      expect(await refusal(() => CompanyRouteService.setRouteStatus('crr_b', CrRouteStatus.cancelled)), 'This route changed meanwhile: check it again.');
      signIn('ownerB');
      expect(await refusal(() => CompanyRouteService.setRouteStatus('crr_b', CrRouteStatus.completed)), 'This route changed meanwhile: check it again.');
      await CompanyRouteService.setRouteStatus('crr_b', CrRouteStatus.cancelled);
      expect((await db.collection(CrCollections.routes).doc('crr_b').get()).data()!['status'], 'cancelled');
      await putRoute('crr_left', leaves: const Duration(hours: -2));
      await CompanyRouteService.setRouteStatus('crr_left', CrRouteStatus.completed);
      expect((await db.collection(CrCollections.routes).doc('crr_left').get()).data()!['status'], 'completed');
      expect(await refusal(() => CompanyRouteService.setRouteStatus('crr_gone', CrRouteStatus.cancelled)), 'This route no longer exists.');
    });
  });

  group('A hands an order over (spec 3.2)', () {
    test('the routes going its way: other approved companies\', published, in the region, with the room, soonest first', () async {
      await putRoute('crr_b');
      await putRoute('crr_b_soon', leaves: const Duration(hours: 5));
      await putRoute('crr_a', owner: 'ownerA');
      await putRoute('crr_c', owner: 'ownerC');
      await putRoute('crr_full', booked: 95);
      await putRoute('crr_other', region: 'qa_yaounde');
      await putRoute('crr_cancelled', status: 'cancelled');
      signIn('ownerA');
      final list = await CompanyRouteService.candidates(await order('po_1'), weightKg: 10, regionId: 'qa_douala');
      expect(list.map((x) => x.match.route.id), ['crr_b_soon', 'crr_b']);
      expect(CompanyRouteService.companyName(list.first.owner), 'Trans B');
      expect(list.first.match.pickupIndex, 0);
      expect(list.first.match.dropoffIndex, 2);
    });

    test('creates the request without any money field; once only; never a cash order, nor on a full route', () async {
      await putRoute('crr_b');
      await putRoute('crr_full', booked: 95);
      signIn('ownerA');
      final CrRoute r = CrRoute.fromJson((await db.collection(CrCollections.routes).doc('crr_b').get()).data()!);
      final String id = await CompanyRouteService.handOver(await order('po_1'), r, 10);
      expect(id, startsWith('crh_${now.millisecondsSinceEpoch}_'));
      final Map<String, dynamic> h = await handoverDoc(id);
      expect(h.keys.toSet(), {'id', 'orderId', 'routeId', 'fromOwnerId', 'toOwnerId', 'weightKg', 'status', 'createdAt', 'updatedAt'});
      expect(h['status'], 'requested');
      expect(h['toOwnerId'], 'ownerB');
      expect(h['orderId'], 'po_1');
      expect(await refusal(() async => CompanyRouteService.handOver(await order('po_1'), r, 10)), 'This order is already handed over.');
      expect(await refusal(() async => CompanyRouteService.handOver(await order('po_cod'), r, 10)), 'Orders paid in cash cannot be handed over.');
      final CrRoute full = CrRoute.fromJson((await db.collection(CrCollections.routes).doc('crr_full').get()).data()!);
      await db.collection('parcel_orders').doc('po_2').set(orderDoc('po_2'));
      expect(await refusal(() async => CompanyRouteService.handOver(await order('po_2'), full, 10)), 'This route no longer has room for the parcel, or has left.');
      expect(await refusal(() async => CompanyRouteService.handOver(await order('po_2'), r, 0)), 'Enter the parcel\'s weight in kg.');
      signIn('ownerC');
      expect(await refusal(() async => CompanyRouteService.handOver(await order('po_2'), r, 10)), 'Only approved delivery companies can hand orders over.');
      signIn('ownerB');
      expect(await refusal(() async => CompanyRouteService.handOver(await order('po_2'), r, 10)), 'Only your company\'s parcel orders can be handed over.');
    });

    test('A cancels until the parcel is collected; reads its wallet', () async {
      await putHandover('crh_req', status: 'requested', payment: null);
      await putHandover('crh_col', status: 'collected');
      signIn('ownerA');
      expect(await CompanyRouteService.walletBalance(), 20000);
      await CompanyRouteService.cancel('crh_req');
      expect((await handoverDoc('crh_req'))['status'], 'cancelled');
      expect(await refusal(() => CompanyRouteService.cancel('crh_col')), 'This handover can no longer be cancelled.');
      signIn('ownerB');
      await putHandover('crh_acc');
      expect(await refusal(() => CompanyRouteService.cancel('crh_acc')), 'This handover can no longer be cancelled.');
      signIn('ownerA');
      final List<CrHandover> sent = await CompanyRouteService.sent().first;
      expect(sent.map((h) => h.id), containsAll(['crh_req', 'crh_col', 'crh_acc']));
      expect(sent.first.isOpen, isTrue);
    });
  });

  group('B answers and chooses its driver (spec 3.3)', () {
    test('accept or refuse a request, once; only B', () async {
      await putHandover('crh_1', status: 'requested', payment: null);
      await putHandover('crh_2', status: 'requested', payment: null);
      signIn('ownerA');
      expect(await refusal(() => CompanyRouteService.answer('crh_1', accept: true)), 'This handover changed meanwhile: check it again.');
      signIn('ownerB');
      await CompanyRouteService.answer('crh_1', accept: true);
      await CompanyRouteService.answer('crh_2', accept: false);
      expect((await handoverDoc('crh_1'))['status'], 'accepted');
      expect((await handoverDoc('crh_2'))['status'], 'refused');
      expect((await handoverDoc('crh_1')).containsKey('paymentStatus'), isFalse);
      expect(await refusal(() => CompanyRouteService.answer('crh_1', accept: false)), 'This handover changed meanwhile: check it again.');
      final List<CrHandover> received = await CompanyRouteService.received().first;
      expect(received.map((h) => h.id).toSet(), {'crh_1', 'crh_2'});
    });

    test('one of its own drivers, once accepted', () async {
      await putHandover('crh_1');
      await putHandover('crh_req', status: 'requested', payment: null);
      final List<UserModel> drivers = await CompanyRouteService.myDrivers();
      expect(drivers.map((d) => d.id), ['drvB2', 'drvB']);
      await CompanyRouteService.assignDriver('crh_1', 'drvB');
      expect((await handoverDoc('crh_1'))['assignedDriverId'], 'drvB');
      expect(await refusal(() => CompanyRouteService.assignDriver('crh_1', 'drvA')), 'Choose one of your drivers.');
      expect(await refusal(() => CompanyRouteService.assignDriver('crh_req', 'drvB')), 'This handover changed meanwhile: check it again.');
    });
  });

  group('B\'s driver collects the parcel (spec 3.4)', () {
    test('a paid, accepted handover: the handover collected, the order the driver\'s with its "Collected" step', () async {
      await putHandover('crh_1', assigned: 'drvB');
      signIn('drvB');
      final CrHandover? h = await CompanyRouteService.handoverFor(await order('po_1'));
      expect(h!.id, 'crh_1');
      expect((await CompanyRouteService.toCollect().first).map((x) => x.id), ['crh_1']);
      await CompanyRouteService.collect('crh_1', 'po_1');
      final Map<String, dynamic> after = await handoverDoc('crh_1');
      expect(after['status'], 'collected');
      expect(after['collectedByDriverId'], 'drvB');
      expect(after['collectedAt'], isA<Timestamp>());
      final Map<String, dynamic> o = (await db.collection('parcel_orders').doc('po_1').get()).data()!;
      expect(o['driverId'], 'drvB');
      expect(o['driverID'], 'drvB');
      expect((o['driver'] as Map)['id'], 'drvB');
      expect(o['status'], 'In Transit');
      expect(o['parcelStatus'], 'Collected');
      expect(o['companyOwnerId'], 'ownerA');
      final Map event = (o['trackingEvents'] as List).single as Map;
      expect(event['status'], 'Collected');
      expect(event['role'], 'driver');
      expect(event['by'], 'drvB');
      expect(event['note'], 'Handed over to Trans B');
      expect(event['at'], Timestamp.fromDate(now));
      expect(await refusal(() => CompanyRouteService.collect('crh_1', 'po_1')), 'This parcel is already collected.');
    });

    test('not before Spideli holds the payment, not for another driver, not for another company', () async {
      await putHandover('crh_unpaid', payment: 'unpaid');
      signIn('drvB');
      expect(await refusal(() => CompanyRouteService.collect('crh_unpaid', 'po_1')), 'Wait until Spideli takes the payment (within 10 minutes), then scan again.');
      await putHandover('crh_other', assigned: 'drvB2');
      expect(await refusal(() => CompanyRouteService.collect('crh_other', 'po_1')), 'Your company chose another driver to collect this parcel.');
      signIn('drvA');
      await putHandover('crh_b');
      expect(await refusal(() => CompanyRouteService.collect('crh_b', 'po_1')), 'This parcel is not handed over to your company.');
      expect(await CompanyRouteService.handoverFor(await order('po_1')), isNull);
      final Map<String, dynamic> o = (await db.collection('parcel_orders').doc('po_1').get()).data()!;
      expect(o.containsKey('driverId'), isFalse);
      expect(o['trackingEvents'], isEmpty);
    });

    test('the scan is the proof (D20): a bare order id finds the parcel but says so; its label does not', () async {
      await db.collection('parcel_orders').doc('po_1').update({'trackingNumber': 'CR-0001'});
      final byId = await ParcelTrackingService.resolveScanDetailed('po_1');
      expect(byId.order?.id, 'po_1');
      expect(byId.byOrderId, isTrue);
      expect(await ParcelTrackingService.resolveScan('po_1', allowOrderId: false), isNull);
      final byLabel = await ParcelTrackingService.resolveScanDetailed('cr-0001');
      expect(byLabel.order?.id, 'po_1');
      expect(byLabel.byOrderId, isFalse);
      final byQr = await ParcelTrackingService.resolveScanDetailed('${ParcelTrackingService.qrPrefix}po_1');
      expect(byQr.order?.id, 'po_1');
      expect(byQr.byOrderId, isFalse);
      expect((await ParcelTrackingService.resolveScan('po_1'))?.id, 'po_1');
    });

    test('once handed over, the sending company\'s drivers no longer move the parcel; the carrying company\'s do', () async {
      final String Function() uid = TransactionGuard.uid;
      addTearDown(() {
        TransactionGuard.uid = uid;
        Constant.userModel = null;
      });
      ParcelOrderModel handed(String driverId) => ParcelOrderModel.fromJson(orderDoc('po_h', {
        'parcelStatus': null,
        'driverId': driverId,
        'companyHandoverId': 'crh_paid',
        'handedOverToOwnerId': 'ownerB',
      }));
      // A's driver: the rules refuse their updates, so no action is offered.
      TransactionGuard.uid = () => 'drvA';
      Constant.userModel = UserModel.fromJson(users['drvA']!);
      final ParcelNextActions forA = ParcelTrackingService.nextActions(handed('drvA'));
      expect(forA.statuses, isEmpty);
      expect(forA.reason, 'This parcel was handed over to another company.');
      // A's owner too.
      TransactionGuard.uid = () => 'ownerA';
      Constant.userModel = UserModel.fromJson(users['ownerA']!);
      expect(ParcelTrackingService.nextActions(handed('drvA')).reason, 'This parcel was handed over to another company.');
      // B's driver: not B's yet before collecting (the collect card takes
      // over), then carries it on as any parcel.
      TransactionGuard.uid = () => 'drvB';
      Constant.userModel = UserModel.fromJson(users['drvB']!);
      expect(ParcelTrackingService.nextActions(handed('drvA')).reason, 'This parcel is not assigned to you or your company.');
      expect(ParcelTrackingService.nextActions(handed('drvB')).statuses, isNotEmpty);
      // An order nobody handed over: A's driver moves it as before.
      TransactionGuard.uid = () => 'drvA';
      Constant.userModel = UserModel.fromJson(users['drvA']!);
      expect(ParcelTrackingService.nextActions(ParcelOrderModel.fromJson(orderDoc('po_own', {'parcelStatus': null, 'driverId': 'drvA'}))).statuses, isNotEmpty);
    });

    test('the home card\'s Pick up and Deliver give the handover as the reason, not a refused write (AVD, 11 Dec 2026)', () async {
      final String Function() uid = TransactionGuard.uid;
      addTearDown(() {
        TransactionGuard.uid = uid;
        Constant.userModel = null;
      });
      TransactionGuard.uid = () => 'drvA';
      Constant.userModel = UserModel.fromJson(users['drvA']!);
      await db.collection('parcel_orders').doc('po_1').update({'driverId': 'drvA', 'companyHandoverId': 'crh_paid', 'handedOverToOwnerId': 'ownerB'});
      // The list's copy is older than the handover: the live order says so.
      final ParcelOrderModel stale = ParcelOrderModel.fromJson(orderDoc('po_1', {'driverId': 'drvA'}));
      expect(ParcelTrackingService.handedOverElsewhere(stale), isFalse);
      expect(await ParcelTrackingService.onLegacyPickup(stale), 'This parcel was handed over to another company.');
      expect((await order('po_1')).status, 'Driver Accepted');
      final ParcelOrderModel fresh = await order('po_1');
      expect(ParcelTrackingService.handedOverElsewhere(fresh), isTrue);
      expect(await ParcelTrackingService.onLegacyPickup(fresh), 'This parcel was handed over to another company.');
      await expectLater(ParcelTrackingService.prepareLegacyDeliver(stale), throwsA('This parcel was handed over to another company.'));
      // The carrying company's driver is not refused for that reason.
      TransactionGuard.uid = () => 'drvB';
      Constant.userModel = UserModel.fromJson(users['drvB']!);
      expect(ParcelTrackingService.handedOverElsewhere(fresh), isFalse);
    });

    test('the handover the order names once paid is found first', () async {
      await putHandover('crh_old', status: 'refused', payment: null);
      await putHandover('crh_paid');
      await db.collection('parcel_orders').doc('po_1').update({'companyHandoverId': 'crh_paid', 'handedOverToOwnerId': 'ownerB'});
      signIn('drvB');
      expect((await CompanyRouteService.handoverFor(await order('po_1')))!.id, 'crh_paid');
    });
  });
}
