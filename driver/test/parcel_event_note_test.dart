import 'package:driver/app/parcel_screen/parcel_tracking/parcel_shipment_info_card.dart';
import 'package:driver/services/localization_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The parcel timeline's notes: the one this app writes when a company's
/// driver collects a parcel handed over to it (APP-SPEC-CARPOOL-COMPANY-ROUTES-4
/// 3.4, kept in English in the order for the panel) reads in the app's
/// language; it showed in English on the French AVD (11 Dec 2026).
void main() {
  setUpAll(() => Get.addTranslations(LocalizationService().keys));
  tearDown(() => Get.locale = const Locale('en'));

  test('the hand-over note reads in French and in Arabic, with the company as written', () {
    Get.locale = const Locale('fr');
    expect(parcelEventNote('Handed over to Beta Cargo'), 'Confié à Beta Cargo');
    expect(parcelEventNote('Handed over to another company'), 'Confié à une autre société');
    Get.locale = const Locale('ar');
    expect(parcelEventNote('Handed over to Beta Cargo'), 'مُسلَّم إلى Beta Cargo');
    Get.locale = const Locale('en');
    expect(parcelEventNote('Handed over to Beta Cargo'), 'Handed over to Beta Cargo');
  });

  test('any other note stays as it was written', () {
    Get.locale = const Locale('fr');
    expect(parcelEventNote('Left at the Mvan depot'), 'Left at the Mvan depot');
    expect(parcelEventNote('Handed over to '), 'Handed over to ');
  });
}
