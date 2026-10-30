import 'dart:convert';

import 'package:customer/constant/constant.dart';
import 'package:customer/models/admin_commission_model.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/line_addons_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Add-ons ordered at their OWN quantities, independent of the product's:
/// the worked example is 2 × Organic Eggs with 3 × Cold Pack and 1 ×
/// Insulated Bag.
CartProductModel eggsLine({int quantity = 2}) => CartProductModel(
  id: 'eggs',
  name: 'Organic Eggs',
  price: '500',
  discountPrice: '0',
  vendorID: 'v1',
  quantity: quantity,
  extrasPrice: '0',
  extras: const ['Cold Pack', 'Insulated Bag'],
  addons: [CartAddon(name: 'Cold Pack', price: '33', quantity: 3), CartAddon(name: 'Insulated Bag', price: '66', quantity: 1)],
  taxSetting: const [],
);

void main() {
  group('addonsTotal', () {
    test('each add-on at its own quantity, not multiplied by the product quantity', () {
      expect(eggsLine().addonsTotal, 3 * 33 + 1 * 66);
      expect(eggsLine(quantity: 5).addonsTotal, 165);
      expect(eggsLine(quantity: 1).addonsTotal, 165);
    });

    test('a legacy line (no addons) keeps extras_price per product unit', () {
      final CartProductModel legacy = CartProductModel.fromJson({
        'id': 'eggs',
        'price': '500',
        'quantity': 2,
        'extras_price': '99',
        'extras': ['Cold Pack', 'Insulated Bag'],
      });
      expect(legacy.addons, isNull);
      expect(legacy.hasAddonQuantities, isFalse);
      expect(legacy.addonsTotal, 198);
      // Listed once per product unit - what the old line charged.
      expect(legacy.addonLines.map((e) => '${e.name} x${e.quantity}'), ['Cold Pack x2', 'Insulated Bag x2']);
    });

    test('free add-ons are kept with their quantity and cost nothing', () {
      final CartProductModel line = eggsLine()..addons = [CartAddon(name: 'Napkins', price: '0', quantity: 4)];
      expect(line.addonsTotal, 0);
      expect(line.toJson()['addons'], [
        {'name': 'Napkins', 'price': '0', 'quantity': 4},
      ]);
    });
  });

  group('order line (Firestore products[])', () {
    test('writes every add-on with its own quantity', () {
      final Map<String, dynamic> json = eggsLine().toOrderLine().toJson();
      expect(json['quantity'], 2);
      expect(json['addons'], [
        {'name': 'Cold Pack', 'price': '33', 'quantity': 3},
        {'name': 'Insulated Bag', 'price': '66', 'quantity': 1},
      ]);
      expect(json['extras'], ['Cold Pack', 'Insulated Bag']);
    });

    test('a reader that predates addons computes the same total from extras_price', () {
      for (final int qty in [1, 2, 3, 7]) {
        final Map<String, dynamic> json = eggsLine(quantity: qty).toOrderLine().toJson();
        final double legacyTotal = double.parse(json['extras_price']) * (json['quantity'] as int);
        expect(legacyTotal, closeTo(165, 1e-9), reason: 'quantity $qty');
      }
    });

    test('reads back what it wrote', () {
      final CartProductModel back = CartProductModel.fromJson(eggsLine().toOrderLine().toJson());
      expect(back.addons!.map((e) => '${e.name} ${e.price} x${e.quantity}'), ['Cold Pack 33 x3', 'Insulated Bag 66 x1']);
      expect(back.addonsTotal, 165);
    });

    test('a legacy line is written exactly as before (no addons key)', () {
      final CartProductModel legacy = CartProductModel.fromJson({'id': 'eggs', 'price': '500', 'quantity': 2, 'extras_price': '99', 'extras': ['Cold Pack']});
      final Map<String, dynamic> json = legacy.toOrderLine().toJson();
      expect(json.containsKey('addons'), isFalse);
      expect(json['extras_price'], '99');
      expect(json['extras'], ['Cold Pack']);
    });
  });

  group('local cart row (sqflite)', () {
    test('round-trips the add-on quantities through the string columns', () {
      final Map<String, dynamic> row = eggsLine().toDbJson();
      expect(row['addons'], isA<String>());
      expect(jsonDecode(row['extras'] as String), ['Cold Pack', 'Insulated Bag']);
      final CartProductModel back = CartProductModel.fromJson(row);
      expect(back.addons!.map((e) => e.quantity), [3, 1]);
      expect(back.addonsTotal, 165);
    });

    test('a legacy row has no addons column value', () {
      final Map<String, dynamic> row = CartProductModel.fromJson({'id': 'eggs', 'price': '500', 'quantity': 1, 'extras_price': '0', 'extras': []}).toDbJson();
      expect(row['addons'], isNull);
      expect(CartProductModel.fromJson(row).addons, isNull);
    });
  });

  group('CartAddon.tryParseList', () {
    test('null when there is no list, so legacy is told apart from "none chosen"', () {
      expect(CartAddon.tryParseList(null), isNull);
      expect(CartAddon.tryParseList('null'), isNull);
      expect(CartAddon.tryParseList(<dynamic>[]), isEmpty);
    });

    test('drops entries without a name or a positive quantity', () {
      final List<CartAddon>? parsed = CartAddon.tryParseList([
        {'name': 'Cold Pack', 'price': '33', 'quantity': 3},
        {'name': 'Bag', 'price': 66, 'quantity': '2'},
        {'name': '', 'price': '1', 'quantity': 1},
        {'name': 'Zero', 'price': '1', 'quantity': 0},
        'junk',
      ]);
      expect(parsed!.map((e) => '${e.name} ${e.price} x${e.quantity}'), ['Cold Pack 33 x3', 'Bag 66 x2']);
    });
  });

  group('Constant.addOnCommissionPrice', () {
    tearDown(() => Constant.sectionConstantModel = null);

    test('a free add-on stays free under a fixed commission', () {
      Constant.sectionConstantModel = SectionModel(adminCommision: AdminCommission(isEnabled: true, amount: '10', commissionType: 'Fixed'));
      expect(Constant.addOnCommissionPrice(VendorModel(), '0'), '0');
      expect(double.parse(Constant.addOnCommissionPrice(VendorModel(), '33')), 43);
    });
  });

  group('LineAddonsView', () {
    final CurrencyModel fcfa = CurrencyModel(symbol: 'FCFA', symbolatright: true, decimal: 0);
    Widget host(Widget child) => GetMaterialApp(
      theme: DsTheme.light(),
      home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
    );

    testWidgets('shows each add-on with its quantity, unit price, subtotal and the total', (tester) async {
      await tester.pumpWidget(host(LineAddonsView(product: eggsLine(), currency: fcfa)));
      expect(find.text('165 FCFA'), findsOneWidget);
      expect(find.text('Cold Pack'), findsOneWidget);
      expect(find.text('3 × 33 FCFA = 99 FCFA'), findsOneWidget);
      expect(find.text('1 × 66 FCFA = 66 FCFA'), findsOneWidget);
    });

    testWidgets('in the cart each add-on stepper changes only that add-on', (tester) async {
      final List<String> calls = <String>[];
      await tester.pumpWidget(host(LineAddonsView(product: eggsLine(), currency: fcfa, onQuantity: (addon, qty) => calls.add('${addon.name} $qty'))));
      await tester.tap(find.bySemanticsLabel('Add item').first);
      await tester.tap(find.bySemanticsLabel('Remove').last);
      expect(calls, ['Cold Pack 4', 'Insulated Bag 0']);
    });

    testWidgets('a legacy line lists each add-on at the product quantity', (tester) async {
      final CartProductModel legacy = CartProductModel.fromJson({'id': 'eggs', 'price': '500', 'quantity': 2, 'extras_price': '99', 'extras': ['Cold Pack']});
      await tester.pumpWidget(host(LineAddonsView(product: legacy, currency: fcfa)));
      expect(find.text('Cold Pack × 2'), findsOneWidget);
      expect(find.text('198 FCFA'), findsOneWidget);
    });

    testWidgets('nothing for a line without add-ons', (tester) async {
      await tester.pumpWidget(host(LineAddonsView(product: eggsLine()..addons = [], currency: fcfa)));
      expect(find.text('Addons'), findsNothing);
    });
  });
}
