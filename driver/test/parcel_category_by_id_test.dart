import 'package:driver/controllers/parcel_order_details_controller.dart';
import 'package:driver/controllers/parcel_search_controller.dart';
import 'package:driver/models/parcel_category.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Name sweep 34 / 35: the category icon of a parcel order, on the search
/// card and on the details screen, is found by the category id saved at
/// booking (`parcelCategoryID`), not by the copy of its title (`parcelType`)
/// that the admin's rename leaves behind.
void main() {
  // "Documents" was renamed "Papers & letters" after the orders were booked;
  // "Food" never was.
  final List<ParcelCategory> categories = [
    ParcelCategory(id: 'cat_docs', title: 'Papers & letters', image: 'https://img.test/docs.png'),
    ParcelCategory(id: 'cat_food', title: 'Food', image: 'https://img.test/food.png'),
  ];

  ParcelCategory? onSearchCard(List<ParcelCategory> list, ParcelOrderModel order) =>
      (ParcelSearchController()..parcelCategory.value = list).getSelectedCategory(order);

  ParcelCategory? onDetails(List<ParcelCategory> list, ParcelOrderModel order) {
    final ParcelOrderDetailsController controller = ParcelOrderDetailsController()..parcelCategory.value = list;
    controller.parcelOrder.value = order;
    return controller.getSelectedCategory();
  }

  final Map<String, ParcelCategory? Function(List<ParcelCategory>, ParcelOrderModel)> screens = {
    'the search card': onSearchCard,
    'the details screen': onDetails,
  };

  screens.forEach((String screen, ParcelCategory? Function(List<ParcelCategory>, ParcelOrderModel) categoryOf) {
    group(screen, () {
      test('a renamed category keeps its icon on an order saved with its id', () {
        final ParcelOrderModel order = ParcelOrderModel(parcelCategoryID: 'cat_docs', parcelType: 'Documents');
        expect(categoryOf(categories, order)?.id, 'cat_docs');
        expect(categoryOf(categories, order)?.image, 'https://img.test/docs.png');
      });

      test('the id picks the right one of two categories with the same title', () {
        // Two parcel sections, each with its own "Documents".
        final List<ParcelCategory> twoSections = [
          ParcelCategory(id: 'cat_docs_a', title: 'Documents', image: 'https://img.test/a.png'),
          ParcelCategory(id: 'cat_docs_b', title: 'Documents', image: 'https://img.test/b.png'),
        ];
        final ParcelOrderModel order = ParcelOrderModel(parcelCategoryID: 'cat_docs_b', parcelType: 'Documents');
        expect(categoryOf(twoSections, order)?.image, 'https://img.test/b.png');
      });

      test('an order saved without the id is matched by its title, as before', () {
        expect(categoryOf(categories, ParcelOrderModel(parcelType: ' food '))?.image, 'https://img.test/food.png');
        expect(categoryOf(categories, ParcelOrderModel(parcelCategoryID: '', parcelType: 'Food'))?.image, 'https://img.test/food.png');
        // Nothing to find a renamed category by: no icon, as before.
        final ParcelCategory? renamed = categoryOf(categories, ParcelOrderModel(parcelType: 'Documents'));
        expect(renamed, isNotNull);
        expect(renamed!.image, isNull);
      });

      test('an id that is no longer listed falls back to the title', () {
        final ParcelOrderModel order = ParcelOrderModel(parcelCategoryID: 'cat_unpublished', parcelType: 'Food');
        expect(categoryOf(categories, order)?.image, 'https://img.test/food.png');
      });
    });
  });
}
