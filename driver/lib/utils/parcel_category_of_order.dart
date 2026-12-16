import 'package:driver/models/parcel_category.dart';
import 'package:driver/models/parcel_order_model.dart';

/// The category of a parcel order, for its icon on the search card and the
/// details screen.
///
/// The customer app saves the category's id (`parcelCategoryID`) and a copy
/// of its title (`parcelType`). The title is the admin's to edit: after a
/// rename it matched nothing and the icon was gone from every earlier order.
/// The id decides; an order saved without one (or whose category is no
/// longer listed) is matched by its title, as before.
abstract final class ParcelCategoryOfOrder {
  /// The category of [order] in [categories]; an empty one when none.
  static ParcelCategory find(Iterable<ParcelCategory> categories, ParcelOrderModel order) {
    final String id = order.parcelCategoryID ?? '';
    if (id.trim().isNotEmpty) {
      for (final ParcelCategory category in categories) {
        if (category.id == id) return category;
      }
    }
    for (final ParcelCategory category in categories) {
      if (category.title?.toLowerCase().trim() == order.parcelType?.toLowerCase().trim()) return category;
    }
    return ParcelCategory();
  }
}
