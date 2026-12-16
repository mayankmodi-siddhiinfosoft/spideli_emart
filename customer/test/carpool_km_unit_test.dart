import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A leg's distance keeps its number and unit on one line: in Arabic, on the
/// emulator (14 Dec 2026), "Edéa → Yaoundé · 158 كم" broke after "158" and
/// left "كم" alone on the next line.
void main() {
  for (final (String lang, Locale locale, String expected) in <(String, Locale, String)>[
    ('en', const Locale('en', 'US'), '158\u00A0km'),
    ('fr', const Locale('fr', 'FR'), '158\u00A0km'),
    ('ar', const Locale('ar', 'AE'), '158\u00A0كم'),
  ]) {
    testWidgets('$lang: the number and "km" are joined by a no-break space', (tester) async {
      await tester.pumpWidget(GetMaterialApp(
        translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AE': arAR},
        locale: locale,
        home: Builder(builder: (context) => Text(cpKm(158))),
      ));
      expect(find.text(expected), findsOneWidget);
      expect(cpKm(87.4), contains('\u00A0'));
      expect(cpKm(87.4), isNot(contains(' ')));
    });
  }
}
