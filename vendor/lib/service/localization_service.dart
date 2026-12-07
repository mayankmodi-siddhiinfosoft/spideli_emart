import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_de.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/lang/app_hi.dart';
import 'package:vendor/lang/app_ja.dart';
import 'package:vendor/lang/app_pt.dart';
import 'package:vendor/lang/app_ru.dart';
import 'package:vendor/lang/app_zh.dart';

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
  Map<String, Map<String, String>> get keys => {'en': enUS, 'fr': trFR, 'zh': zhCH, 'ja': jaJP, 'hi': hiIN, 'de': deGR, 'pt': ptPO, 'ru': ruRU, 'ar': lnAr};

  /// The languages this app has words for, English first: Flutter's own
  /// widgets (date pickers, dialogs) are given these.
  static List<Locale> get supportedLocales {
    final List<String> slugs = [for (final String key in LocalizationService().keys.keys) key.split('_').first];
    return [for (final String slug in {'en', ...slugs}) Locale(slug)];
  }

  /// Dates and numbers formatted without a locale follow [locale]'s
  /// language ("07 déc. 2026" in French). A language intl has no data for
  /// stays English. Needs `initializeDateFormatting()` first (main).
  static void followInIntl(Locale locale) {
    final String code = locale.languageCode;
    Intl.defaultLocale = DateFormat.localeExists(code) ? code : 'en';
  }

  // Gets locale from language, and updates the locale
  void changeLocale(String lang) {
    followInIntl(Locale(lang));
    Get.updateLocale(Locale(lang));
  }
}
