import 'package:intl/intl.dart';
import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_de.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/lang/app_hi.dart';
import 'package:driver/lang/app_ja.dart';
import 'package:driver/lang/app_pt.dart';
import 'package:driver/lang/app_ru.dart';
import 'package:driver/lang/app_zh.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class LocalizationService extends Translations {
  // Default locale
  static const locale = Locale('en', 'US');

  static final locales = [
    const Locale('en'),
    const Locale('fr'),
    const Locale('zh'),
    const Locale('ja'),
    const Locale('hi'),
    const Locale('de'),
    const Locale('pt'),
    const Locale('ru'),
    const Locale('ar'),
  ];

  // Keys and their translations
  // Translations are separated maps in `lang` file
  @override
  Map<String, Map<String, String>> get keys => {
        'en': enUS,
        'fr': trFR,
        'zh': zhCH,
        'ja': jaJP,
        'hi': hiIN,
        'de': deGR,
        'pt': ptPO,
        'ru': ruRU,
        'ar': lnAr,
      };

  /// Dates formatted without a locale follow the app's language ("23 déc.
  /// 2026" in French; they were English, emulator 23 Dec 2026), as in the
  /// Provider and Worker apps. A language intl has no data for stays
  /// English, and so does every date before `initializeDateFormatting()`
  /// (main). File names and the e-mail date name 'en_US'; a PDF follows
  /// PrintLanguage (made in English when the app's language is Arabic).
  static void followInIntl(Locale locale) {
    final String code = locale.languageCode;
    bool known;
    try {
      known = DateFormat.localeExists(code);
    } on Exception {
      // The date data is not loaded yet: only intl's built-in English.
      known = false;
    }
    Intl.defaultLocale = known ? code : null;
  }

  /// The words, Flutter's own words and the dates switch together.
  void changeLocale(String lang) {
    followInIntl(Locale(lang));
    Get.updateLocale(Locale(lang));
  }
}
