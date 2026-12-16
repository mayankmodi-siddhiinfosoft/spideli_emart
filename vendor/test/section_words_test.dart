// Client point 44 (spec F44), in the Store app: "Ensure that terms related to
// the Restaurant category remain strictly tied to that section and do not
// appear in other categories." Every kind of store uses the same screens: they
// now say store / products, and veg / non-veg, the dine-in discount and the
// dine-in plan feature are offered in a restaurant section only.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/app/product_screens/product_list_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/product_list_controller.dart';
import 'package:vendor/controller/special_discount_controller.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/cancellation.dart';
import 'package:vendor/utils/section_words.dart';

final SectionModel _restaurants = SectionModel(id: '6285ddbfd9598', name: 'Restaurants', dineInActive: true);
final SectionModel _grocery = SectionModel(id: 'grocery', name: 'Food Grocery', dineInActive: false);

const List<String> _neutral = [
  'Please add your store details before creating an employee user.',
  'Add Your First Store',
  'Get started by adding your store details to manage your employees.',
  'Get started by adding your store details to manage your products and orders.',
  'Please add your store details before creating an employee role.',
  'You have no products yet. Create your first product to start showcasing your offerings.',
  'Get started by adding your store details to manage your products and orders across the platform.',
  'Inbox',
  'Check out Spideli, your all-in-one app for shopping and deliveries! \n\nGoogle Play:',
  'Log in to manage your store, products and orders.',
  'Import products from the global catalogue',
  'Select from products created by the admin',
];

final RegExp _restaurantWords = RegExp(r'restaurant|\bmenu\b|cuisine|dîner|végé|\bplats?\b|repas|aliment|مطعم|طعام|قائمة', caseSensitive: false);

void main() {
  tearDown(() => Constant.selectedSection = null);

  test('only Restaurants (dine-in on, or named so) is a restaurant section', () {
    expect(SectionWords.isRestaurant(_restaurants), isTrue);
    expect(SectionWords.isRestaurant(_grocery), isFalse);
    expect(SectionWords.isRestaurant(SectionModel(name: 'Cosmetic', dineInActive: false)), isFalse);
    expect(SectionWords.isRestaurant(null), isFalse);
  });

  test('a grocery store is a "Store" in cancellations, not a "Restaurant" (its name has "Food")', () {
    Constant.selectedSection = _grocery;
    expect(CancellationDetails.storeWord(), 'Store');
    Constant.selectedSection = _restaurants;
    expect(CancellationDetails.storeWord(), 'Restaurant');
  });

  test('the dine-in discount is offered in a restaurant section, or on a slot that already is one', () {
    expect(SpecialDiscountController.optionsFor('delivery', dineIn: false), ['Delivery Discount']);
    expect(SpecialDiscountController.optionsFor(null, dineIn: false), ['Delivery Discount']);
    expect(SpecialDiscountController.optionsFor('dinein', dineIn: false), SpecialDiscountController.discountTypeOptions);
    expect(SpecialDiscountController.optionsFor('delivery', dineIn: true), SpecialDiscountController.discountTypeOptions);
    // The dropdown's value is always one of its items.
    for (final stored in [null, 'delivery', 'dinein', 'unknown']) {
      for (final dineIn in [true, false]) {
        expect(SpecialDiscountController.optionsFor(stored, dineIn: dineIn), contains(SpecialDiscountController.discountTypeOption(stored)));
      }
    }
  });

  test('every neutral text is in English, French and Arabic, without a restaurant word', () {
    for (final key in _neutral) {
      expect(enUS[key], isNotNull, reason: key);
      for (final words in [trFR, lnAr]) {
        expect(words[key], isNotNull, reason: key);
        expect(words[key], isNot(matches(_restaurantWords)), reason: '$key -> ${words[key]}');
      }
    }
  });

  test('screens seen by every kind of store show no restaurant word', () {
    const shared = [
      'lib/app/employee_screens/employee_list_screen.dart',
      'lib/app/employee_role_screens/role_screen.dart',
      'lib/app/product_screens/product_list_screen.dart',
      'lib/app/Home_screen/home_screen.dart',
      'lib/app/chat_screens/restaurant_inbox_screen.dart',
      'lib/app/profile_screen/profile_screen.dart',
      'lib/app/auth_screen/phone_number_screen.dart',
    ];
    final RegExp word = RegExp(r'''["'][^"'\n]*(restaurant|Restaurant|\bmenu\b|food)[^"'\n]*["']\.tr''');
    for (final path in shared) {
      expect(word.allMatches(File(path).readAsStringSync()).map((m) => m.group(0)).toList(), isEmpty, reason: path);
    }
    final String form = File('lib/app/product_screens/add_product_screen.dart').readAsStringSync();
    expect(form, contains('isProductDetails == true && SectionWords.restaurant'));
    final String plans = File('lib/app/subscription_plan_screen/subscription_plan_screen.dart').readAsStringSync();
    expect(plans, contains('listedFeatures(subscriptionPlanModel, controller.selectedSectionModel.value)'));
    // Accepting an order asks for the preparation time in restaurants: the
    // same question, never the name "Restaurants" (F62: the admin can rename it).
    final String home = File('lib/app/Home_screen/home_screen.dart').readAsStringSync();
    expect(home, isNot(contains('name == "Restaurants"')));
    expect(RegExp(r'isProductDetails == true && SectionWords\.restaurant').allMatches(home).length, 2);
  });

  // Found on the emulator, 8 Dec 2026: an Electronics store's Add product sheet
  // offered to import "from the Global Menu", "admin created Food products".
  testWidgets('the Add product sheet imports from the global catalogue outside restaurants, from the Global Menu in them', (tester) async {
    Future<void> sheet(SectionModel section) async {
      Constant.selectedSection = section;
      await tester.pumpWidget(GetMaterialApp(
        key: UniqueKey(),
        theme: DsTheme.light(),
        home: Scaffold(body: AddProductBottomSheet(controller: ProductListController())),
      ));
      await tester.pumpAndSettle();
    }

    await sheet(_grocery);
    expect(find.text('Import products from the global catalogue'), findsOneWidget);
    expect(find.text('Select from products created by the admin'), findsOneWidget);
    expect(find.textContaining(RegExp('Menu|Food')), findsNothing);

    await sheet(_restaurants);
    expect(find.text('Import products from Global Menu'), findsOneWidget);
    expect(find.text('Select from admin created Food products'), findsOneWidget);
  });
}
