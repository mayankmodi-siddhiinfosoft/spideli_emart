// Client point 43, in the Store app: "Each section should only display its own
// dedicated brands (for instance, Adidas should not appear in the Electronics
// section)."
//
// The product form offered every brand, so an Electronics store could give a
// product a Fashion brand. A brand is made for one section in the admin
// (`brands/{id}.sectionId`); the form now offers the brands of the store's
// own section, and keeps on an older product the brand it already has.
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/add_product_controller.dart';
import 'package:vendor/models/brands_model.dart';
import 'package:vendor/models/product_model.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';

const String _fashion = '6285dd3281531';
const String _electronics = '6b088a82aa5f2';

/// A brand as the admin saves it ([shown]: its Publish switch).
Map<String, dynamic> _brand(String id, String title, {String? section, bool? shown = true}) => {
      'id': id,
      'title': title,
      'photo': 'https://example.com/$id.png',
      'sectionId': ?section,
      'is_publish': ?shown,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the brands a store is offered (pure)', () {
    final List<BrandsModel> all = [
      BrandsModel.fromJson(_brand('b1', 'Adidas', section: _fashion)),
      BrandsModel.fromJson(_brand('b2', 'HP', section: _electronics)),
      BrandsModel.fromJson(_brand('b3', 'NIKE', section: _fashion)),
      BrandsModel.fromJson(_brand('b4', 'Old brand')),
    ];

    List<String?> titles(String? section, {String? keep}) => [for (final b in BrandsModel.ofSection(all, section, keep: keep)) b.title];

    test('only the brands of the store\'s section, in the order they came', () {
      expect(titles(_electronics), ['HP']);
      expect(titles(_fashion), ['Adidas', 'NIKE']);
      expect(titles('another_section'), isEmpty);
    });

    test('a brand that names no section is offered to none; no section, no brand', () {
      expect(titles(null), isEmpty);
      expect(titles(''), isEmpty);
    });

    test('the brand a product already has stays in its list, once', () {
      expect(titles(_electronics, keep: 'b1'), ['Adidas', 'HP']);
      expect(titles(_electronics, keep: 'b2'), ['HP']);
      expect(titles(_electronics, keep: ''), ['HP']);
      expect(titles(_electronics, keep: 'deleted_brand'), ['HP']);
    });

    test('a brand the admin does not show is not offered (the customer app never lists it); a product that has it keeps it', () {
      final List<BrandsModel> some = [
        BrandsModel.fromJson(_brand('b2', 'HP', section: _electronics)),
        BrandsModel.fromJson(_brand('b5', 'Dell', section: _electronics, shown: false)),
        BrandsModel.fromJson(_brand('b6', 'Asus', section: _electronics, shown: null)),
      ];
      List<String?> offered({String? keep}) => [for (final b in BrandsModel.ofSection(some, _electronics, keep: keep)) b.title];
      expect(offered(), ['HP']);
      expect(offered(keep: 'b5'), ['HP', 'Dell']);
    });
  });

  group('the product form', () {
    late FakeFirebaseFirestore db;

    /// The store's product form, loaded: for a new product, or for [product].
    Future<AddProductController> form({ProductModel? product}) async {
      Get.routing.args = product == null ? null : {'productModel': product};
      final AddProductController c = AddProductController();
      await c.getArgument();
      return c;
    }

    List<String?> offered(AddProductController c) => [for (final b in c.brandsList) b.title];

    /// A product of the store, as it is saved.
    ProductModel product({String? brand}) => ProductModel.fromJson({
          'id': 'p1',
          'name': 'Laptop',
          'description': 'A laptop',
          'price': '1000',
          'disPrice': '0',
          'quantity': -1,
          'vendorID': 'v1',
          'categoryID': 'c1',
          'section_id': _electronics,
          'photos': <dynamic>[],
          'addOnsTitle': <dynamic>[],
          'addOnsPrice': <dynamic>[],
          'brandID': ?brand,
        });

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.userModel = UserModel(id: 'u1', vendorID: 'v1', sectionId: _electronics);
      Constant.selectedSection = SectionModel(id: _electronics, serviceTypeFlag: 'ecommerce-service');
      Constant.taxProductList = [];
      await db.doc('vendors/v1').set({'id': 'v1', 'title': 'Tech store', 'section_id': _electronics, 'categoryID': ['c1']});
      await db.doc('vendor_categories/c1').set({'id': 'c1', 'title': 'Laptops', 'section_id': _electronics, 'publish': true});
      for (final b in [
        _brand('b1', 'Adidas', section: _fashion),
        _brand('b2', 'HP', section: _electronics),
        _brand('b3', 'NIKE', section: _fashion),
        _brand('b4', 'Old brand'),
      ]) {
        await db.collection('brands').doc(b['id'] as String).set(b);
      }
    });

    tearDown(() {
      Get.routing.args = null;
      Constant.userModel = null;
      Constant.selectedSection = null;
      Constant.taxProductList = [];
    });

    test('a new product in an Electronics store is offered HP, not Adidas (the client\'s case)', () async {
      final c = await form();
      expect(offered(c), ['HP']);
      expect(c.selectedBrands.value.id, isNull);
      expect(c.isLoading.value, isFalse);
    });

    test('a Fashion store is offered Fashion\'s brands only', () async {
      await db.doc('vendors/v1').update({'section_id': _fashion});
      Constant.userModel = UserModel(id: 'u1', vendorID: 'v1', sectionId: _fashion);
      Constant.selectedSection = SectionModel(id: _fashion, serviceTypeFlag: 'ecommerce-service');
      final c = await form();
      expect(offered(c), unorderedEquals(['Adidas', 'NIKE']));
    });

    test('the store\'s own section decides, not the section last chosen on the phone', () async {
      Constant.selectedSection = SectionModel(id: _fashion, serviceTypeFlag: 'ecommerce-service');
      final c = await form();
      expect(offered(c), ['HP']);
    });

    test('a product with a brand of its section opens with it selected', () async {
      final c = await form(product: product(brand: 'b2'));
      expect(offered(c), ['HP']);
      expect(c.selectedBrands.value.title, 'HP');
      // The dropdown needs its value to be one of its items.
      expect(c.brandsList, contains(same(c.selectedBrands.value)));
    });

    test('an older product keeps the other section\'s brand it was given, and can change it', () async {
      final c = await form(product: product(brand: 'b1'));
      expect(offered(c), unorderedEquals(['Adidas', 'HP']));
      expect(c.selectedBrands.value.title, 'Adidas');
      expect(c.brandsList, contains(same(c.selectedBrands.value)));
      // Another product of the same store is not offered it.
      expect(offered(await form()), ['HP']);
    });

    test('a product whose brand was deleted opens without a brand (it used to fail)', () async {
      final c = await form(product: product(brand: 'deleted_brand'));
      expect(offered(c), ['HP']);
      expect(c.selectedBrands.value.id, isNull);
      expect(c.isLoading.value, isFalse);
    });

    test('a product without a brand opens with none selected', () async {
      final c = await form(product: product());
      expect(offered(c), ['HP']);
      expect(c.selectedBrands.value.id, isNull);
      expect(c.isLoading.value, isFalse);
    });

    test('the store app reads only its section\'s brands, never the whole list', () async {
      expect([for (final b in await FireStoreUtils.getBrands(_electronics)) b.title], ['HP']);
      expect([for (final b in await FireStoreUtils.getBrands(' $_fashion ')) b.title], unorderedEquals(['Adidas', 'NIKE']));
      expect(await FireStoreUtils.getBrands(null), isEmpty);
      expect(await FireStoreUtils.getBrands(''), isEmpty);
    });

    test('a store without a section is offered no brand rather than every brand', () async {
      await db.doc('vendors/v1').update({'section_id': ''});
      Constant.userModel = UserModel(id: 'u1', vendorID: 'v1');
      Constant.selectedSection = SectionModel(serviceTypeFlag: 'ecommerce-service');
      final c = await form();
      expect(offered(c), isEmpty);
    });

    test('one brand by id, and null when it was deleted', () async {
      expect((await FireStoreUtils.getBrandById('b1'))?.title, 'Adidas');
      expect(await FireStoreUtils.getBrandById('deleted_brand'), isNull);
    });
  });
}
