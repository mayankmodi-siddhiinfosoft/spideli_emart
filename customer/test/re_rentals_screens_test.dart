import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/real_estate_records.dart';
import 'package:customer/screen_ui/real_estate/my_rentals_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/screen_ui/real_estate/re_records_widgets.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/re_rentals_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Spideli Real Estate RE5 in the Customer app: My rentals (3.1), the lease
/// waiting for the tenant (3.2), and where a rent push opens (3.5). The
/// local emulators send no push, so the tap is checked here.
void main() {
  setUpAll(FakeFirebaseFirestore.new);

  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 11, 10);

  Map<String, dynamic> lease(String status, {String title = 'Villa Akwa', int day = 5}) => {
        'propertyId': 'p1',
        'propertyTitle': title,
        'ownerId': 'own',
        'agencyId': '',
        'tenantId': 'ten',
        'tenantName': 'Amina',
        'sectionId': 'sec',
        'regionId': 'dla',
        'currency': 'XAF',
        'rent': 100000,
        'charges': 10000,
        'deposit': 200000,
        'dueDay': day,
        'startDate': Timestamp.fromDate(DateTime.utc(2026, 9)),
        'endDate': null,
        'document': {'url': 'https://example.invalid/lease.pdf'},
        'status': status,
        'createdAt': Timestamp.fromDate(now.subtract(const Duration(days: 1))),
      };

  Map<String, dynamic> rent(String leaseId, String period, String status) => {
        'leaseId': leaseId,
        'period': period,
        'propertyId': 'p1',
        'propertyTitle': 'Villa Akwa',
        'ownerId': 'own',
        'tenantId': 'ten',
        'sectionId': 'sec',
        'regionId': 'dla',
        'amount': 110000,
        'currency': 'XAF',
        'status': status,
      };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    ReRentalsService.uidSource = () => 'ten';
    ReRentalsService.now = () => now;
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: home));
    await frames(tester);
  }

  testWidgets('My rentals: the lease waiting for the tenant first, then the one with a late rent, and the button each needs', (tester) async {
    await db.collection(ReCollections.leases).doc('l_active').set(lease('active', title: 'Office floor'));
    await db.collection(ReCollections.leases).doc('l_wait').set(lease('pending', title: 'Flat in Akwa'));
    await db.collection(ReCollections.leases).doc('l_done').set(lease('ended', title: 'Old studio'));
    await db.collection(ReCollections.rents).doc('l_active_2026-11').set(rent('l_active', '2026-11', 'late'));
    await db.collection(ReCollections.rents).doc('l_active_2026-12').set(rent('l_active', '2026-12', 'declared'));
    await open(tester, const MyRentalsScreen());

    expect(find.byKey(const Key('re_rental_review_l_wait')), findsOneWidget);
    expect(find.byKey(const Key('re_rental_pay_l_active')), findsOneWidget);
    expect(find.byKey(const Key('re_rental_view_l_done')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('re_rental_late_l_active')), matching: find.text('1 late rent(s)')), findsOneWidget);
    expect(tester.getTopLeft(find.text('Flat in Akwa')).dy, lessThan(tester.getTopLeft(find.text('Office floor')).dy), reason: 'the lease waiting for an answer first');
    expect(find.text('110,000 XAF each month, due on day 5').evaluate().isNotEmpty || find.textContaining('due on day 5').evaluate().isNotEmpty, isTrue);
  });

  testWidgets('a lease waiting for the tenant: the terms, the deposit paid outside Spideli, Accept and Refuse', (tester) async {
    await db.collection(ReCollections.leases).doc('l_wait').set(lease('pending'));
    await open(tester, const RentalLeaseScreen(leaseId: 'l_wait'));

    expect(find.byKey(const Key('re_lease_waiting')), findsOneWidget);
    expect(find.byKey(const Key('re_lease_accept')), findsOneWidget);
    expect(find.byKey(const Key('re_lease_refuse')), findsOneWidget);
    expect(find.byKey(const Key('re_lease_document')), findsOneWidget);
    expect(find.textContaining('not through Spideli'), findsOneWidget);
    expect(find.text('No end date'), findsOneWidget);
    expect(find.byKey(const Key('re_lease_report')), findsNothing, reason: 'a report needs an active lease');
  });

  test('in Arabic, what someone wrote keeps its own order: each line in its own isolate', () {
    addTearDown(() => Get.locale = const Locale('en', 'US'));
    Get.locale = const Locale('fr', 'FR');
    expect(reIso('The tenant moves out.'), 'The tenant moves out.');
    Get.locale = const Locale('ar');
    expect(reIso('The tenant moves out.'), '\u2068The tenant moves out.\u2069');
    expect(reIso('Line one.\nLine two.'), '\u2068Line one.\u2069\n\u2068Line two.\u2069');
    expect(reIso(''), '');
    // A unit's facts: '85 m²' in its own isolate, or 'm² · 3' ran together ('85 3 · m²' on the AVD).
    const RePresaleUnit unit = RePresaleUnit(id: 'u1', area: 85, bedrooms: 3);
    expect(reUnitFacts(unit, 'Apartment'), '\u2068Apartment\u2069 · \u206885 m²\u2069 · 3 bedroom(s)');
    Get.locale = const Locale('fr', 'FR');
    expect(reUnitFacts(unit, 'Apartment'), 'Apartment · 85 m² · 3 bedroom(s)');
  });

  testWidgets('in Arabic, a label ending in a Latin word keeps to itself: the amount does not run into it', (tester) async {
    addTearDown(() => Get.locale = const Locale('en', 'US'));
    Get.locale = const Locale('ar');
    await tester.pumpWidget(MaterialApp(
      theme: DsTheme.light(),
      home: const Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: ReLabelled('عمولة Spideli', '1000 FCFA'))),
    ));
    String shown() => tester.widget<RichText>(find.descendant(of: find.byType(ReLabelled), matching: find.byType(RichText))).text.toPlainText();
    expect(shown(), '\u2068عمولة Spideli\u2069: 1000 FCFA');
    Get.locale = const Locale('fr', 'FR');
    await tester.pumpWidget(MaterialApp(theme: DsTheme.light(), home: const Scaffold(body: ReLabelled('Commission de Spideli', '1000 FCFA'))));
    expect(shown(), 'Commission de Spideli: 1000 FCFA');
  });

  testWidgets('an ended lease says when it ended, and why when there is a reason', (tester) async {
    await db.collection(ReCollections.leases).doc('l_end').set({...lease('ended'), 'endedAt': Timestamp.fromDate(DateTime(2026, 12, 11, 9, 32)), 'endReason': 'The tenant moves out.'});
    await db.collection(ReCollections.leases).doc('l_end2').set({...lease('ended'), 'endedAt': Timestamp.fromDate(DateTime(2026, 12, 11, 9, 32))});
    await open(tester, const RentalLeaseScreen(leaseId: 'l_end'));
    expect(find.text('Lease ended on 11 Dec 2026'), findsOneWidget);
    expect(find.text('The tenant moves out.'), findsOneWidget);
    expect(find.byKey(const Key('re_lease_accept')), findsNothing);

    await open(tester, const RentalLeaseScreen(leaseId: 'l_end2'));
    expect(find.text('Lease ended on 11 Dec 2026'), findsOneWidget);
  });

  testWidgets('F65: the rent page ends with Spideli\'s signature once the rent is paid, not while it is to pay', (tester) async {
    ReceiptSignature.db = () => db;
    ReceiptSignature.last = ReceiptSignature.none;
    addTearDown(() {
      ReceiptSignature.db = () => FirebaseFirestore.instance;
      ReceiptSignature.last = ReceiptSignature.none;
    });
    await db.doc(ReceiptSignature.path).set({'enabled': true, 'name': 'Spideli SA', 'title': 'Direction'});
    await db.collection(ReCollections.leases).doc('l1').set(lease('active'));
    await db.collection(ReCollections.rents).doc('l1_2026-12').set(rent('l1', '2026-12', 'due'));
    await open(tester, const RentalRentScreen(rentId: 'l1_2026-12'));
    expect(find.byKey(const Key('re_rent_pay_spideli')), findsOneWidget);
    expect(find.text('Spideli SA'), findsNothing, reason: 'a rent to pay is no receipt');
    // Paid on the website while the page is open: the page becomes its receipt.
    await db.collection(ReCollections.rents).doc('l1_2026-12').update({'status': 'paid'});
    await frames(tester);
    expect(find.byKey(const Key('re_rent_pay_spideli')), findsNothing);
    expect((find.text('Spideli SA').evaluate().length, find.text('Direction').evaluate().length), (1, 1));
    expect(tester.getRect(find.text('Spideli SA')).top, greaterThan(tester.getRect(find.byKey(const Key('re_rent_amount'))).bottom));
  });

  testWidgets('a rent push opens the rent while it is to pay', (tester) async {
    await db.collection(ReCollections.leases).doc('l1').set(lease('active'));
    await db.collection(ReCollections.rents).doc('l1_2026-12').set(rent('l1', '2026-12', 'late'));
    await open(tester, const Scaffold(body: Text('home')));
    unawaited(openRentFromPush(rentId: 'l1_2026-12', leaseId: 'l1'));
    await frames(tester);
    expect(find.byType(RentalRentScreen), findsOneWidget);
    expect(find.byKey(const Key('re_rent_pay_spideli')), findsOneWidget);
    expect(find.byKey(const Key('re_rent_declare')), findsOneWidget);
  });

  testWidgets('a rent push opens the lease once the rent is paid, or when the rent is gone', (tester) async {
    await db.collection(ReCollections.leases).doc('l1').set(lease('active'));
    await db.collection(ReCollections.rents).doc('l1_2026-11').set(rent('l1', '2026-11', 'paid'));
    await open(tester, const Scaffold(body: Text('home')));
    unawaited(openRentFromPush(rentId: 'l1_2026-11', leaseId: 'l1'));
    await frames(tester);
    expect(find.byType(RentalRentScreen), findsNothing);
    expect(find.byType(RentalLeaseScreen), findsOneWidget);

    Get.back();
    await frames(tester);
    unawaited(openRentFromPush(rentId: 'missing', leaseId: 'l1'));
    await frames(tester);
    expect(find.byType(RentalLeaseScreen), findsOneWidget);

    Get.back();
    await frames(tester);
    unawaited(openRentFromPush(rentId: 'missing', leaseId: ''));
    await frames(tester);
    expect(find.byType(MyRentalsScreen), findsOneWidget);
  });
}
