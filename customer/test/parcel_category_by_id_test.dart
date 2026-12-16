// The parcel order details show the order's category picture. The category
// was found by the order's `parcelType` (the category's title, copied at
// booking) against the categories' titles, which the admin can rename: after
// a rename, older orders lost their picture, or showed another category's.
// The order's `parcelCategoryID` (written at booking with the title) now
// finds it; the title only for an order saved without the id.
import 'package:customer/controllers/parcel_order_details_controller.dart';
import 'package:customer/models/parcel_order_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const String _doc = 'https://example.com/doc.png';
const String _box = 'https://example.com/box.png';

void main() {
  late FakeFirebaseFirestore db;

  /// The parcel section's categories as the admin keeps them now.
  Future<void> categories(Map<String, String> titles) async {
    int order = 0;
    for (final MapEntry<String, String> c in titles.entries) {
      await db.doc('parcel_categories/${c.key}').set({
        'id': c.key,
        'title': c.value,
        'image': c.key == 'cat_doc' ? _doc : _box,
        'publish': true,
        'sectionId': 'sec_parcel',
        'set_order': order++,
      });
    }
  }

  /// The details of [order], with the categories read as the screen reads them.
  Future<ParcelOrderDetailsController> details(Map<String, dynamic> order) async {
    final ParcelOrderDetailsController controller = ParcelOrderDetailsController();
    controller.parcelOrder.value = ParcelOrderModel.fromJson({'id': 'p1', 'sectionId': 'sec_parcel', 'status': 'Order Placed', ...order});
    await controller.loadParcelCategories();
    expect(controller.parcelCategory, isNotEmpty);
    return controller;
  }

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
  });

  group('an order saved with its category id', () {
    test('finds its category by the id, as booked', () async {
      await categories({'cat_doc': 'Document', 'cat_box': 'Small box'});
      final ParcelOrderDetailsController c = await details({'parcelType': 'Document', 'parcelCategoryID': 'cat_doc'});
      expect((c.getSelectedCategory()?.id, c.getSelectedCategory()?.image), ('cat_doc', _doc));
    });

    test('still finds it once the admin renamed the category (it showed no picture)', () async {
      await categories({'cat_doc': 'Documents & letters', 'cat_box': 'Small box'});
      final ParcelOrderDetailsController c = await details({'parcelType': 'Document', 'parcelCategoryID': 'cat_doc'});
      expect((c.getSelectedCategory()?.id, c.getSelectedCategory()?.image), ('cat_doc', _doc));
    });

    test('keeps its own picture when another category was renamed to its old title', () async {
      await categories({'cat_doc': 'Letters', 'cat_box': 'Document'});
      final ParcelOrderDetailsController c = await details({'parcelType': 'Document', 'parcelCategoryID': 'cat_doc'});
      expect((c.getSelectedCategory()?.id, c.getSelectedCategory()?.image), ('cat_doc', _doc));
    });

    test('a category no longer listed: the title it copied, as before', () async {
      await categories({'cat_doc': 'Document', 'cat_box': 'Small box'});
      final ParcelOrderDetailsController c = await details({'parcelType': 'Small box', 'parcelCategoryID': 'cat_gone'});
      expect(c.getSelectedCategory()?.id, 'cat_box');
    });
  });

  group('an order saved without the id: its title, as before', () {
    test('found by title, whatever the case and spaces', () async {
      await categories({'cat_doc': 'Document', 'cat_box': 'Small box'});
      expect((await details({'parcelType': ' small BOX '})).getSelectedCategory()?.id, 'cat_box');
      // The booking writes '' when it had no category id.
      expect((await details({'parcelType': 'Document', 'parcelCategoryID': ''})).getSelectedCategory()?.id, 'cat_doc');
    });

    test('a category renamed since is not found: no picture, as before', () async {
      await categories({'cat_doc': 'Documents & letters', 'cat_box': 'Small box'});
      final ParcelOrderDetailsController c = await details({'parcelType': 'Document'});
      expect(c.getSelectedCategory()?.id, isNull);
      expect(c.getSelectedCategory()?.image, isNull);
    });
  });
}
