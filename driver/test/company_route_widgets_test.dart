import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/app/company_routes/company_route_widgets.dart';
import 'package:driver/app/company_routes/handovers_screen.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/services/localization_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4),
/// the Driver app's cards: what company A reads of its handover (what was
/// taken from its wallet, the payment failure) and cancels, what company B
/// accepts, and the card of the scan result that lets B's driver collect.
void main() {
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 10, 9);
  late FakeFirebaseFirestore db;
  late String current;

  final Map<String, Map<String, dynamic>> users = {
    'ownerA': {'id': 'ownerA', 'isOwner': true, 'isDocumentVerify': true, 'regionId': 'qa_douala', 'companyName': 'Trans A'},
    'ownerB': {'id': 'ownerB', 'isOwner': true, 'isDocumentVerify': true, 'regionId': 'qa_douala', 'companyName': 'Trans B'},
    'drvB': {'id': 'drvB', 'isOwner': false, 'ownerId': 'ownerB', 'firstName': 'Bob', 'lastName': 'B'},
  };

  Map<String, dynamic> handoverJson({String status = 'accepted', String? payment = 'paid'}) => {
    'id': 'crh_1',
    'orderId': 'po_1',
    'routeId': 'crr_1',
    'fromOwnerId': 'ownerA',
    'toOwnerId': 'ownerB',
    'weightKg': 10,
    'status': status,
    'paymentStatus': ?payment,
    if (payment == 'paid') 'price': 5000,
    'currency': 'XAF',
    'createdAt': Timestamp.fromDate(now),
  };

  Future<CrHandover> putHandover({String status = 'accepted', String? payment = 'paid'}) async {
    await db.collection(CrCollections.handovers).doc('crh_1').set(handoverJson(status: status, payment: payment));
    return CrHandover.fromJson(handoverJson(status: status, payment: payment));
  }

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    current = 'ownerA';
    CompanyRouteService.uidSource = () => current;
    CompanyRouteService.meSource = () => UserModel.fromJson(users[current]!);
    CompanyRouteService.now = () => now;
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    crClearCaches();
    EasyLoading.instance.animationDuration = Duration.zero;
    for (final MapEntry<String, Map<String, dynamic>> u in users.entries) {
      await db.collection('users').doc(u.key).set(u.value);
    }
    await db.collection('parcel_orders').doc('po_1').set({'id': 'po_1', 'companyOwnerId': 'ownerA', 'status': 'Driver Accepted', 'parcelStatus': 'Paid'});
    Constant.userModel = UserModel.fromJson(users['ownerA']!);
  });

  tearDown(() => Constant.userModel = null);

  Widget host(Widget child, {Locale locale = const Locale('en', 'US')}) => GetMaterialApp(
    debugShowCheckedModeBanner: false,
    theme: DsTheme.light(),
    translations: LocalizationService(),
    locale: locale,
    fallbackLocale: const Locale('en', 'US'),
    builder: EasyLoading.init(),
    home: Scaffold(
      body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child),
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // The last toast runs out before the test ends.
  Future<void> finish(WidgetTester tester) async {
    await settle(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('A reads what Spideli took from its wallet, and cancels before the parcel is collected', (tester) async {
    final CrHandover h = await putHandover();
    await tester.pumpWidget(host(CrSentCard(handover: h)));
    await settle(tester);
    expect(find.text('Paid'), findsOneWidget);
    expect(find.text('To Trans B'), findsOneWidget);
    expect(find.text('Paid from your wallet: 5,000 XAF'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cr_cancel_crh_1')));
    await settle(tester);
    expect(find.text('Cancel this handover?'), findsOneWidget);
    await tester.tap(find.text('Cancel the handover').last);
    await settle(tester);
    expect((await db.collection(CrCollections.handovers).doc('crh_1').get()).data()!['status'], 'cancelled');
    await finish(tester);
  });

  testWidgets('A whose wallet was too low reads how to go on, and has nothing to cancel', (tester) async {
    final CrHandover h = await putHandover(status: 'payment_failed', payment: null);
    await tester.pumpWidget(host(CrSentCard(handover: h)));
    await settle(tester);
    expect(find.text('Payment failed'), findsOneWidget);
    expect(find.text('Your wallet was too low. Top up your wallet and hand the order over again.'), findsOneWidget);
    expect(find.byKey(const Key('cr_cancel_crh_1')), findsNothing);
    await finish(tester);
  });

  testWidgets('B accepts a request, knowing its price and earning (spec 3.3)', (tester) async {
    current = 'ownerB';
    await db.collection(CrCollections.routes).doc('crr_1').set({
      'id': 'crr_1',
      'ownerId': 'ownerB',
      'regionId': 'qa_douala',
      'currency': 'XAF',
      'from': {'name': 'Yaoundé', 'latitude': 3.848, 'longitude': 11.5021},
      'to': {'name': 'Douala', 'latitude': 4.0511, 'longitude': 9.7679},
      'stopOvers': [],
      'departureAt': Timestamp.fromDate(now.add(const Duration(days: 1))),
      'capacityKg': 100,
      'pricePerKg': 500,
      'status': 'published',
    });
    await db.collection('regions').doc('qa_douala').set({
      'companyRoutes': {'enabled': true, 'commissionType': 'percentage', 'commission': 10},
    });
    final CrHandover h = await putHandover(status: 'requested', payment: null);
    await tester.pumpWidget(host(CrReceivedCard(handover: h)));
    await settle(tester);
    expect(find.text('From Trans A'), findsOneWidget);
    // Not priced by the server yet: the route's price for 10 kg, less 10 %.
    expect(find.text('Price'), findsOneWidget);
    expect(find.text('5,000 XAF'), findsOneWidget);
    expect(find.text('Your earning'), findsOneWidget);
    expect(find.text('4,500 XAF'), findsOneWidget);
    expect(find.text('Accept or refuse this parcel.'), findsOneWidget);
    expect(find.byKey(const Key('cr_refuse_crh_1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cr_accept_crh_1')));
    await settle(tester);
    expect(find.text('Accept this parcel?'), findsOneWidget);
    await tester.tap(find.text('Accept').last);
    await settle(tester);
    expect((await db.collection(CrCollections.handovers).doc('crh_1').get()).data()!['status'], 'accepted');
    await finish(tester);
  });

  testWidgets('B\'s driver: why not yet, the slide once paid, and the usual line without a handover', (tester) async {
    current = 'drvB';
    final ParcelOrderModel o = ParcelOrderModel.fromJson({'id': 'po_1', 'companyOwnerId': 'ownerA', 'status': 'Driver Accepted'});
    Widget card() => CrCollectCard(key: UniqueKey(), order: o, onCollected: (_) {}, fallback: const Text('not yours'));

    await tester.pumpWidget(host(card()));
    await settle(tester);
    expect(find.text('not yours'), findsOneWidget);

    await putHandover(payment: 'unpaid');
    await tester.pumpWidget(host(card()));
    await settle(tester);
    expect(find.text('Wait until Spideli takes the payment (within 10 minutes), then scan again.'), findsOneWidget);
    expect(find.text('From Trans A'), findsOneWidget);

    await putHandover();
    await tester.pumpWidget(host(card()));
    await settle(tester);
    expect(find.byKey(const Key('cr_collect_slide')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a route card: the room booked and free, the price per kg', (tester) async {
    final CrRoute r = CrRoute(
      id: 'crr_1',
      ownerId: 'ownerB',
      regionId: 'qa_douala',
      currency: 'XAF',
      from: const CrPoint(name: 'Yaoundé', latitude: 3.848, longitude: 11.5021),
      to: const CrPoint(name: 'Douala', latitude: 4.0511, longitude: 9.7679),
      stopOvers: const [CrPoint(name: 'Edéa', latitude: 3.8, longitude: 10.1333)],
      departureAt: now.add(const Duration(days: 1)),
      capacityKg: 100,
      pricePerKg: 500,
      bookedKg: 10,
      status: 'published',
    );
    await tester.pumpWidget(host(CrRouteCard(route: r)));
    await settle(tester);
    expect(find.text('Yaoundé → Douala'), findsOneWidget);
    expect(find.text('1 stop-over'), findsOneWidget);
    expect(find.text('Published'), findsOneWidget);
    expect(find.text('500 XAF / kg'), findsOneWidget);
    expect(find.text('10 of 100 kg booked · 90 kg free'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('in French', (tester) async {
    final CrHandover h = await putHandover();
    await tester.pumpWidget(host(CrSentCard(handover: h), locale: const Locale('fr')));
    await settle(tester);
    expect(find.text('Payé'), findsOneWidget);
    expect(find.text('À Trans B'), findsOneWidget);
    expect(find.textContaining('Payé depuis votre portefeuille : '), findsOneWidget);
    expect(find.text('Annuler le transfert'), findsOneWidget);
    await finish(tester);
  });
}
