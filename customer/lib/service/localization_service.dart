import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../lang/app_en.dart';

class LocalizationService extends Translations {
  // Default locale
  static const locale = Locale('en', 'US');

  static final locales = [const Locale('en'), const Locale('fr')];

  // Keys and their translations
  // Translations are separated maps in `lang` file
  @override
  Map<String, Map<String, String>> get keys => {'en_US': enUS, 'ar_AR': arAR, 'fr_FR': frFR};

  /// The languages this app has words for, English first: Flutter's own
  /// widgets (date pickers, dialogs) are given these.
  static List<Locale> get supportedLocales {
    final List<String> slugs = [for (final String key in LocalizationService().keys.keys) key.split('_').first];
    return [for (final String slug in {'en', ...slugs}) Locale(slug)];
  }

  /// Dates and numbers formatted without a locale follow [locale]'s
  /// language ("14 déc. 2026" in French). A language intl has no data for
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
