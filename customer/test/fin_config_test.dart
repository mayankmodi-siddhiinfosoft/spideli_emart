import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// FinConfig (fin_ds.dart) loads a Finance screen's settings, and loads them
/// again on Retry and after a region or settings change. Found on the F6
/// phone test (17 Nov 2026): `setState(() => _future = widget.load())`
/// returned the new Future from the callback, which makes setState throw in
/// debug builds before it rebuilds, so the screen kept its old answer.
void main() {
  testWidgets('Retry after a failed load loads again and shows the new answer', (tester) async {
    int loads = 0;
    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      home: Scaffold(
        body: FinConfig<String>(
          load: () async {
            loads++;
            if (loads == 1) throw StateError('offline');
            return 'ready';
          },
          builder: (context, s) => s.placeholder(Icons.block, 'Not available') ?? Text(s.config!),
        ),
      ),
    ));
    // A pump draws a frame only when one was asked for before it; short
    // steps also let the skeleton's and the states' entrance timers run out.
    Future<void> settle() async {
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await settle();
    expect(loads, 2);
    expect(find.text('ready'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });
}
