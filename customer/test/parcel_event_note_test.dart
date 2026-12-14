import 'package:customer/screen_ui/parcel_service/parcel_shipping_widgets.dart';
import 'package:customer/service/localization_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The parcel timeline's notes: the one the Driver app writes when a parcel is
/// handed over to another delivery company (APP-SPEC-CARPOOL-COMPANY-ROUTES-4
/// 3.4, kept in English in the order for the panel) reads in the app's
/// language; it showed in English on the French AVD (11 Dec 2026).
void main() {
  setUpAll(() => Get.addTranslations(LocalizationService().keys));
  tearDown(() => Get.locale = const Locale('en', 'US'));

  test('the hand-over note reads in French and in Arabic, with the company as written', () {
    Get.locale = const Locale('fr', 'FR');
    expect(parcelEventNote('Handed over to Beta Cargo'), 'Confié à Beta Cargo');
    expect(parcelEventNote('Handed over to another company'), 'Confié à une autre société');
    Get.locale = const Locale('ar', 'AR');
    expect(parcelEventNote('Handed over to Beta Cargo'), 'مُسلَّم إلى Beta Cargo');
    Get.locale = const Locale('en', 'US');
    expect(parcelEventNote('Handed over to Beta Cargo'), 'Handed over to Beta Cargo');
  });

  test('any other note stays as it was written', () {
    Get.locale = const Locale('fr', 'FR');
    expect(parcelEventNote('Left at the Mvan depot'), 'Left at the Mvan depot');
    expect(parcelEventNote('Handed over to '), 'Handed over to ');
  });
}
