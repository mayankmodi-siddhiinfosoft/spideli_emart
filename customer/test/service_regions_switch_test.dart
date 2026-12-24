// F85 (24 Dec 2026): a service limited to some regions ("Available in
// Regions") is hidden elsewhere. Client point 110: another service can be
// opened from inside a service.

import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/service_list_controller.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/service_home_screen/more_services_sheet.dart';
import 'package:customer/screen_ui/service_home_screen/service_switch_button.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:customer/utils/home_services.dart';
import 'package:customer/utils/preferences.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory, databaseFactorySqflitePlugin;

SectionModel _section(String id, {List<String>? regions, String flag = 'delivery-service', String? name}) =>
    SectionModel(id: id, name: name ?? id, serviceTypeFlag: flag, regionIds: regions, isActive: true);

void main() {
  const douala = 'douala';
  const yaounde = 'yaounde';
  const conakry = 'conakry';
  const dakar = 'dakar';

  group('F85: services by region', () {
    final food = _section('food');
    final pharmacy = _section('pharmacy', regions: [conakry, dakar]);
    final taxi = _section('taxi', regions: [douala]);

    List<String> ids(List<SectionModel> l) => [for (final s in l) s.id!];

    test('the client\'s case: Conakry and Dakar only, a customer in Cameroon does not see it', () {
      final shown = HomeServices.availableSections([food, pharmacy, taxi], const [douala, yaounde]);
      expect(ids(shown), [food.id, taxi.id, FinanceSection.builtInId]);
    });

    test('a customer in Dakar sees it; one in Conakry too', () {
      expect(ids(HomeServices.availableSections([food, pharmacy, taxi], const [dakar])), [food.id, pharmacy.id, FinanceSection.builtInId]);
      expect(ids(HomeServices.availableSections([pharmacy], const [conakry])), [pharmacy.id, FinanceSection.builtInId]);
    });

    test('no regions on the service: everywhere; the customer\'s region unknown: everything', () {
      expect(ids(HomeServices.availableSections([food, _section('x', regions: const [])], const [dakar])), ['food', 'x', FinanceSection.builtInId]);
      expect(ids(HomeServices.availableSections([food, pharmacy, taxi], const [])), ['food', 'pharmacy', 'taxi', FinanceSection.builtInId]);
    });

    test('the admin\'s own Finance section limited to other regions stays hidden, with no built-in one', () {
      final finance = _section('fin', regions: [conakry], flag: FinanceSection.flag);
      expect(ids(HomeServices.availableSections([food, finance], const [douala])), ['food']);
      expect(ids(HomeServices.availableSections([food, finance], const [conakry])), ['food', 'fin']);
    });
  });

  group('point 110: switching service', () {
    test('the service already open is not opened again', () {
      final food = _section('food');
      expect(ServiceSwitch.isSameService(food, 'food'), isTrue);
      expect(ServiceSwitch.isSameService(food, 'taxi'), isFalse);
      expect(ServiceSwitch.isSameService(food, null), isFalse);
      expect(ServiceSwitch.isSameService(food, ''), isFalse);
      expect(ServiceSwitch.isSameService(FinanceSection.builtIn(), FinanceSection.flag), isTrue);
      expect(ServiceSwitch.isSameService(_section('fin', flag: FinanceSection.flag), FinanceSection.flag), isTrue);
      expect(ServiceSwitch.isSameService(food, FinanceSection.flag), isFalse);
    });

    Widget host(Widget home, {Locale locale = const Locale('en', 'US')}) => GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
          locale: locale,
          home: Scaffold(body: home),
        );

    setUp(() async {
      // The cart (ServiceListController's) is kept in sqflite, which has no
      // platform in tests: an empty cart database, already at its version.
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
    });

    tearDown(Get.reset);

    testWidgets('the button says "Switch service"', (tester) async {
      await tester.pumpWidget(host(const ServiceSwitchButton()));
      expect(find.bySemanticsLabel('Switch service'), findsOneWidget);
    });

    testWidgets('in French: "Changer de service"', (tester) async {
      await tester.pumpWidget(host(const ServiceSwitchButton(), locale: const Locale('fr', 'FR')));
      expect(find.bySemanticsLabel('Changer de service'), findsOneWidget);
    });

    testWidgets('the sheet hands the chosen service to the switch instead of opening it itself', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = ServiceListController();
      controller.favouriteList.assignAll([_section('food', name: 'Food'), _section('taxi', name: 'Taxi', flag: 'cab-service')]);
      final List<String?> opened = [];
      await tester.pumpWidget(host(Builder(
        builder: (context) => TextButton(
          onPressed: () => MoreServicesSheet.show(context, controller: controller, isDark: false, onOpen: (s) => opened.add(s.id)),
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('All services'), findsOneWidget);
      await tester.tap(find.text('Taxi'));
      await tester.pumpAndSettle();
      expect(opened, ['taxi']);
      expect(find.text('All services'), findsNothing, reason: 'the sheet closes');
    });

    group('the cart alert (24 Dec 2026, with point 115)', () {
      final Future<String?> Function(String) realSectionOf = ServiceListController.cartOfSection;
      setUp(() {
        cartItem.assignAll([CartProductModel(id: 'p1', vendorID: 'v1', quantity: 1)]);
        ServiceListController.cartOfSection = (id) async => id == 'v1' ? 'elec' : null;
      });
      tearDown(() {
        cartItem.clear();
        ServiceListController.cartOfSection = realSectionOf;
      });

      test('only another shop service empties the cart; the cart\'s own service opens with it', () async {
        final controller = ServiceListController();
        expect(await controller.cartHoldsOtherService(_section('elec', flag: 'ecommerce-service')), isFalse, reason: 'its own service');
        expect(await controller.cartHoldsOtherService(_section('fashion', flag: 'ecommerce-service')), isTrue);
        expect(await controller.cartHoldsOtherService(_section('food', flag: 'delivery-service')), isTrue);
        expect(await controller.cartHoldsOtherService(_section('taxi', flag: 'cab-service')), isFalse, reason: 'no cart there');
        cartItem.assignAll([CartProductModel(id: 'p2', vendorID: 'gone', quantity: 1)]);
        expect(await controller.cartHoldsOtherService(_section('elec', flag: 'ecommerce-service')), isTrue, reason: 'a store that cannot be read: asked, as before');
        cartItem.clear();
        expect(await controller.cartHoldsOtherService(_section('fashion', flag: 'ecommerce-service')), isFalse, reason: 'an empty cart');
      });

      testWidgets('the switch asks before leaving the service; Cancel stays there with the cart', (tester) async {
        FireStoreUtils.fireStore = FakeFirebaseFirestore();
        Get.put(ServiceListController());
        await tester.pumpWidget(host(const Text('Electronics home')));
        final Future<void> cancelled = ServiceSwitch.switchTo(_section('fashion', flag: 'ecommerce-service'), currentSectionId: 'elec');
        await tester.pumpAndSettle();
        expect(find.text('If you select this Section/Service, your previously added items will be removed from the cart.'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await cancelled;
        expect(find.text('Electronics home'), findsOneWidget, reason: 'still in the service');
        expect(cartItem, hasLength(1), reason: 'the cart as it was');
      });
    });
  });
}
