import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/screen_ui/service_home_screen/home_menu_bar.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The home screen's menu bar (client point 86): AI Assistant, Wallet, Help &
/// Support, Profile and Notifications.
void main() {
  const List<String> labels = ['AI Assistant', 'Wallet', 'Help & Support', 'Profile', 'Notifications'];

  Widget host({double textScale = 1}) => GetMaterialApp(
    theme: DsTheme.light(),
    builder: (context, page) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: page!),
    home: const Scaffold(body: Center(child: HomeMenuBar())),
  );

  testWidgets('the five items, in the client\'s order', (tester) async {
    await tester.pumpWidget(host());
    final List<String> shown = tester.widgetList<HomeMenuItem>(find.byType(HomeMenuItem)).map((item) => item.label).toList();
    expect(shown, labels);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(textScale: 1.3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a one-word label shrinks to one line instead of breaking mid-word', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    final Finder word = find.text('Notifications');
    expect(tester.widget<Text>(word).maxLines, 1);
    expect(find.ancestor(of: word, matching: find.byType(FittedBox)), findsOneWidget);
    // "Help & Support" still wraps at its spaces.
    expect(tester.widget<Text>(find.text('Help & Support')).maxLines, 2);
  });

  test('every label is translated', () {
    for (final MapEntry<String, Map<String, String>> map in {'en': enUS, 'ar': arAR}.entries) {
      for (final String label in labels) {
        expect(map.value[label], isNotNull, reason: '${map.key}: $label');
      }
    }
  });
}
