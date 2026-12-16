// The store page's table booking card (it opens DineInDetailsScreen) was
// shown in a "restaurant" section (F44): dine-in on, or the section's English
// name containing "restaurant", a name the admin can change. So with dine-in
// switched off, the name decided: a section called "Restaurant ..." offered
// table booking, and lost it once renamed. The section's dine-in switch
// (`sections/{id}.dine_in_active`) now decides, as for the profile's Dining
// entry; a section saved without the switch keeps the name rule.
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/restaurant_details_controller.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/restaurant_details_screen/restaurant_details_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/section_words.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory, databaseFactorySqflitePlugin;

const Map<String, dynamic> _on = {'dine_in_active': true};
const Map<String, dynamic> _off = {'dine_in_active': false};

/// A delivery section named [name], as saved by the admin (with [fields]).
SectionModel _section(String name, [Map<String, dynamic> fields = const {}]) => SectionModel.fromJson({
  'id': 'sec_food',
  'name': name,
  'serviceTypeFlag': 'delivery-service',
  'is_product_details': true,
  'adminCommision': {'isEnabled': false, 'commissionType': 'Percent', 'amount': '0'},
  ...fields,
});

void main() {
  group('the section decides', () {
    test('its dine-in switch, whatever the admin calls it', () {
      expect(SectionWords.offersDineIn(_section('Restaurants', _on)), isTrue);
      expect(SectionWords.offersDineIn(_section('Fast Food & Grill', _on)), isTrue);
      expect(SectionWords.offersDineIn(_section('Food Grocery', _off)), isFalse);
      expect(SectionWords.offersDineIn(_section('Restaurants', _off)), isFalse);
      expect(SectionWords.offersDineIn(_section('Restaurant Supplies', _off)), isFalse);
    });

    test('a section saved without the switch: named "Restaurant(s)", as before', () {
      expect(_section('Restaurants').dineInActive, isNull);
      expect(SectionWords.offersDineIn(_section('Restaurants')), isTrue);
      expect(SectionWords.offersDineIn(_section('Restaurants', {'dine_in_active': null})), isTrue);
      expect(SectionWords.offersDineIn(_section('Food Grocery')), isFalse);
      expect(SectionWords.offersDineIn(null), isFalse);
    });

    test('the switch reads as before; only a missing one is unknown', () {
      expect(SectionModel.fromJson(const {'dine_in_active': true}).dineInActive, isTrue);
      expect(SectionModel.fromJson(const {'dine_in_active': false}).dineInActive, isFalse);
      expect(SectionModel.fromJson(const {'dine_in_active': 'true'}).dineInActive, isFalse);
      // The Dining entry asks `== true`: off, as before.
      expect(SectionModel.fromJson(const {}).dineInActive == true, isFalse);
      // Kept through toJson.
      expect(SectionModel.fromJson(_section('Restaurants').toJson()).dineInActive, isNull);
      expect(SectionModel.fromJson(_section('Restaurants', _off).toJson()).dineInActive, isFalse);
    });
  });

  group('the store page', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      // The cart is kept in sqflite, which has no platform in tests: an empty
      // cart database, already at its version.
      databaseFactory = databaseFactorySqflitePlugin;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'), (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return '/tmp';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            final String sql = '${(call.arguments as Map)['sql']}';
            return sql.contains('user_version') ? {'columns': ['user_version'], 'rows': [[3]]} : {'columns': <String>[], 'rows': <List<Object?>>[]};
        }
        return null;
      });
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
      Get.addTranslations({'en': enUS, 'fr': frFR, 'ar': arAR});
      await db.doc('users/u_owner').set({'id': 'u_owner', 'isDocumentVerify': true});
    });

    tearDown(() {
      Constant.sectionConstantModel = null;
      Get.reset();
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Whether the page of a store with dine-in ([store]) offers table
    /// booking in [section].
    Future<bool> tableBooking(WidgetTester tester, SectionModel section, {Map<String, dynamic> store = const {'dine_in_active': true, 'openDineTime': '10:00 AM', 'closeDineTime': '10:00 PM'}}) async {
      Constant.sectionConstantModel = section;
      await db.doc('vendors/v_dine').set({'id': 'v_dine', 'title': 'Chez Mama', 'author': 'u_owner', 'section_id': 'sec_food', 'photo': '', ...store});
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), locale: const Locale('en'), home: const Scaffold(body: Text('Stores'))));
      Get.to(() => const RestaurantDetailsScreen(), arguments: {'vendorModel': VendorModel(id: 'v_dine')});
      await settle(tester);
      // The page is up, with the store read.
      expect(Get.find<RestaurantDetailsController>().isLoading.value, isFalse);
      expect(Get.find<RestaurantDetailsController>().vendorModel.value.title, 'Chez Mama');
      expect(find.text(SectionWords.pick('Menu', 'Products')), findsOneWidget);
      final bool shown = find.text('Also applicable on table booking').evaluate().isNotEmpty;
      expect(find.text('Table Booking').evaluate().isNotEmpty, shown);
      return shown;
    }

    testWidgets('Restaurants with dine-in on: table booking, as before', (tester) async {
      expect(await tableBooking(tester, _section('Restaurants', _on)), isTrue);
    });

    testWidgets('renamed by the admin, dine-in still on: table booking', (tester) async {
      expect(await tableBooking(tester, _section('Fast Food & Grill', _on)), isTrue);
    });

    testWidgets('a section called "Restaurant ..." with dine-in off: no table booking (it was offered)', (tester) async {
      expect(await tableBooking(tester, _section('Restaurant Supplies', _off)), isFalse);
    });

    testWidgets('Restaurants with dine-in switched off: none, as its Dining entry (it was offered)', (tester) async {
      expect(await tableBooking(tester, _section('Restaurants', _off)), isFalse);
    });

    testWidgets('a section saved without the switch, named Restaurants: table booking, as before', (tester) async {
      expect(await tableBooking(tester, _section('Restaurants')), isTrue);
    });

    testWidgets('a section saved without the switch, named otherwise: none, as before', (tester) async {
      expect(await tableBooking(tester, _section('Food Grocery')), isFalse);
    });

    testWidgets('a store without dine-in: none, in Restaurants too', (tester) async {
      expect(await tableBooking(tester, _section('Restaurants', _on), store: const {'dine_in_active': false, 'openDineTime': ''}), isFalse);
    });
  });
}
