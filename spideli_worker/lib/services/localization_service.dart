import 'package:spideliworker/lang/app_en.dart';
import 'package:spideliworker/lang/app_fr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

class LocalizationService extends Translations {
  // Default locale
  static const locale = Locale('en', 'US');

  static final locales = [
    const Locale('en'),
    const Locale('fr'),
  ];

  /// Flutter's own words (the date and time pickers' Cancel / OK and months,
  /// dialogs, tooltips) in the app's language: they were English in French
  /// (emulator, 22 Dec 2026). No GlobalWidgetsLocalizations: the text
  /// direction stays GetX's, as in the Provider and Driver apps.
  static const List<LocalizationsDelegate<dynamic>> flutterDelegates = [
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ];

  /// Dates formatted without a locale follow [locale]'s language ("14 déc.
  /// 2026" in French; they were English). A language intl has no data for
  /// stays English, and so does every date before
  /// `initializeDateFormatting()` (main). PDFs keep English dates
  /// (OrdersHistoryPdf names its locale).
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

  @override
  Map<String, Map<String, String>> get keys => {
        'en': enUS,
        'fr': frFR,
      };

  /// The words, Flutter's own words and the dates switch together.
  void changeLocale(String lang) {
    followInIntl(Locale(lang));
    Get.updateLocale(Locale(lang));
  }
}
