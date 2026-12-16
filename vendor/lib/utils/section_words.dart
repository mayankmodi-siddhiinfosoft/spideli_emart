// Client point 44 (spec F44): "Ensure that terms related to the Restaurant
// category remain strictly tied to that section and do not appear in other
// categories." Restaurant words (restaurant, menu, veg / non-veg, table
// booking, dine-in) stay in the Restaurants section; every kind of store uses
// the same screens, so a shared screen asks here which words fit the store's
// section.
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/section_model.dart';
import 'package:get/get.dart';

class SectionWords {
  SectionWords._();

  /// A restaurant section: dine-in on (only Restaurants has it), or named
  /// "Restaurant(s)". Food Grocery, Cosmetic, Gas, Fashion... are not.
  /// No flag tells a restaurant from the other delivery sections (all
  /// `delivery-service`), so the English `name` (never the shown one, F62)
  /// stays the fallback. Every screen asks here, never a name of its own.
  static bool isRestaurant(SectionModel? section) => section?.dineInActive == true || (section?.name ?? '').toLowerCase().contains('restaurant');

  /// Whether the store's section is a restaurant section.
  static bool get restaurant => isRestaurant(Constant.selectedSection);

  /// [restaurantWords] in a restaurant section, [neutralWords] elsewhere,
  /// translated.
  static String pick(String restaurantWords, String neutralWords) => (restaurant ? restaurantWords : neutralWords).tr;
}
