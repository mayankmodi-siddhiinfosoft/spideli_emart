import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/models/cart_product_model.dart';

/// Order lines written by the customer app with add-ons at their OWN
/// quantities (2 × Organic Eggs, 3 × Cold Pack, 1 × Insulated Bag), next to
/// a legacy line whose add-ons came once per product unit.
Map<String, dynamic> eggsLine() => {
  'id': 'eggs',
  'name': 'Organic Eggs',
  'price': '500',
  'discountPrice': '0',
  'quantity': 2,
  'extras_price': '82.5',
  'extras': ['Cold Pack', 'Insulated Bag'],
  'addons': [
    {'name': 'Cold Pack', 'price': '33', 'quantity': 3},
    {'name': 'Insulated Bag', 'price': '66', 'quantity': 1},
  ],
};

void main() {
  test('add-ons are charged at their own quantities, not the product quantity', () {
    final CartProductModel line = CartProductModel.fromJson(eggsLine());
    expect(line.hasAddonQuantities, isTrue);
    expect(line.addonsTotal, 165);
    expect(line.addonLines.map((e) => '${e.name} x${e.quantity} = ${e.subtotal}'), ['Cold Pack x3 = 99.0', 'Insulated Bag x1 = 66.0']);
  });

  test('rewriting the products array keeps the add-on quantities', () {
    final Map<String, dynamic> json = CartProductModel.fromJson(eggsLine()).toJson();
    expect(json['addons'], eggsLine()['addons']);
    expect(json['extras_price'], '82.5');
    expect(json['extras'], ['Cold Pack', 'Insulated Bag']);
  });

  test('a legacy line keeps its total and lists each add-on once per product unit', () {
    final CartProductModel legacy = CartProductModel.fromJson({'id': 'eggs', 'price': '500', 'quantity': 2, 'extras_price': '99', 'extras': ['Cold Pack', 'Insulated Bag']});
    expect(legacy.hasAddonQuantities, isFalse);
    expect(legacy.addonsTotal, 198);
    expect(legacy.addonLines.map((e) => '${e.name} x${e.quantity}'), ['Cold Pack x2', 'Insulated Bag x2']);
    expect(legacy.toJson().containsKey('addons'), isFalse);
  });

  test('a line without add-ons lists none', () {
    final CartProductModel plain = CartProductModel.fromJson({'id': 'eggs', 'price': '500', 'quantity': 1, 'extras_price': '0', 'extras': []});
    expect(plain.addonLines, isEmpty);
    expect(plain.addonsTotal, 0);
  });
}
