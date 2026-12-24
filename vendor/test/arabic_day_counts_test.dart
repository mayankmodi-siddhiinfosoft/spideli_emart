import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/app/add_advertisement_screen/advert_pay_screen.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/utils/advert_payment_rules.dart';

class _Keys extends Translations {
  @override
  Map<String, Map<String, String>> get keys => {'en_US': enUS, 'fr_FR': trFR, 'ar_AR': lnAr};
}

/// The advert line "10 days × 2 000 FCFA" in Arabic (23 Dec 2026, #113 on
/// the AVD): "5 يوم" read as one day; 3 to 10 take the plural "أيام", 11 and
/// more the singular "يومًا".
void main() {
  setUpAll(() => Get.addTranslations(_Keys().keys));

  String line(int days) =>
      advertDaysTimesPrice(AdvertQuote(zoneId: 'z', regionId: '', days: days, pricePerDay: 2000, total: 2000 * days, currency: ''));

  test('Arabic: 1 day, 5 days, 10 days, 12 days', () {
    Get.locale = const Locale('ar', 'AR');
    expect(line(1), startsWith('يوم واحد × '));
    expect(line(5), startsWith('5 أيام × '));
    expect(line(10), startsWith('10 أيام × '));
    expect(line(12), startsWith('12 يومًا × '));
  });

  test('French and English are unchanged', () {
    Get.locale = const Locale('fr', 'FR');
    expect(line(5), startsWith('5 jours × '));
    expect(line(12), startsWith('12 jours × '));
    Get.locale = const Locale('en', 'US');
    expect(line(1), startsWith('1 day × '));
    expect(line(12), startsWith('12 days × '));
  });
}
