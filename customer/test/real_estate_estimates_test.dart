import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/screen_ui/real_estate/my_property_requests_screen.dart';
import 'package:customer/screen_ui/real_estate/property_details_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Spideli Real Estate, the paid estimates (APP-SPEC-RE3-PAID-ESTIMATE 3.1,
/// RE3b 3.1): My property requests and the wallet history show what the
/// website's server wrote; the app never cancels an estimate.
void main() {
  setUpAll(FakeFirebaseFirestore.new);

  late FakeFirebaseFirestore db;
  final DateTime paid = DateTime(2026, 12, 9, 9);

  Map<String, dynamic> estimate(String id, {String status = 'new', String payment = 'paid', Map<String, dynamic>? answer, List<String> photos = const [], int daysAgo = 0}) => {
        'id': id,
        'kind': 'estimate',
        'propertyId': '',
        'ownerId': '',
        'agentId': '',
        'agencyId': 'ag_1',
        'clientId': 'alice',
        'sectionId': 'sec_re',
        'regionId': 'reg_none',
        'currency': 'XAF',
        'message': 'New roof in 2024.',
        'estimateOf': {'typeId': 'house', 'city': 'Douala', 'address': 'Rue Kitchener', 'area': 150.5, 'landArea': 300, 'bedrooms': 3, 'photos': photos},
        'price': 25000,
        'commission': 2500,
        'agencyEarning': 22500,
        'paymentStatus': payment,
        'paidAt': Timestamp.fromDate(paid),
        'answerBy': Timestamp.fromDate(paid.add(const Duration(days: 7))),
        'status': status,
        'source': 'website',
        'createdAt': Timestamp.fromDate(paid.subtract(Duration(days: daysAgo))),
        'updatedAt': Timestamp.fromDate(paid),
        'answer': ?answer,
      };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    RealEstateService.uidSource = () => 'alice';
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    await db.collection('re_agencies').doc('ag_1').set({'id': 'ag_1', 'name': 'Douala Immo'});
    await db.collection('re_property_types').doc('house').set({'id': 'house', 'names': {'en': 'House'}, 'order': 1, 'isActive': true});
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), home: const MyPropertyRequestsScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('held by Spideli: the agency, the place, what it is, the price paid, the deadline; no Cancel; other photo links ignored', (tester) async {
    await db.collection('re_requests').doc('rer_e1').set(estimate('rer_e1', photos: ['https://example.com/a.jpg', 'http://firebasestorage.googleapis.com/v0/b/b/o/a.jpg']));
    await pump(tester);
    expect(find.text('Estimate by Douala Immo'), findsOneWidget);
    expect(find.text('Rue Kitchener, Douala'), findsOneWidget);
    expect(find.text('House · 150.5 m² · 300 m² of land · 3 bedrooms'), findsOneWidget);
    expect(find.text('Estimate'), findsOneWidget, reason: 'the kind');
    expect(find.text('Waiting for an answer'), findsOneWidget);
    expect(find.textContaining('25,000 XAF', findRichText: true), findsOneWidget);
    expect(find.text('Held by Spideli until the answer'), findsOneWidget);
    expect(find.text('The agency answers by 16 Dec 2026, 09:00'), findsOneWidget);
    expect(find.textContaining('New roof in 2024.', findRichText: true), findsOneWidget);
    expect(find.text('Cancel the request'), findsNothing);
    expect(find.byKey(const Key('re_estimate_photo_rer_e1_0')), findsNothing, reason: 'not Firebase Storage links');
  });

  testWidgets('done: the range and its text, paid to the agency; refused: the reason, refunded; expired: refunded', (tester) async {
    await db.collection('re_requests').doc('rer_e2').set(estimate('rer_e2', status: 'done', payment: 'settled', answer: {'text': 'Good condition.', 'estimateMin': 52000000, 'estimateMax': 45000000, 'by': 'agency:a'}));
    await db.collection('re_requests').doc('rer_e3').set(estimate('rer_e3', status: 'refused', payment: 'refunded', answer: {'text': 'Outside our district.', 'by': 'agency:a'}, daysAgo: 1));
    await db.collection('re_requests').doc('rer_e4').set(estimate('rer_e4', status: 'expired', payment: 'refunded', daysAgo: 2));
    await pump(tester);
    expect(find.text('Estimate by Douala Immo'), findsNWidgets(3));
    expect(find.text("The agency's estimate"), findsOneWidget);
    expect(find.text('45,000,000 XAF – 52,000,000 XAF'), findsOneWidget, reason: 'lower first');
    expect(find.text('Good condition.'), findsOneWidget);
    expect(find.text('Paid to the agency'), findsOneWidget);
    expect(find.text("The agency's answer"), findsOneWidget);
    expect(find.text('Outside our district.'), findsOneWidget);
    expect(find.text('Refunded to your wallet'), findsNWidgets(2));
    expect(find.text('No answer in time (refunded)'), findsOneWidget);
    expect(find.textContaining('The agency answers by'), findsNothing);
    expect(find.text('Cancel the request'), findsNothing);
  });

  test('an estimate is never cancelled from the app, even while new', () async {
    await db.collection('re_requests').doc('rer_e1').set(estimate('rer_e1'));
    await expectLater(RealEstateService.cancelRequest('rer_e1'), throwsA(isA<StateError>().having((e) => e.message, 'message', 'not_new')));
    expect((await db.collection('re_requests').doc('rer_e1').get()).data()!['status'], 'new');
  });

  test('the wallet lines (RE3 2.3): titled; a tap opens the requests, except the agency\'s share', () {
    WalletTransactionModel line(String id, {required bool credit, required String note, String user = 'user'}) =>
        WalletTransactionModel.fromJson({'id': id, 'order_id': 'rer_1', 'isTopUp': credit, 'note': note, 'transactionUser': user, 'amount': 25000});
    final pay = line('rer_1_c', credit: false, note: 'Real Estate estimate');
    final refund = line('rer_1_r', credit: true, note: 'Real Estate estimate refund (late)');
    final share = line('rer_1_a', credit: true, note: 'Real Estate estimate payment', user: 'agency');
    expect(ReWalletLine.titleKey(pay), 'Real Estate estimate');
    expect(ReWalletLine.titleKey(refund), 'Real Estate estimate refunded');
    expect(ReWalletLine.titleKey(share), 'Real Estate estimate payment');
    expect([pay, refund, share].map(ReWalletLine.opensRequests), [true, true, false]);
    final other = WalletTransactionModel.fromJson({'id': 'w1', 'order_id': 'ord_1', 'isTopUp': true, 'note': 'Wallet Top-up', 'amount': 1});
    expect(ReWalletLine.titleKey(other), isNull);
    expect(ReWalletLine.opensRequests(other), isFalse);
  });

  testWidgets('the full-size photo: Back and the counter are white on the black viewer, with the app theme', (tester) async {
    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      home: Builder(builder: (context) => TextButton(onPressed: () => Get.to(() => const RePhotoViewer(photos: [])), child: const Text('open'))),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // The theme's app bar draws dark icons and text: they were near-black on black.
    expect(IconTheme.of(tester.element(find.byIcon(Icons.arrow_back))).color, Colors.white);
    expect(DefaultTextStyle.of(tester.element(find.text('1/0'))).style.color, Colors.white);
    expect(tester.widget<AppBar>(find.byType(AppBar)).systemOverlayStyle, SystemUiOverlayStyle.light, reason: 'light status bar icons');
  });

  test('an amount whose region is not known: whole for XAF, 2 decimals otherwise (RE3 2.1)', () {
    expect(reMoney(25000, regionId: 'reg_none', currency: 'XAF'), '25,000 XAF');
    expect(reMoney(1234.5, regionId: 'reg_none', currency: 'EUR'), '1,234.50 EUR');
  });

  test('every word of the estimates is in English, French and Arabic', () {
    const List<String> keys = [
      're_kind_estimate',
      'Estimate by @agency',
      '@area m² of land',
      'Photos of the property',
      'Price paid',
      'Held by Spideli until the answer',
      'Refunded to your wallet',
      'Paid to the agency',
      'The agency answers by @date',
      "The agency's estimate",
      "The agency's answer",
      '@min – @max',
      'No answer in time (refunded)',
      ReWalletLine.paymentKey,
      ReWalletLine.refundKey,
      ReWalletLine.earningKey,
    ];
    for (final k in keys) {
      for (final MapEntry<String, Map<String, String>> m in const {'en': enUS, 'fr': frFR, 'ar': arAR}.entries) {
        expect(m.value[k]?.trim(), isNotEmpty, reason: '${m.key}: $k');
      }
    }
  });
}
