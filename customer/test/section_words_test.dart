// Client point 44 (spec F44): "Ensure that terms related to the Restaurant
// category remain strictly tied to that section and do not appear in other
// categories." Restaurants, Food Grocery, Cosmetic and Gas share the delivery
// screens; outside Restaurants they now say store / products, and hide the
// veg / non-veg marks and table booking.
import 'dart:io';

import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/utils/section_words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

final SectionModel _restaurants = SectionModel(id: '6285ddbfd9598', name: 'Restaurants', dineInActive: true);
final SectionModel _grocery = SectionModel(id: 'grocery', name: 'Food Grocery', dineInActive: false);

/// The neutral texts the shared screens show outside Restaurants.
const List<String> _neutral = [
  'Products',
  'Stores',
  'No Store found',
  'Store Inbox',
  'Please add a rating for the product.',
  'The store will be closed at the selected scheduled time. Please choose a different date and time.',
  'Your cart already contains items from another store. Would you like to replace them with items from this store instead?',
];

final RegExp _restaurantWords = RegExp(r'restaurant|\bmenu\b|cuisine|dîner|sur place|végé|\bplats?\b|repas|aliment|مطعم|طعام|قائمة', caseSensitive: false);

void main() {
  tearDown(() => Constant.sectionConstantModel = null);

  test('only Restaurants (dine-in on, or named so) is a restaurant section', () {
    expect(SectionWords.isRestaurant(_restaurants), isTrue);
    expect(SectionWords.isRestaurant(SectionModel(name: 'Restaurants')), isTrue);
    expect(SectionWords.isRestaurant(SectionModel(name: 'Pizzeria', dineInActive: true)), isTrue);
    for (final name in ['Food Grocery', 'Cosmetic', 'Gaz/Gas', 'Fashion', 'Electronic']) {
      expect(SectionWords.isRestaurant(SectionModel(name: name, dineInActive: false)), isFalse, reason: name);
    }
    expect(SectionWords.isRestaurant(null), isFalse);
  });

  test('the home and search hints ask the same question, never a name of their own (F62)', () {
    for (final path in const [
      'lib/screen_ui/multi_vendor_service/home_screen/home_screen.dart',
      'lib/screen_ui/multi_vendor_service/home_screen/home_screen_two.dart',
      'lib/screen_ui/multi_vendor_service/search_screen/search_screen.dart',
    ]) {
      final String source = File(path).readAsStringSync();
      expect(source, isNot(contains(".contains('restaurants')")), reason: path);
      expect(source, contains('SectionWords.restaurant'), reason: path);
    }
    // Dine-in decides first; the English name is the fallback, the French one never.
    expect(SectionWords.isRestaurant(SectionModel(name: 'Chez Mama', dineInActive: true)), isTrue);
    expect(SectionWords.isRestaurant(SectionModel(name: 'Restaurants', names: const {'en': 'Restaurants', 'fr': 'Restos'})), isTrue);
    expect(SectionWords.isRestaurant(SectionModel(name: 'Food Grocery', names: const {'en': 'Food Grocery', 'fr': 'Restaurant du coin'})), isFalse);
  });

  test('the words follow the section the customer is in', () {
    Constant.sectionConstantModel = _grocery;
    expect(SectionWords.restaurant, isFalse);
    expect(SectionWords.pick('Menu', 'Products'), 'Products');
    Constant.sectionConstantModel = _restaurants;
    expect(SectionWords.pick('Menu', 'Products'), 'Menu');
  });

  test('every neutral text is in English, French and Arabic, without a restaurant word', () {
    for (final key in _neutral) {
      expect(enUS[key], isNotNull, reason: key);
      for (final words in [frFR, arAR]) {
        expect(words[key], isNotNull, reason: key);
        expect(words[key], isNot(matches(_restaurantWords)), reason: '$key -> ${words[key]}');
      }
    }
  });

  testWidgets('in French, Food Grocery says Produits and boutique', (tester) async {
    Constant.sectionConstantModel = _grocery;
    await tester.pumpWidget(GetMaterialApp(
      translationsKeys: {'en': enUS, 'fr': frFR},
      locale: const Locale('fr'),
      home: Builder(builder: (_) => Column(children: [
        Text(SectionWords.pick('Menu', 'Products')),
        Text(SectionWords.pick('No Restaurant found', 'No Store found')),
      ])),
    ));
    expect(find.text('Produits'), findsOneWidget);
    expect(find.text('Aucune boutique trouvée'), findsOneWidget);
  });

  // The screens shared by every delivery section no longer show a restaurant
  // text unconditionally (a screen used only by dine-in may).
  test('shared screens ask the section before a restaurant word', () {
    const shared = [
      'lib/screen_ui/multi_vendor_service/restaurant_details_screen/restaurant_details_screen.dart',
      'lib/screen_ui/multi_vendor_service/home_screen/restaurant_list_screen.dart',
      'lib/screen_ui/multi_vendor_service/home_screen/category_restaurant_screen.dart',
      'lib/screen_ui/multi_vendor_service/chat_screens/restaurant_inbox_screen.dart',
      'lib/screen_ui/multi_vendor_service/cart_screen/cart_screen.dart',
      'lib/service/cart_provider.dart',
      'lib/controllers/rate_product_controller.dart',
    ];
    final RegExp bare = RegExp(r'''["'][^"'\n]*(Restaurant|restaurant|Menu|food item)[^"'\n]*["']\.tr''');
    for (final path in shared) {
      final String source = File(path).readAsStringSync();
      expect(bare.allMatches(source).map((m) => m.group(0)).toList(), isEmpty, reason: path);
      expect(source, contains('SectionWords.'), reason: path);
    }
    // The table booking card only where the section offers dine-in
    // (table_booking_dine_in_switch_test), veg / non-veg marks only in a restaurant section.
    expect(File(shared.first).readAsStringSync(), contains('if (SectionWords.offersDineIn(Constant.sectionConstantModel) && (vendor.dineInActive == true'));
    for (final path in [
      'lib/screen_ui/multi_vendor_service/restaurant_details_screen/restaurant_details_screen.dart',
      'lib/screen_ui/multi_vendor_service/search_screen/search_screen.dart',
      'lib/screen_ui/multi_vendor_service/favourite_screens/favourite_screen.dart',
    ]) {
      final String source = File(path).readAsStringSync();
      for (final m in RegExp(r'"Non Veg\."\.tr').allMatches(source)) {
        final String before = source.substring((m.start - 900).clamp(0, m.start), m.start);
        expect(before, contains('SectionWords.restaurant'), reason: path);
      }
    }
  });
}
