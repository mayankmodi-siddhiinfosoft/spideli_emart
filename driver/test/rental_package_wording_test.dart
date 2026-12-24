import 'package:driver/services/localization_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The rental order cards (rental driver and company owner) head the rented
/// package's details with "Package info :". In French it read "Détails du
/// colis :", a parcel, on the emulator (23 Dec 2026, eve 2): a rental package
/// is a "forfait", as the app's "Prix du forfait" already says.
void main() {
  setUpAll(() {
    Get.addTranslations(LocalizationService().keys);
    Get.fallbackLocale = LocalizationService.locale;
  });
  tearDown(() => Get.locale = LocalizationService.locale);

  test('French: the rental package is a forfait, not a parcel', () {
    Get.locale = const Locale('fr');
    expect('Package info :'.tr, 'Détails du forfait :');
    expect('Rental Package Price'.tr, 'Prix du forfait');
  });

  test('Arabic and English are unchanged', () {
    Get.locale = const Locale('ar');
    expect('Package info :'.tr, 'معلومات الباقة :');
    Get.locale = const Locale('en', 'US');
    expect('Package info :'.tr, 'Package info:');
  });
}
