import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/checkout_add_more_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Checkout's "Need anything else?" card: the two lines of copy and an
/// "Add more" button that hands control to checkout (which opens the store).
void main() {
  Widget host(Widget child) => GetMaterialApp(
    theme: DsTheme.light(),
    home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
  );

  testWidgets('shows the prompt and an Add more button', (tester) async {
    await tester.pumpWidget(host(CheckoutAddMoreCard(onAddMore: () {})));
    expect(find.text('Need anything else?'), findsOneWidget);
    expect(find.text('Add more items, if you want.'), findsOneWidget);
    expect(find.widgetWithText(DsButton, 'Add more'), findsOneWidget);
  });

  testWidgets('Add more calls back once per tap', (tester) async {
    int taps = 0;
    await tester.pumpWidget(host(CheckoutAddMoreCard(onAddMore: () => taps++)));
    await tester.tap(find.text('Add more'));
    expect(taps, 1);
  });

  testWidgets('fits a narrow phone without overflowing', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(CheckoutAddMoreCard(onAddMore: () {})));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the button is outlined in the brand colour, with brand text', (tester) async {
    await tester.pumpWidget(host(CheckoutAddMoreCard(onAddMore: () {})));
    final BuildContext context = tester.element(find.byType(CheckoutAddMoreCard));
    final Color brand = context.dsColors.brandStrong;
    final Material button = tester.widget<Material>(find.descendant(of: find.byType(DsButton), matching: find.byType(Material)).first);
    expect((button.shape! as RoundedRectangleBorder).side.color, brand);
    expect(tester.widget<Text>(find.text('Add more')).style!.color, brand);
  });
}
