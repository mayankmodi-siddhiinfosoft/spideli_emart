import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/controller/provider_subscriptions_controller.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';

/// 23 Dec 2026, evening AVD check (PLAN_114 PS-P1): a plan with nobody
/// subscribed read "0 abonnés actifs"; French takes the singular for 0.
void main() {
  setUpAll(() => Get.addTranslations({'en': enUS, 'fr': frFR, 'ar': lnAr}));
  tearDown(() => Get.locale = const Locale('en', 'US'));

  String label(String lang, int n) {
    Get.locale = Locale(lang);
    return ProviderSubscriptionsController.subscribersLabel(n);
  }

  test('French: 0 and 1 take the singular', () {
    expect(label('fr', 0), '0 abonné actif');
    expect(label('fr', 1), '1 abonné actif');
    expect(label('fr', 2), '2 abonnés actifs');
  });

  test('English unchanged', () {
    expect(label('en', 0), '0 active subscribers');
    expect(label('en', 1), '1 active subscriber');
    expect(label('en', 12), '12 active subscribers');
  });

  test('Arabic: 3 to 10 the plural, 11 and more the singular', () {
    expect(label('ar', 5), '5 مشتركين نشطين');
    expect(label('ar', 12), '12 مشتركًا نشطًا');
  });
}
