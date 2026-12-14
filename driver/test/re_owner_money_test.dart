import 'package:driver/app/real_estate_owner/re_owner_projects_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Spideli Real Estate (module spec 2): an amount in its currency's decimals
/// when the region's currency is not known to the app.
void main() {
  test('whole numbers for XAF, XOF, GNF and RWF, 2 decimals otherwise', () {
    expect(reOwnerMoney(175000, regionId: 'reg_none', currency: 'XAF'), '175,000 XAF');
    expect(reOwnerMoney(1234.5, regionId: 'reg_none', currency: 'EUR'), '1,234.50 EUR');
    expect(reOwnerMoney(1234.5, regionId: 'reg_none', currency: ''), '1,234.5', reason: 'no currency: as typed');
  });

  test('in Arabic, a date in English and what someone wrote keep their own order (each line in its own isolate)', () {
    addTearDown(() => Get.locale = null);
    final DateTime d = DateTime(2026, 12, 10, 9, 5);
    Get.locale = const Locale('fr', 'FR');
    expect(reOwnerDay(d), '10 Dec 2026');
    expect(reIso('Water drips.'), 'Water drips.');
    Get.locale = const Locale('ar');
    expect(reOwnerDay(d), '\u206810 Dec 2026\u2069');
    expect(reOwnerDayTime(d), '\u206810 Dec 2026, 09:05\u2069');
    expect(reIso('Water drips.\n\nThank you.'), '\u2068Water drips.\u2069\n\n\u2068Thank you.\u2069');
    expect(reIso(''), '');
    // A unit's facts: '85 m²' in its own isolate, or 'm² · 3' ran together ('85 3 · m²' on the AVD).
    const RePresaleUnit unit = RePresaleUnit(id: 'u1', area: 85, bedrooms: 3);
    expect(reUnitFacts(unit, 'Apartment'), '\u2068Apartment\u2069 · \u206885 m²\u2069 · 3 bedroom(s)');
    Get.locale = const Locale('fr', 'FR');
    expect(reUnitFacts(unit, 'Apartment'), 'Apartment · 85 m² · 3 bedroom(s)');
  });

  testWidgets('in Arabic, a label ending in a Latin word keeps to itself: the amount does not run into it', (tester) async {
    addTearDown(() => Get.locale = null);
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
}
