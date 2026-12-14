import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Real Estate owner mode in Arabic (AVD, 11 Dec 2026): what the owner
/// types in French (a note, a reason, an answer to a client) is laid out by
/// its first letter, as Android's own fields do, so its full stop stays at
/// its end (as the Customer app's DsTextField.directionFromText); a list
/// row's chevron points forward.
void main() {
  testWidgets('a free-text field lays out what is typed by its first letter on an Arabic page', (tester) async {
    final TextEditingController c = TextEditingController();
    addTearDown(c.dispose);
    Future<void> field({bool fromText = true}) => tester.pumpWidget(
          MaterialApp(
            theme: DsTheme.light(),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(body: DsTextField(controller: c, directionFromText: fromText)),
            ),
          ),
        );
    TextDirection? typed() => tester.widget<EditableText>(find.byType(EditableText)).textDirection;
    await field();
    expect(typed(), isNull, reason: "empty: the page's");
    await tester.enterText(find.byType(EditableText), 'Le plombier passe vendredi.');
    await tester.pump();
    expect(typed(), TextDirection.ltr, reason: 'French typed: left to right');
    c.text = 'يمر السباك يوم الجمعة.';
    await tester.pump();
    expect(typed(), TextDirection.rtl, reason: 'Arabic: right to left');
    c.text = '12 34';
    await tester.pump();
    expect(typed(), isNull, reason: "no letter: the page's");
    c.text = 'Le plombier.';
    await field(fromText: false);
    expect(typed(), isNull, reason: "not asked for: the page's, as before");
    expect(tester.takeException(), isNull);
  });

  testWidgets("a list row's chevron points forward in Arabic: Flutter mirrors chevron_right, so it is chosen in both directions", (tester) async {
    // The owner's Management list showed '>' on Arabic pages (chevron_left, mirrored again).
    for (final TextDirection d in TextDirection.values) {
      await tester.pumpWidget(MaterialApp(
        theme: DsTheme.light(),
        home: Directionality(textDirection: d, child: Scaffold(body: DsListTile(title: 'Leases', showChevron: true, onTap: () {}))),
      ));
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget, reason: '$d');
      expect(find.byIcon(Icons.chevron_left_rounded), findsNothing, reason: '$d');
    }
    expect(Icons.chevron_right_rounded.matchTextDirection, isTrue, reason: 'mirrored by Flutter on right-to-left pages');
  });
}
