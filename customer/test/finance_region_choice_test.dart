import 'dart:async';

import 'package:customer/screen_ui/finance/finance_region_gate.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Changing the Region on Spideli Finance's Profile tab (client point 97): the
/// customer can choose any published region, wherever they are, and the wallet
/// and the currency follow it. A region without Finance says so.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    final db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    await db.collection('currencies').doc('xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
    await db.collection('currencies').doc('inr').set({'id': 'inr', 'code': 'INR', 'name': 'Rupee', 'symbol': 'Rs', 'isActive': true});
    Future<void> region(String id, String name, String currency, {bool finance = true, bool publish = true}) =>
        db.collection('regions').doc(id).set({'id': id, 'name': name, 'currencyId': currency, 'financeEnabled': finance, 'publish': publish});
    await region('yaounde', 'Yaounde', 'xaf');
    await region('india', 'India', 'inr');
    await region('cameroun', 'Cameroun', 'xaf', finance: false);
    await region('old', 'Old region', 'xaf', publish: false);
    await RegionService.ensureLoaded(force: true);
    await FinanceRegion.choose(null);
  });

  test('every published region can be chosen, by name', () {
    expect(FinanceRegion.regions.map((r) => r.id), ['cameroun', 'india', 'yaounde']);
  });

  test('the chosen region applies wherever the customer is, and its currency with it', () async {
    await FinanceRegion.choose('india');
    final pick = await FinanceRegion.current();
    expect(pick.status, FinanceRegionStatus.ready);
    expect(pick.regionId, 'india');
    expect(FinanceRegion.currency, 'INR');
    await FinanceRegion.choose('yaounde');
    expect((await FinanceRegion.current()).regionId, 'yaounde');
    expect(FinanceRegion.currency, 'XAF');
  });

  test('the open screens are told, once per real change', () async {
    await FinanceRegion.choose('yaounde');
    int told = 0;
    final StreamSubscription<void> sub = FinanceRegion.changes.listen((_) => told++);
    await FinanceRegion.choose('india');
    await Future<void>.delayed(Duration.zero);
    expect(told, 1);
    await FinanceRegion.choose('india');
    await Future<void>.delayed(Duration.zero);
    expect(told, 1);
    await sub.cancel();
  });

  test('the wallet shown follows: none yet in the new currency, and the old one keeps its money', () async {
    final wallets = [
      {'currency': 'XAF', 'balance': 500000},
    ];
    await FinanceRegion.choose('india');
    expect(FinanceRegionRules.walletShown(wallets, regionCurrency: FinanceRegion.currency), isNull);
    expect(FinanceRegionRules.emptyCurrency(regionCurrency: FinanceRegion.currency), 'INR');
    await FinanceRegion.choose('yaounde');
    expect(FinanceRegionRules.walletShown(wallets, regionCurrency: FinanceRegion.currency), wallets.first);
  });

  test('a region without Finance is not offered, and shows no old wallet', () async {
    await FinanceRegion.choose('cameroun');
    final pick = await FinanceRegion.current();
    expect(pick.status, FinanceRegionStatus.notOffered);
    expect(pick.regionId, isNull);
    expect(FinanceRegion.chosenId, 'cameroun');
  });

  test('a chosen region that is no longer published is forgotten', () async {
    await FinanceRegion.choose('old');
    expect(FinanceRegion.chosenId, isNull);
  });

  group('on the Profile tab', () {
    Future<void> pumpTile(WidgetTester tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold(body: FinanceRegionTile())));
      await tester.pumpAndSettle();
    }

    testWidgets('the Region row opens the choice, and shows the region chosen', (tester) async {
      await tester.runAsync(() => FinanceRegion.choose('yaounde'));
      await pumpTile(tester);
      expect(find.text('Yaounde · XAF'), findsOneWidget);

      await tester.tap(find.text('Region'));
      await tester.pumpAndSettle();
      expect(find.text('Use my location'), findsOneWidget);
      expect(find.text('India'), findsOneWidget);
      expect(find.text('INR'), findsOneWidget);
      expect(find.text('XAF · Spideli Finance is not available'), findsOneWidget);
      expect(find.text('Old region'), findsNothing);

      await tester.tap(find.text('India'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pumpAndSettle();
      expect(find.text('India · INR'), findsOneWidget);
      expect(FinanceRegion.chosenId, 'india');
    });

    testWidgets('where a region has no Finance, another one can still be chosen', (tester) async {
      await tester.pumpWidget(
        GetMaterialApp(home: FinanceRegionUnavailable(pick: const FinanceRegionPick.notOffered(), onRetry: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.text('Spideli Finance is not available in this region.'), findsOneWidget);
      expect(find.text('Change region'), findsOneWidget);

      await tester.tap(find.text('Change region'));
      await tester.pumpAndSettle();
      expect(find.text('Yaounde'), findsOneWidget);
    });
  });
}
