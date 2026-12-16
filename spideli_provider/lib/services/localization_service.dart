import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';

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

  // Gets locale from language, and updates the locale
  void changeLocale(String lang) {
    Get.updateLocale(Locale(lang));
  }
}
