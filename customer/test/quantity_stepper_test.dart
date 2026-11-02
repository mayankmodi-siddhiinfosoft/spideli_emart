import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/quantity_stepper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Bug #21 — a typed quantity (e.g. 80) replaces eighty taps on "+", and has
/// to land inside what the product allows.
void main() {
  group('clampQuantity', () {
    test('keeps a value inside the range', () {
      expect(clampQuantity(80, minQuantity: 15, maxQuantity: 200), 80);
    });

    test('raises a value below the wholesale pack floor', () {
      expect(clampQuantity(3, minQuantity: 15, maxQuantity: 200), 15);
    });

    test('caps a value above available stock', () {
      expect(clampQuantity(500, minQuantity: 1, maxQuantity: 120), 120);
    });

    test('treats -1 stock as unlimited', () {
      expect(clampQuantity(5000, minQuantity: 1, maxQuantity: -1), 5000);
    });

    test('never returns less than one when zero is not allowed', () {
      expect(clampQuantity(0, minQuantity: 1, maxQuantity: -1), 1);
      expect(clampQuantity(-4, minQuantity: 1, maxQuantity: -1), 1);
    });

    test('zero is kept on a cart line, where it removes the line', () {
      expect(clampQuantity(0, minQuantity: 15, maxQuantity: 200, allowZero: true), 0);
      expect(clampQuantity(-2, minQuantity: 15, maxQuantity: 200, allowZero: true), 0);
    });

    test('a minimum of zero still floors at one', () {
      expect(clampQuantity(1, minQuantity: 0, maxQuantity: -1), 1);
    });
  });

  // The product sheet's bottom bar: the stepper at its own width and "Add item"
  // filling the rest. Held at a third of the bar instead, it overflowed on a
  // 392dp phone (two 48dp tap targets and the number need about 121dp).
  group('product sheet bar', () {
    Widget bar() => GetMaterialApp(
      theme: DsTheme.light(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(DsSpace.lg),
            child: Row(
              children: [
                QuantityStepper(
                  quantity: 120,
                  label: 'Classic Beef Burger',
                  buttonSize: 36,
                  minHeight: 48,
                  onQuantity: (_) {},
                  onRemove: () {},
                  onAdd: () {},
                ),
                const DsGap(DsSpace.md),
                Expanded(child: DsButton.primary(label: 'Add item ₹ 1,234.50', size: DsButtonSize.lg, expand: true, onPressed: () {})),
              ],
            ),
          ),
        ),
      ),
    );

    for (final double width in [320.0, 360.0, 392.0]) {
      testWidgets('fits a $width-wide phone without overflowing', (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(bar());
        expect(tester.takeException(), isNull);
        expect(find.text('120'), findsOneWidget);
      });
    }
  });
}
