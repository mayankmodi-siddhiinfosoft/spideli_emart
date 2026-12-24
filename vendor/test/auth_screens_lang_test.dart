import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';

/// The Login, Sign Up and phone sign-in pages carry the language button
/// (client, 22 Dec 2026), so whichever language it offers, those pages must
/// be in it. On 22 Dec the Arabic pages still showed "Owner Login",
/// "Employee Login", "Continue with Google" and "Personal details" in English.
void main() {
  // 'Some text'.tr or "Some text".tr (not .trParams, checked elsewhere).
  final RegExp shown = RegExp(r'''(["'])((?:\\.|(?!\1).)+)\1\s*\.tr\b''');
  final List<File> files = Directory('lib/app/auth_screen').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')).toList();
  final Set<String> keys = {
    for (final File f in files)
      for (final Match m in shown.allMatches(f.readAsStringSync())) m[2]!.replaceAll(r"\'", "'").replaceAll(r'\"', '"'),
  };

  test('the sign-in pages are found and use known texts', () {
    expect(files, isNotEmpty);
    expect(keys, containsAll(<String>['Owner Login', 'Employee Login', 'Continue with Google', 'Personal details']));
  });

  for (final MapEntry<String, Map<String, String>> lang in {'French': trFR, 'Arabic': lnAr}.entries) {
    test('every text of the sign-in pages has its ${lang.key}', () {
      final List<String> missing = keys.where((k) => enUS.containsKey(k) && !lang.value.containsKey(k)).toList()..sort();
      expect(missing, isEmpty, reason: 'Missing from lib/lang:\n${missing.join('\n')}');
    });
  }
}
