// Spec F48, client point 48: "clicking on a search result redirects the
// customer to the shop page - requiring them to perform yet another search".
// A product found opens its own page (its store read from its `vendorID`,
// for the cart); a store found opens the store; the stores selling a
// matching product are listed too, each once.
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/restaurant_details_controller.dart';
import 'package:customer/controllers/search_controller.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/search_screen/search_product_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/preferences.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory, databaseFactorySqflitePlugin;

VendorModel _store(String id, String title, {bool deleted = false}) => VendorModel.fromJson({'id': id, 'title': title, 'ownerDeleted': deleted});
ProductModel _product(String id, String name, String store) => ProductModel.fromJson({'id': id, 'name': name, 'vendorID': store});

void main() {
  group('the results', () {
    final palace = _store('v_palace', 'Pizza Palace');
    final burger = _store('v_burger', 'Burger Town');
    final sushi = _store('v_sushi', 'Sushi Bar');
    final products = [
      _product('p_marg', 'Pizza Margherita', 'v_palace'),
      _product('p_pep', 'Pizza Pepperoni', 'v_palace'),
      _product('p_pb', 'Pizza burger', 'v_burger'),
      _product('p_roll', 'California roll', 'v_sushi'),
    ];

    test('stores by name, then every store selling a matching product, each once', () {
      final found = SearchScreenController.results('pizza', [palace, burger, sushi], products);
      expect([for (final s in found.stores) s.title], ['Pizza Palace', 'Burger Town']);
      expect([for (final p in found.products) p.id], ['p_marg', 'p_pep', 'p_pb']);
    });

    test('ignores case; a product of a store not in the list adds no store', () {
      final found = SearchScreenController.results('ROLL', [palace], products);
      expect(found.stores, isEmpty);
      expect([for (final p in found.products) p.id], ['p_roll']);
    });

    test('a product opens only when its store is listed and its owner not deleted', () {
      final gone = _store('v_burger', 'Burger Town', deleted: true);
      expect(SearchScreenController.openable(products[0], [palace]), isTrue);
      expect(SearchScreenController.openable(products[2], [palace, gone]), isFalse);
      expect(SearchScreenController.openable(products[3], [palace]), isFalse);
      expect(SearchScreenController.openable(_product('', 'No id', 'v_palace'), [palace]), isFalse);
    });
  });

  group('the product page', () {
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
      Constant.sectionConstantModel = SectionModel.fromJson({'id': 'sec_shop', 'name': 'E-commerce', 'adminCommision': {'isEnabled': false, 'commissionType': 'Percent', 'amount': '0'}});
      Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
      Get.addTranslations({'en': enUS, 'fr': frFR, 'ar': arAR});
      await db.doc('vendors/v_palace').set({'id': 'v_palace', 'title': 'Pizza Palace', 'author': 'u_owner', 'section_id': 'sec_shop', 'photo': ''});
      await db.doc('users/u_owner').set({'id': 'u_owner', 'isDocumentVerify': true});
      for (final (String id, String name, bool publish) in [('p_marg', 'Pizza Margherita', true), ('p_pep', 'Pizza Pepperoni', true), ('p_old', 'Pizza Quattro', false)]) {
        await db.doc('vendor_products/$id').set({
          'id': id, 'name': name, 'vendorID': 'v_palace', 'section_id': 'sec_shop', 'publish': publish,
          'price': '10', 'disPrice': '0', 'photo': '', 'description': '$name description', 'reviewsCount': 0, 'reviewsSum': 0,
        });
      }
    });

    tearDown(() {
      Constant.sectionConstantModel = null;
      Get.reset();
    });

    Future<void> pumpHome(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(locale: const Locale('en'), home: const Scaffold(body: Text('Results: pizza'))));
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('each product opens itself, with its store; Back returns to the results', (tester) async {
      await pumpHome(tester);
      for (final (String id, String name, String other) in [('p_pep', 'Pizza Pepperoni', 'Pizza Margherita'), ('p_marg', 'Pizza Margherita', 'Pizza Pepperoni'), ('p_pep', 'Pizza Pepperoni', 'Pizza Margherita')]) {
        SearchProductScreen.open(_product(id, name, 'v_palace'));
        await settle(tester);
        expect(find.text('$name description'), findsWidgets, reason: id);
        expect(find.text(other), findsNothing, reason: id);
        expect(find.text('Visit the store'), findsOneWidget);
        final RestaurantDetailsController c = Get.find<RestaurantDetailsController>(tag: SearchProductScreen.tagFor(id));
        expect(c.vendorModel.value.title, 'Pizza Palace');
        expect(c.openedProduct.value?.id, id);
        // Not the store's list: only this product was read.
        expect(c.storeProducts, isEmpty);
        Get.back();
        await settle(tester);
        expect(find.text('Results: pizza'), findsOneWidget);
        expect(Get.isRegistered<RestaurantDetailsController>(tag: SearchProductScreen.tagFor(id)), isFalse);
      }
    });

    testWidgets('an unpublished product, or one whose store is gone, does not open the store', (tester) async {
      await pumpHome(tester);
      SearchProductScreen.open(_product('p_old', 'Pizza Quattro', 'v_palace'));
      await settle(tester);
      expect(find.text('This product is no longer available.'), findsOneWidget);
      expect(find.text('Visit the store'), findsNothing);
      Get.back();
      await settle(tester);

      await db.doc('vendor_products/p_lost').set({'id': 'p_lost', 'name': 'Lost pizza', 'vendorID': 'v_gone', 'publish': true, 'price': '1', 'disPrice': '0'});
      SearchProductScreen.open(_product('p_lost', 'Lost pizza', 'v_gone'));
      await settle(tester);
      expect(find.text('This product is no longer available.'), findsOneWidget);
      expect(find.text('Visit the store'), findsNothing);
    });
  });
}
