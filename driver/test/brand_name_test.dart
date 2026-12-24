import 'dart:io';

import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:flutter_test/flutter_test.dart';

/// The brand is written "Spideli" wherever a screen shows it (client, 22 Dec
/// 2026). Translation keys may keep the old lowercase spelling; the texts
/// shown may not. On 22 Dec the Arabic Login and Sign Up still read
/// "حساب spideli" and "كسائق spideli", and the tablet sign-in panel
/// "spideli Driver".
void main() {
  // "spideli" as a word: not inside an address, a domain or a path.
  final RegExp lowercase = RegExp(r'(?<![\w@./-])spideli(?![\w@./-])');

  test('no English, French or Arabic text writes the brand in lowercase', () {
    final List<String> wrong = [
      for (final MapEntry<String, Map<String, String>> lang in {'en': enUS, 'fr': trFR, 'ar': lnAr}.entries)
        for (final MapEntry<String, String> e in lang.value.entries)
          if (lowercase.hasMatch(e.value)) '${lang.key}: ${e.key} => ${e.value}',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('no screen shows a lowercase brand typed in the code', () {
    // A text shown as typed, without .tr ("spideli Driver"); a key such as
    // "Welcome to spideli Driver".tr is translated and checked above.
    // Stripe's merchantIdentifier ("spideli Driver") is an Apple Pay id, never
    // shown, and must match the store's configuration: left as it is.
    final RegExp shown = RegExp(r'''(['"])spideli [A-Z][^'"]*\1(?!\s*\.tr)''');
    final List<String> wrong = [
      for (final FileSystemEntity f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart') && !f.path.contains('${Platform.pathSeparator}lang${Platform.pathSeparator}'))
          for (final String line in f.readAsLinesSync())
            if (!line.contains('merchantIdentifier'))
              for (final Match m in shown.allMatches(line)) '${f.path}: ${m[0]}',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });
}
