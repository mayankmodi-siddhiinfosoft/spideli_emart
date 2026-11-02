import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/themes/ds/ds.dart';

/// A one-word button label is never broken mid-word: the order card's
/// "Delivered" read "Delivere / d" next to "Cancel Order" and the chat button.
void main() {
  Widget host(Widget child) => GetMaterialApp(
    theme: DsTheme.light(),
    home: Scaffold(body: Padding(padding: const EdgeInsets.all(32), child: child)),
  );

  /// The accepted order card's action row, as on the home screen.
  Widget actionRow(String action) => Row(
    children: [
      Expanded(child: DsButton.dangerTonal(label: 'Cancel Order', onPressed: () {})),
      DsGap.md,
      Expanded(child: DsButton.primary(label: action, icon: Icons.task_alt_rounded, onPressed: () {})),
      DsGap.sm,
      DsIconButton(semanticLabel: 'Chat', variant: DsIconButtonVariant.brand, size: 48, onPressed: () {}, child: const Icon(Icons.chat_bubble_outline)),
    ],
  );

  /// Height of one line of a button label at its own style.
  double oneLine(WidgetTester tester, String text) {
    final RenderParagraph p = tester.renderObject(find.text(text));
    return p.text.style!.fontSize! * (p.text.style!.height ?? 1.4) * 1.5;
  }

  for (final double width in [320.0, 360.0, 392.0]) {
    testWidgets('"Delivered" stays on one line on a $width-wide phone', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host(actionRow('Delivered')));
      expect(tester.takeException(), isNull);
      final RenderParagraph p = tester.renderObject(find.text('Delivered'));
      expect(p.didExceedMaxLines, isFalse);
      expect(p.size.height, lessThan(oneLine(tester, 'Delivered')));
    });
  }

  testWidgets('a label with spaces still wraps between words', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(actionRow('Mark as Completed')));
    expect(tester.takeException(), isNull);
    final RenderParagraph p = tester.renderObject(find.text('Mark as Completed'));
    expect(p.maxLines, 2);
    expect(p.size.height, greaterThan(oneLine(tester, 'Mark as Completed')));
  });

  testWidgets('a one-word label that fits is not scaled', (tester) async {
    await tester.pumpWidget(host(Center(child: DsButton.primary(label: 'Delivered', onPressed: () {}))));
    final RenderParagraph p = tester.renderObject(find.text('Delivered'));
    final FittedBox box = tester.widget(find.ancestor(of: find.text('Delivered'), matching: find.byType(FittedBox)));
    expect(box.fit, BoxFit.scaleDown);
    expect(tester.getSize(find.byType(FittedBox)).width, closeTo(p.size.width, 0.01));
  });
}
