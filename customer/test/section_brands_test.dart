// Client point 43: "When adding a new e-commerce or online shopping section
// (for example: Electronics), ensure that brands associated with the Fashion
// category are not displayed there. Each section should only display its own
// dedicated brands (for instance, Adidas should not appear in the Electronics
// section)."
//
// The e-commerce home read every published brand, whatever its section. A
// brand is made for one section in the admin (`brands/{id}.sectionId`), and
// the home now asks for the brands of the section the customer is in.
import 'package:customer/constant/constant.dart';
import 'package:customer/models/brands_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const String _fashion = '6285dd3281531';
const String _electronics = '6b088a82aa5f2';
const String _groceries = 'section_without_brands';

/// A brand as the admin saves it.
Map<String, dynamic> _brand(String id, String title, {String? section, bool publish = true}) => {
      'id': id,
      'title': title,
      'photo': 'https://example.com/$id.png',
      'sectionId': ?section,
      'is_publish': publish,
    };

void main() {
  group('the brands of a section (pure)', () {
    final List<BrandsModel> all = [
      BrandsModel.fromJson(_brand('b1', 'Adidas', section: _fashion)),
      BrandsModel.fromJson(_brand('b2', 'HP', section: _electronics)),
      BrandsModel.fromJson(_brand('b3', 'NIKE', section: _fashion)),
      BrandsModel.fromJson(_brand('b4', 'Old brand')),
      BrandsModel.fromJson(_brand('b5', 'Blank', section: '  ')),
    ];

    List<String?> titles(String? section) => [for (final b in BrandsModel.ofSection(all, section)) b.title];

    test('each section gets its own, in the order they came', () {
      expect(titles(_fashion), ['Adidas', 'NIKE']);
      expect(titles(_electronics), ['HP']);
    });

    test('a section without brands gets none', () {
      expect(titles(_groceries), isEmpty);
    });

    test('a brand that names no section belongs to none, and no section means no brand', () {
      expect(titles(null), isEmpty);
      expect(titles(''), isEmpty);
      expect(titles('  '), isEmpty);
    });

    test('spaces around an id do not hide a brand', () {
      expect(titles(' $_electronics '), ['HP']);
      expect(BrandsModel.fromJson(_brand('b6', 'Dell', section: ' $_electronics ')).isOf(_electronics), isTrue);
    });
  });

  group('the brands the e-commerce home shows', () {
    late FakeFirebaseFirestore db;

    Future<List<String?>> shown(String? section) async {
      Constant.sectionConstantModel = section == null ? null : SectionModel(id: section);
      return [for (final b in await FireStoreUtils.getBrandList()) b.title];
    }

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      for (final b in [
        _brand('b1', 'Adidas', section: _fashion),
        _brand('b2', 'HP', section: _electronics),
        _brand('b3', 'NIKE', section: _fashion),
        _brand('b4', 'Hidden phone brand', section: _electronics, publish: false),
        _brand('b5', 'Old brand'),
      ]) {
        await db.collection('brands').doc(b['id'] as String).set(b);
      }
    });

    tearDown(() => Constant.sectionConstantModel = null);

    test('Electronics shows its own brand, and none of Fashion\'s (the client\'s case)', () async {
      final brands = await shown(_electronics);
      expect(brands, ['HP']);
      expect(brands, isNot(contains('Adidas')));
    });

    test('Fashion keeps its brands, without Electronics\'', () async {
      expect(await shown(_fashion), unorderedEquals(['Adidas', 'NIKE']));
    });

    test('a brand the admin has not published stays hidden in its own section too', () async {
      expect(await shown(_electronics), isNot(contains('Hidden phone brand')));
    });

    test('a section without brands shows none, so the home has no "Top Brands" block', () async {
      expect(await shown(_groceries), isEmpty);
    });

    test('a brand with no section shows nowhere', () async {
      for (final s in [_fashion, _electronics, _groceries]) {
        expect(await shown(s), isNot(contains('Old brand')), reason: s);
      }
    });

    test('before a section is chosen, no brand is shown', () async {
      expect(await shown(null), isEmpty);
      expect(await shown(''), isEmpty);
    });
  });

  group('a brand\'s products', () {
    late FakeFirebaseFirestore db;

    Future<List<String?>> listed(String? section, String brand) async {
      Constant.sectionConstantModel = section == null ? null : SectionModel(id: section);
      return [for (final p in await FireStoreUtils.getProductListByBrandId(brand)) p.name];
    }

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      for (final p in [
        {'id': 'p1', 'name': 'Adidas shirt', 'brandID': 'b1', 'section_id': _fashion, 'publish': true},
        // A store gave a laptop the Adidas brand before brands followed the section.
        {'id': 'p2', 'name': 'Laptop', 'brandID': 'b1', 'section_id': _electronics, 'publish': true},
        {'id': 'p3', 'name': 'Hidden shoe', 'brandID': 'b1', 'section_id': _fashion, 'publish': false},
        {'id': 'p4', 'name': 'Nike cap', 'brandID': 'b3', 'section_id': _fashion, 'publish': true},
      ]) {
        await db.collection('vendor_products').doc(p['id'] as String).set(p);
      }
    });

    tearDown(() => Constant.sectionConstantModel = null);

    test('only the products of the section the customer is in', () async {
      expect(await listed(_fashion, 'b1'), ['Adidas shirt']);
      expect(await listed(_electronics, 'b1'), ['Laptop']);
    });

    test('no other brand\'s products and no unpublished product', () async {
      expect(await listed(_fashion, 'b1'), isNot(contains('Nike cap')));
      expect(await listed(_fashion, 'b1'), isNot(contains('Hidden shoe')));
    });

    test('before a section is chosen, none', () async {
      expect(await listed(null, 'b1'), isEmpty);
    });
  });
}
