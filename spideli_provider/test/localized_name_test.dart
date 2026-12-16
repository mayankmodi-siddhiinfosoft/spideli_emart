import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/model/sectionModel.dart';
import 'package:spideliprovider/utils/localized_name.dart';
import 'package:spideliprovider/utils/service_names.dart';

/// F62: sections and services carry `names: {en, fr}` next to the English
/// `name`. French shows names.fr when filled, else names.en, else name;
/// Arabic and the other languages show English.
void main() {
  tearDown(() {
    Get.locale = null;
    ServiceNames.reset();
  });

  test('the rule: French, else English, else name; Arabic shows English', () {
    const Map<String, String> both = {'en': 'Pharmacy', 'fr': 'Pharmacie'};
    expect(LocalizedName.of(both, 'Pharmacy', language: 'fr'), 'Pharmacie');
    expect(LocalizedName.of(both, 'Pharmacy', language: 'ar'), 'Pharmacy');
    expect(LocalizedName.of({'en': 'Pharmacy', 'fr': ''}, 'Pharmacy', language: 'fr'), 'Pharmacy');
    expect(LocalizedName.of(null, 'Online Shopping &amp; Restaurant', language: 'en'), 'Online Shopping & Restaurant');
  });

  test('a section shows its French name in French; name stays English for the comparisons', () {
    final SectionModel s = SectionModel.fromJson({'id': 'ph', 'name': 'Restaurants', 'names': {'en': 'Restaurants', 'fr': 'Restauration'}, 'serviceType': 'Multivendor Delivery Service', 'serviceTypeFlag': 'delivery-service'});
    Get.locale = const Locale('fr');
    expect(s.displayName, 'Restauration');
    expect(s.name, 'Restaurants');
    Get.locale = const Locale('en');
    expect(s.displayName, 'Restaurants');
    expect(SectionModel.fromJson(s.toJson()).names, {'en': 'Restaurants', 'fr': 'Restauration'});
    expect(SectionModel.fromJson({'id': 'old', 'name': 'Old'}).displayName, 'Old');
  });

  test('the picker shows the service\'s French name once read, its English serviceType before', () {
    final SectionModel s = SectionModel.fromJson({'id': 'ec', 'name': 'Electronics', 'serviceType': 'On Demand Service', 'serviceTypeFlag': 'ondemand-service'});
    Get.locale = const Locale('fr');
    expect(ServiceNames.of(s.serviceTypeFlag, fallback: s.serviceType ?? ''), 'On Demand Service');
    ServiceNames.put([
      {'flag': 'ondemand-service', 'name': 'On Demand Service', 'names': {'en': 'On Demand Service', 'fr': 'Service à la demande'}},
    ]);
    expect(ServiceNames.of(s.serviceTypeFlag, fallback: s.serviceType ?? ''), 'Service à la demande');
    Get.locale = const Locale('ar');
    expect(ServiceNames.of(s.serviceTypeFlag, fallback: s.serviceType ?? ''), 'On Demand Service');
  });
}
