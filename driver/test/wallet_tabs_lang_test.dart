import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_de.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/lang/app_hi.dart';
import 'package:driver/lang/app_ja.dart';
import 'package:driver/lang/app_pt.dart';
import 'package:driver/lang/app_ru.dart';
import 'package:driver/lang/app_zh.dart';
import 'package:flutter_test/flutter_test.dart';

/// The wallet screen's two tabs ("Wallet History", "Withdrawal History") are
/// translated in every language map: only English and French had them, so
/// the seven others showed them in English.
void main() {
  const keys = <String>['Wallet History', 'Withdrawal History'];
  const maps = <String, Map<String, String>>{'en': enUS, 'ar': lnAr, 'de': deGR, 'fr': trFR, 'hi': hiIN, 'ja': jaJP, 'pt': ptPO, 'ru': ruRU, 'zh': zhCH};
  for (final entry in maps.entries) {
    test('${entry.key} translates the wallet screen tabs', () {
      for (final k in keys) {
        expect((entry.value[k] ?? '').trim(), isNotEmpty, reason: k);
        if (entry.key != 'en') expect(entry.value[k], isNot(k), reason: '$k is still English in ${entry.key}');
      }
    });
  }
}
