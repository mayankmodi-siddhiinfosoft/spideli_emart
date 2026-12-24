import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';

/// The brand is written "Spideli" wherever a screen shows it (client, 22 Dec
/// 2026). Translation keys may keep the old lowercase spelling; the texts
/// shown may not. On 22 Dec the app's title (the
/// task label) still read "spideli Provider".
void main() {
  // "spideli" as a word: not inside an address, a domain or a path.
  final RegExp lowercase = RegExp(r'(?<![\w@./-])spideli(?![\w@./-])');

  test('no English, French or Arabic text writes the brand in lowercase', () {
    final List<String> wrong = [
      for (final MapEntry<String, Map<String, String>> lang in {'en': enUS, 'fr': frFR, 'ar': lnAr}.entries)
        for (final MapEntry<String, String> e in lang.value.entries)
          if (lowercase.hasMatch(e.value)) '${lang.key}: ${e.key} => ${e.value}',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('no screen shows a lowercase brand typed in the code', () {
    // A text shown as typed, without .tr; a key such as "spideli Store".tr is
    // translated and checked above.
    // Stripe's merchantIdentifier is an Apple Pay id, never shown: left as it is.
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
