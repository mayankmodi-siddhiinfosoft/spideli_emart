import 'package:driver/app/widgets/cancellation_block.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/models/section_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/utils/localized_name.dart';
import 'package:driver/utils/service_names.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// F62: sections and services carry `names: {en, fr}` next to the English
/// `name`. French shows names.fr when filled, else names.en, else name;
/// Arabic and the other languages show English. Stored copies stay English.
void main() {
  tearDown(() {
    Get.locale = null;
    Constant.sectionModels = {};
    Constant.userModel = null;
    ServiceNames.reset();
  });

  test('the rule: French, else English, else name; Arabic shows English', () {
    const Map<String, String> both = {'en': 'Cab Douala', 'fr': 'Taxi Douala'};
    expect(LocalizedName.of(both, 'Cab Douala', language: 'fr'), 'Taxi Douala');
    expect(LocalizedName.of(both, 'Cab Douala', language: 'ar'), 'Cab Douala');
    expect(LocalizedName.of({'en': 'Cab Douala', 'fr': ''}, 'Cab Douala', language: 'fr'), 'Cab Douala');
    expect(LocalizedName.of(null, 'Cab &amp; Parcel', language: 'fr'), 'Cab & Parcel');
  });

  test('a section reads names and shows the one of the app\'s language; name stays English', () {
    final SectionModel s = SectionModel.fromJson({'id': 'cab', 'name': 'Cab Douala', 'names': {'en': 'Cab Douala', 'fr': 'Taxi Douala'}, 'serviceTypeFlag': 'cab-service'});
    Get.locale = const Locale('fr');
    expect(s.displayName, 'Taxi Douala');
    expect(s.name, 'Cab Douala');
    Get.locale = const Locale('ar');
    expect(s.displayName, 'Cab Douala');
    expect(SectionModel.fromJson(s.toJson()).names, {'en': 'Cab Douala', 'fr': 'Taxi Douala'});
    expect(SectionModel.fromJson({'id': 'old', 'name': 'Old'}).displayName, 'Old');
  });

  test('order cards show the section read this run, else the stored English copy, else the id', () {
    Constant.userModel = UserModel(sectionNames: {'cab': 'Cab Douala', 'gone': 'Old Section'});
    expect(Constant.sectionNameFromId('cab'), 'Cab Douala');
    Constant.sectionModels = {'cab': SectionModel.fromJson({'id': 'cab', 'name': 'Cab Douala', 'names': {'en': 'Cab Douala', 'fr': 'Taxi Douala'}})};
    Get.locale = const Locale('fr');
    expect(Constant.sectionNameFromId('cab'), 'Taxi Douala');
    Get.locale = const Locale('en');
    expect(Constant.sectionNameFromId('cab'), 'Cab Douala');
    expect(Constant.sectionNameFromId('gone'), 'Old Section');
    expect(Constant.sectionNameFromId('unknown'), 'unknown');
    expect(Constant.sectionNameFromId(''), '');
  });

  test('the stored English copy is shown decoded, as F62 §2 asks ("&amp;" shows "&"); a blank copy shows the id', () {
    Constant.sectionModels = {};
    Constant.userModel = UserModel(sectionNames: {'shop': 'Online Shopping &amp; Restaurant', 'blank': '  '});
    expect(Constant.sectionNameFromId('shop'), 'Online Shopping & Restaurant');
    expect(Constant.sectionNameFromId('blank'), 'blank');
  });

  test('"Restaurant" or "Store" is still decided on the English names, not the shown one', () {
    Constant.userModel = UserModel(sectionNames: {'food': 'Food Delivery'});
    Constant.sectionModels = {'food': SectionModel.fromJson({'id': 'food', 'name': 'Food Delivery', 'names': {'en': 'Food Delivery', 'fr': 'Livraison de repas'}})};
    Get.locale = const Locale('fr');
    expect(CancellationSummary.storeWordFor('food'), 'Restaurant');
    Constant.userModel = UserModel(sectionNames: {'shop': 'Boutique'});
    Constant.sectionModels = {'shop': SectionModel.fromJson({'id': 'shop', 'name': 'Boutique', 'names': {'en': 'Boutique', 'fr': 'Restaurant du coin'}})};
    expect(CancellationSummary.storeWordFor('shop'), 'Store', reason: 'a French name never decides');
  });

  test('a dine-in section is a restaurant whatever its name', () {
    Constant.userModel = UserModel(sectionNames: {'s9': 'Chez Mama'});
    Constant.sectionModels = {'s9': SectionModel.fromJson({'id': 's9', 'name': 'Chez Mama', 'dine_in_active': true})};
    expect(CancellationSummary.storeWordFor('s9'), 'Restaurant');
    Constant.sectionModels = {'s9': SectionModel.fromJson({'id': 's9', 'name': 'Chez Mama', 'dine_in_active': false})};
    expect(CancellationSummary.storeWordFor('s9'), 'Store');
  });

  test('a Real Estate section for the owner\'s choice shows its French name', () {
    const ReSectionInfo re = ReSectionInfo(id: 're', name: 'Real Estate Yaounde', names: {'en': 'Real Estate Yaounde', 'fr': 'Immobilier Yaoundé'}, regionIds: []);
    Get.locale = const Locale('fr');
    expect(re.displayName, 'Immobilier Yaoundé');
    Get.locale = const Locale('ar');
    expect(re.displayName, 'Real Estate Yaounde');
    expect(const ReSectionInfo(id: 're', name: 'Real Estate', regionIds: []).displayName, 'Real Estate');
  });

  group('ServiceNames', () {
    test('the typed English name shows until the services are read', () {
      expect(ServiceNames.of('cab-service', fallback: 'Cab Service'), 'Cab Service');
      expect(ServiceNames.of(null, fallback: 'Delivery Service'), 'Delivery Service');
    });

    test('then the service\'s French or English name, by its flag', () {
      final int before = ServiceNames.loaded.value;
      ServiceNames.put([
        {'flag': 'cab-service', 'name': 'Cab Service', 'names': {'en': 'Cab Service', 'fr': 'Service de taxi'}},
        {'flag': 'parcel_delivery', 'name': 'Parcel Service', 'names': {'en': 'Parcel Service', 'fr': ''}},
        {'flag': 'rental-service', 'name': 'Rental &amp; Hire'},
        {'name': 'No flag'},
      ]);
      expect(ServiceNames.loaded.value, before + 1);
      Get.locale = const Locale('fr');
      expect(ServiceNames.of('cab-service', fallback: 'Cab Service'), 'Service de taxi');
      expect(ServiceNames.of(' cab-service ', fallback: 'x'), 'Service de taxi');
      expect(ServiceNames.of('parcel_delivery', fallback: 'x'), 'Parcel Service');
      expect(ServiceNames.of('rental-service', fallback: 'x'), 'Rental & Hire');
      expect(ServiceNames.of('ecommerce-service', fallback: 'Delivery Service'), 'Delivery Service');
      Get.locale = const Locale('ar');
      expect(ServiceNames.of('cab-service', fallback: 'x'), 'Cab Service');
    });

    test('load reads the services collection once from the server', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      await db.collection('services').doc('cab').set({'flag': 'cab-service', 'name': 'Cab Service', 'names': {'en': 'Cab Service', 'fr': 'Service de taxi'}});
      Get.locale = const Locale('fr');
      final int before = ServiceNames.loaded.value;
      await ServiceNames.load(db);
      expect(ServiceNames.of('cab-service', fallback: 'Cab Service'), 'Service de taxi');
      expect(ServiceNames.loaded.value, before + 1);
      // Answered by the server: not read again in this run.
      await db.collection('services').doc('cab').update({'names.fr': 'Taxi'});
      await ServiceNames.load(db);
      expect(ServiceNames.loaded.value, before + 1);
      expect(ServiceNames.of('cab-service', fallback: 'Cab Service'), 'Service de taxi');
    });
  });
}
