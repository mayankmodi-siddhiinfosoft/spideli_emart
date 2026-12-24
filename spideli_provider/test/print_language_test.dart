import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:spideliprovider/utils/print_language.dart';

/// A document (PDF, printed ticket) made while the app is in Arabic is made in
/// English, because its fonts can't print Arabic letters; the app stays in Arabic.
void main() {
  const Locale arabic = Locale('ar', 'AR');
  const Locale french = Locale('fr', 'FR');

  setUpAll(() async {
    await initializeDateFormatting('ar');
    await initializeDateFormatting('fr');
    Get.addTranslations({
      'en_US': {'Total': 'Total'},
      'ar_AR': {'Total': 'المجموع'},
      'fr_FR': {'Total': 'Total TTC'},
    });
  });

  tearDown(() {
    Get.locale = null;
    Intl.defaultLocale = null;
  });

  String document() => '${'Total'.tr} ${DateFormat('MMM d, yyyy').format(DateTime(2026, 12, 14))}';

  test('in Arabic the document is in English, and the app is in Arabic again after', () {
    Get.locale = arabic;
    Intl.defaultLocale = 'ar';
    expect(PrintLanguage.printable(), isFalse);
    expect(PrintLanguage.run(document), 'Total Dec 14, 2026');
    expect(Get.locale, arabic);
    expect('Total'.tr, 'المجموع');
    expect(Intl.getCurrentLocale(), 'ar');
  });

  test('French and English documents are made as before', () {
    Get.locale = french;
    Intl.defaultLocale = 'fr';
    expect(PrintLanguage.printable(), isTrue);
    expect(PrintLanguage.run(document), 'Total TTC déc. 14, 2026');
    Get.locale = const Locale('en', 'US');
    Intl.defaultLocale = 'en_US';
    expect(PrintLanguage.run(document), 'Total Dec 14, 2026');
  });

  test('the app is put back in Arabic when the document fails', () {
    Get.locale = arabic;
    expect(() => PrintLanguage.run<String>(() => throw StateError('no data')), throwsStateError);
    expect(Get.locale, arabic);
  });

  test('in Russian, Chinese, Japanese or Hindi the document is in English too; German, Spanish, Italian and Portuguese ones are made as they are', () {
    // Their letters are not Latin-1: every one printed as "?".
    for (final String code in ['ar', 'ru', 'zh', 'ja', 'hi', 'uk', 'el', 'he', 'ko', 'th']) {
      expect(PrintLanguage.printable(Locale(code)), isFalse, reason: code);
    }
    for (final String code in ['en', 'fr', 'de', 'es', 'it', 'pt']) {
      expect(PrintLanguage.printable(Locale(code)), isTrue, reason: code);
    }
    expect(PrintLanguage.printable(), isTrue, reason: 'no language at all');
    Get.locale = const Locale('ru', 'RU');
    Intl.defaultLocale = 'ru';
    expect(PrintLanguage.run(document), 'Total Dec 14, 2026');
    expect(Get.locale, const Locale('ru', 'RU'));
    expect(Intl.getCurrentLocale(), 'ru');
  });
}
