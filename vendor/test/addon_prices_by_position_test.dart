import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/add_product_controller.dart';
import 'package:vendor/models/product_model.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';

/// A product's add-ons are two lists, `addOnsTitle` and `addOnsPrice`, paired
/// by position (as the customer app reads them). The product form found each
/// price by its title (`indexOf`), so of two add-ons with the same title the
/// second got the first one's price, and saving the product kept it so.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFirebaseFirestore db;

  /// The product form, opened on a product with these add-ons.
  Future<AddProductController> form(List<String> titles, List<String> prices) async {
    Get.routing.args = {
      'productModel': ProductModel.fromJson({
        'id': 'p1',
        'name': 'Burger',
        'description': 'A burger',
        'price': '1000',
        'disPrice': '0',
        'quantity': -1,
        'vendorID': 'v1',
        'categoryID': 'c1',
        'section_id': 'resto',
        'photos': <dynamic>[],
        'addOnsTitle': titles,
        'addOnsPrice': prices,
      }),
    };
    final AddProductController c = AddProductController();
    await c.getArgument();
    return c;
  }

  List<(String?, String?)> addOns(AddProductController c) => [for (final a in c.addonsList) (a.lable, a.value)];

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.userModel = UserModel(id: 'u1', vendorID: 'v1', sectionId: 'resto');
    Constant.selectedSection = SectionModel(id: 'resto', serviceTypeFlag: 'delivery-service');
    Constant.taxProductList = [];
    await db.doc('vendors/v1').set({'id': 'v1', 'title': 'Grill', 'section_id': 'resto', 'categoryID': ['c1']});
    await db.doc('vendor_categories/c1').set({'id': 'c1', 'title': 'Burgers', 'section_id': 'resto', 'publish': true});
  });

  tearDown(() {
    Get.routing.args = null;
    Constant.userModel = null;
    Constant.selectedSection = null;
    Constant.taxProductList = [];
  });

  test('two add-ons with the same title keep their own prices (the second had the first one\'s)', () async {
    final c = await form(['Cheese', 'Sauce', 'Cheese'], ['100', '50', '250']);
    expect(addOns(c), [('Cheese', '100'), ('Sauce', '50'), ('Cheese', '250')]);
  });

  test('add-ons with titles of their own, as before', () async {
    final c = await form(['Cheese', 'Bacon', 'Egg'], ['100', '300', '150']);
    expect(addOns(c), [('Cheese', '100'), ('Bacon', '300'), ('Egg', '150')]);
  });

  test('a product without add-ons opens without any', () async {
    final c = await form([], []);
    expect(c.addonsList, isEmpty);
    expect(c.isLoading.value, isFalse);
  });

  test('a shorter price list: an add-on without a price of its own is found by title, as before (by position it threw)', () async {
    final c = await form(['Cheese', 'Sauce', 'Cheese'], ['100', '50']);
    expect(addOns(c), [('Cheese', '100'), ('Sauce', '50'), ('Cheese', '100')]);
    expect(c.isLoading.value, isFalse);
  });
}
