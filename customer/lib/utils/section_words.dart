// Client point 44 (spec F44): "Ensure that terms related to the Restaurant
// category remain strictly tied to that section and do not appear in other
// categories." Restaurant words (restaurant, menu, veg / non-veg, table
// booking, dine-in) stay in the Restaurants section; Restaurants, Food
// Grocery, Cosmetic and Gas share the delivery screens, so a shared screen
// asks here which words fit the section the customer is in.
import 'package:customer/constant/constant.dart';
import 'package:customer/models/section_model.dart';
import 'package:get/get.dart';

class SectionWords {
  SectionWords._();

  /// A restaurant section: dine-in on (only Restaurants has it), or named
  /// "Restaurant(s)". Food Grocery, Cosmetic, Gas, Fashion... are not.
  /// No flag tells a restaurant from the other delivery sections (all
  /// `delivery-service`), so the English `name` (never the shown one, F62)
  /// stays the fallback. Every screen asks here, never a name of its own.
  static bool isRestaurant(SectionModel? section) => section?.dineInActive == true || (section?.name ?? '').toLowerCase().contains('restaurant');

  /// Whether the section the customer is in is a restaurant section.
  static bool get restaurant => isRestaurant(Constant.sectionConstantModel);

  /// Whether [section] offers dine-in (the store page's table booking): its
  /// dine-in switch (`dine_in_active`, set by the admin) decides, whatever
  /// the section is called, as for the profile's Dining entry. A section
  /// saved without the switch keeps [isRestaurant]'s rule (named so).
  static bool offersDineIn(SectionModel? section) => section?.dineInActive ?? isRestaurant(section);

  /// [restaurantWords] in a restaurant section, [neutralWords] elsewhere,
  /// translated.
  static String pick(String restaurantWords, String neutralWords) => (restaurant ? restaurantWords : neutralWords).tr;
}
