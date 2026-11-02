import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/screen_ui/on_demand_service/widgets/service_open_chip.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The open / closed chip on the On Demand service cards and details screen.
void main() {
  Widget host(Widget child) => GetMaterialApp(
    theme: DsTheme.light(),
    home: Scaffold(body: Center(child: child)),
  );

  testWidgets('open: "Open", in the success tone', (tester) async {
    await tester.pumpWidget(host(const ServiceOpenChip(isOpen: true)));
    expect(find.text('Open'), findsOneWidget);
    expect(tester.widget<DsStatusChip>(find.byType(DsStatusChip)).tone, DsTone.success);
  });

  testWidgets('closed: "Closed", in the danger tone', (tester) async {
    await tester.pumpWidget(host(const ServiceOpenChip(isOpen: false)));
    expect(find.text('Closed'), findsOneWidget);
    expect(tester.widget<DsStatusChip>(find.byType(DsStatusChip)).tone, DsTone.danger);
  });

  testWidgets('shortens rather than overflows on a narrow card image', (tester) async {
    await tester.pumpWidget(host(const SizedBox(width: 40, child: Align(alignment: AlignmentDirectional.topStart, child: ServiceOpenChip(isOpen: false)))));
    expect(tester.takeException(), isNull);
  });

  test('both labels are translated', () {
    for (final MapEntry<String, Map<String, String>> map in {'en': enUS, 'ar': arAR}.entries) {
      for (final String key in ['Open', 'Closed']) {
        expect(map.value[key], isNotNull, reason: '${map.key}: $key');
      }
    }
  });
}
