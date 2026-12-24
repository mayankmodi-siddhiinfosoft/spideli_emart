import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 23 Dec 2026 (AVD, PLAN_114 PS-SP-2, seen in the Customer app; the same dot here): a subscription's chip pulses
/// while it runs, stops while it is paused and pulses again once resumed.
/// The dot made a new animation each time, on a state that may own only one
/// ticker, so "Reprendre" turned the card into Flutter's red error.
void main() {
  Widget chip(bool pulse) => MaterialApp(
    theme: DsTheme.light(),
    home: Scaffold(body: Center(child: DsStatusChip(label: 'Active', tone: DsTone.success, pulse: pulse))),
  );

  testWidgets('a status chip that pulses, stops and pulses again shows no error', (tester) async {
    await tester.pumpWidget(chip(true));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(chip(false));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(chip(true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('Active'), findsOneWidget);
    await tester.pumpWidget(chip(false));
    await tester.pumpWidget(chip(true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
