import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/models/attributes_model.dart';
import 'package:vendor/models/vendor_category_model.dart';

/// The product form's attributes and the store form's categories are
/// multi-selects of admin items. They told two items apart by title, the
/// admin's wording: two attributes named "Size" (clothes, shoes), or two
/// categories with the same name, were the same item - both shown selected,
/// both removed together, never both saved. They are now told apart by id,
/// the document they come from; by title only for an item without an id.
void main() {
  group('attributes (Add product)', () {
    final AttributesModel clothesSize = AttributesModel.fromJson({'id': 'a1', 'title': 'Size'});
    final AttributesModel shoesSize = AttributesModel.fromJson({'id': 'a2', 'title': 'Size'});

    test('two attributes with the same title are two attributes (they were one)', () {
      expect(AttributesModel.isSame(clothesSize, shoesSize), isFalse);
      expect(AttributesModel.isSame(shoesSize, clothesSize), isFalse);
    });

    test('the same attribute, also once the admin renamed it', () {
      expect(AttributesModel.isSame(clothesSize, AttributesModel.fromJson({'id': 'a1', 'title': 'Size'})), isTrue);
      expect(AttributesModel.isSame(clothesSize, AttributesModel.fromJson({'id': 'a1', 'title': 'Taille'})), isTrue);
      expect(AttributesModel.isSame(clothesSize, AttributesModel.fromJson({'id': 'a3', 'title': 'Colour'})), isFalse);
    });

    test('an attribute saved without an id: by title, as before', () {
      final AttributesModel noId = AttributesModel.fromJson({'title': 'Colour'});
      expect(noId.id, isNull);
      expect(AttributesModel.isSame(noId, AttributesModel.fromJson({'title': 'Colour'})), isTrue);
      expect(AttributesModel.isSame(noId, AttributesModel.fromJson({'id': 'a3', 'title': 'Colour'})), isTrue);
      expect(AttributesModel.isSame(noId, AttributesModel(id: '', title: 'Colour')), isTrue);
      expect(AttributesModel.isSame(noId, AttributesModel.fromJson({'title': 'Size'})), isFalse);
    });

    test('the product form\'s multi-select compares by it', () {
      final String form = File('lib/app/product_screens/add_product_screen.dart').readAsStringSync();
      expect(form, contains('compareFn: AttributesModel.isSame'));
      expect(form, isNot(contains('i1.title == i2.title')));
    });
  });

  group('categories (store form)', () {
    final VendorCategoryModel burgers = VendorCategoryModel.fromJson({'id': 'c1', 'title': 'Burgers'});
    final VendorCategoryModel burgersToo = VendorCategoryModel.fromJson({'id': 'c2', 'title': 'Burgers'});

    test('two categories with the same title are two categories (they were one)', () {
      expect(VendorCategoryModel.isSame(burgers, burgersToo), isFalse);
    });

    test('the same category, also once the admin renamed it', () {
      expect(VendorCategoryModel.isSame(burgers, VendorCategoryModel.fromJson({'id': 'c1', 'title': 'Burgers'})), isTrue);
      expect(VendorCategoryModel.isSame(burgers, VendorCategoryModel.fromJson({'id': 'c1', 'title': 'Hamburgers'})), isTrue);
    });

    test('a category saved without an id: by title, as before', () {
      final VendorCategoryModel noId = VendorCategoryModel.fromJson({'title': 'Pizza'});
      expect(noId.id, '');
      expect(VendorCategoryModel.isSame(noId, VendorCategoryModel.fromJson({'title': 'Pizza'})), isTrue);
      expect(VendorCategoryModel.isSame(noId, VendorCategoryModel.fromJson({'id': 'c9', 'title': 'Pizza'})), isTrue);
      expect(VendorCategoryModel.isSame(noId, VendorCategoryModel(title: 'Pizza')), isTrue);
      expect(VendorCategoryModel.isSame(noId, VendorCategoryModel.fromJson({'title': 'Sushi'})), isFalse);
    });

    test('the store form\'s multi-select compares by it', () {
      final String form = File('lib/app/add_restaurant_screen/add_restaurant_screen.dart').readAsStringSync();
      expect(form, contains('compareFn: VendorCategoryModel.isSame'));
      expect(form, isNot(contains('i1.title == i2.title')));
    });
  });
}
