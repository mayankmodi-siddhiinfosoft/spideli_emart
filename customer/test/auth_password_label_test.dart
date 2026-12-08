import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/auth_screens/widgets/auth_shell.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The sign-in and sign-up password fields show one required mark: the
/// label's own "*" ("Password*", "Mot de passe*") and the field's mark both
/// showed, as "Mot de passe* *" (emulator test of 7 Dec 2026).
void main() {
  Future<void> pump(WidgetTester tester, String label) async {
    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      home: Scaffold(
        body: AuthPasswordField(label: label, hint: '', controller: TextEditingController(), obscured: true, onToggle: () {}),
      ),
    ));
  }

  String shown(WidgetTester tester) =>
      tester.widgetList<RichText>(find.byType(RichText)).map((r) => r.text.toPlainText()).firstWhere((t) => t.contains('*'));

  for (final (String locale, String key, String expected) in [
    ('en', 'Password*', 'Password *'),
    ('fr', 'Password*', 'Mot de passe *'),
  ]) {
    testWidgets('"$key" in $locale shows one required mark', (tester) async {
      Get.addTranslations({'en': enUS, 'fr': frFR});
      Get.locale = Locale(locale);
      await pump(tester, key.tr);
      expect(shown(tester), expected);
      Get.locale = null;
    });
  }

  testWidgets('a label without its own mark gets the one mark', (tester) async {
    await pump(tester, 'Confirm Password');
    expect(shown(tester), 'Confirm Password *');
  });
}
