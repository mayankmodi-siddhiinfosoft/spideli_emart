// Spec F47: a rate's source and how long ago it was published, on the
// exchange rate screen and before a conversion is confirmed.
import 'package:customer/lang/app_ar.dart';
import 'package:customer/service/finance_intel_service.dart';
import 'package:customer/utils/finance_intel_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  final DateTime now = DateTime(2026, 12, 7, 12, 30);

  setUp(() {
    Get.addTranslations({'en': enUS, 'fr': frFR, 'ar': arAR});
    Get.locale = const Locale('en');
  });
  tearDown(() => Get.locale = null);

  test('just now, minutes, hours up to 48 h, then the date', () {
    String ago(Duration d) => FinanceUi.ago(now.subtract(d), now: now);
    expect(ago(const Duration(seconds: 30)), 'Just now');
    expect(ago(const Duration(minutes: 12)), '12 min ago');
    expect(ago(const Duration(hours: 5, minutes: 10)), '5 h ago');
    expect(ago(const Duration(hours: 47)), '47 h ago');
    expect(ago(const Duration(hours: 49)), contains('05 Dec 2026, 11:30'));
    expect(FinanceUi.ago(null, now: now), '-');
  });

  test('in French and Arabic', () {
    Get.locale = const Locale('fr');
    expect(FinanceUi.ago(now.subtract(const Duration(minutes: 12)), now: now), 'Il y a 12 min');
    Get.locale = const Locale('ar');
    expect(FinanceUi.ago(now.subtract(const Duration(hours: 3)), now: now), 'منذ 3 ساعات');
  });

  test('no usable rate: the spec\'s words, in the three languages', () {
    const String key = 'Conversion is not available right now. Please try again later.';
    expect(FinanceErrors.messageKey('rate_unavailable'), key);
    expect(FinancePayErrors.messageKey('rate_unavailable'), key);
    for (final (Locale locale, String expected) in [
      (const Locale('en'), key),
      (const Locale('fr'), "La conversion n'est pas disponible pour le moment. Veuillez réessayer plus tard."),
      (const Locale('ar'), 'التحويل غير متاح حاليًا. يرجى المحاولة لاحقًا.'),
    ]) {
      Get.locale = locale;
      expect(key.tr, expected, reason: '$locale');
    }
  });

  group('reading the rates', () {
    late FakeFirebaseFirestore db;
    Future<void> post(String from, String to, double rate, int hour) => db.collection('exchange_rate_snapshots').add({
          'from': from, 'to': to, 'pair': '${from}_$to', 'rate': rate, 'source': 'fxapi.app', 'kind': 'indicative',
          'observedAt': DateTime(2026, 12, 7, hour), 'createdBy': 'job:fxapi',
        });

    setUp(() async {
      db = FakeFirebaseFirestore();
      FinanceIntelService.debugDb = db;
      await post('USD', 'XAF', 600, 9);
      await post('USD', 'XAF', 610, 10);
      await post('XAF', 'INR', 0.15, 10);
      await post('XAF', 'INR', 0.16, 11);
      await post('EUR', 'USD', 1.1, 11);
    });
    tearDown(() => FinanceIntelService.debugDb = null);

    test('the screen of base XAF gets the newest of each pair, either direction', () async {
      final latest = FxConverter.latest(await FinanceIntelService.rates('XAF', ['USD', 'INR', 'EUR']).first, 'XAF');
      expect(latest.keys, unorderedEquals(['USD', 'INR']));
      expect(latest['USD']!.rate, 610);
      expect(latest['INR']!.rate, closeTo(1 / 0.16, 1e-9));
    });

    test('a pair\'s history comes from the direction the panel posts', () async {
      final h = await FinanceIntelService.rateHistory('INR', 'XAF').first;
      expect([for (final p in h) p.rate], [closeTo(1 / 0.15, 1e-9), closeTo(1 / 0.16, 1e-9)]);
      expect((await FinanceIntelService.rateHistory('XAF', 'USD').first).length, 2);
    });

    test('a new rate posted reaches the open screen', () async {
      final rates = FinanceIntelService.rates('XAF', ['INR']).map((all) => FxConverter.latest(all, 'XAF')['INR']?.rate);
      final seen = <double?>[];
      final sub = rates.listen(seen.add);
      await pumpEventQueue();
      await post('XAF', 'INR', 0.2, 12);
      await pumpEventQueue();
      await sub.cancel();
      expect(seen.last, closeTo(5, 1e-9));
    });
  });
}

