import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';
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
    // Arabic: right to left (GetX turns the layout for 'ar').
    const Locale('ar'),
  ];

  /// Flutter's own words (the date and time pickers' Cancel / OK and months,
  /// dialogs, tooltips) in the app's language: they were English in French
  /// and Arabic. No GlobalWidgetsLocalizations: the text direction stays
  /// GetX's (right to left for 'ar'), as in the Driver app.
  static const List<LocalizationsDelegate<dynamic>> flutterDelegates = [
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ];

  // Keys and their translations
  // Translations are separated maps in `lang` file
  @override
  Map<String, Map<String, String>> get keys => {
        'en': enUS,
        'fr': frFR,
        'ar': lnAr,
      };

  /// Dates formatted without a locale follow [locale]'s language ("14 déc.
  /// 2026" in French, Arabic month names in Arabic; they were English). A
  /// language intl has no data for stays English, and so does every date
  /// before `initializeDateFormatting()` (main). Arabic can write its own
  /// digits (٢١:٠٥), so times and days saved as data ("09:30",
  /// "2026-12-14") name 'en_US'. PDFs keep English dates
  /// (BookingReceiptPdf, BookingsHistoryPdf).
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

  /// The words, the layout and the dates switch together.
  void changeLocale(String lang) {
    followInIntl(Locale(lang));
    Get.updateLocale(Locale(lang));
  }
}
