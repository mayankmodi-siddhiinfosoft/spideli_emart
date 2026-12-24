import 'dart:convert';

import 'package:customer/models/language_model.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/utils/app_language.dart';
import 'package:customer/utils/default_language.dart';
import 'package:customer/utils/language_offer.dart';
import 'package:customer/utils/preferences.dart';

/// How a language is chosen in this app. The language screen (profile) and
/// the language button of the Login and Sign Up screens both [apply] it, so a
/// choice made before signing in is the one the language screen marks and the
/// one the next start opens in (AppLanguage reads `languageCodeKey`).
class LanguageChoice {
  LanguageChoice._();

  /// The slug in use now.
  static String get inUse => AppLanguage.inUse;

  /// Switches the app to [language] and keeps it as the user's choice: the
  /// words and the layout (right to left for Arabic) through GetX, dates and
  /// numbers through intl (LocalizationService.changeLocale), and the entry
  /// the next start reads.
  static Future<void> apply(LanguageModel language) async {
    LocalizationService().changeLocale(language.slug.toString());
    await Preferences.setString(Preferences.languageCodeKey, jsonEncode(language));
  }

  /// [apply] for a language of [offered], known by its slug.
  static Future<void> applySlug(String slug) => apply(LanguageModel(isActive: true, slug: slug, title: LanguageOffer.nameOf(slug), isRtl: LanguageOffer.isRtl(slug)));

  static Set<String>? _withWords;

  /// The languages the sign-in screens offer (LanguageOffer.offered).
  static List<String> offered() => LanguageOffer.offered(withWords: _withWords ??= LanguageOffer.withWords(LocalizationService().keys), settings: _kept(), inUse: inUse);

  /// The admin's list as last read; null when never read.
  static DefaultLanguage? _kept() {
    try {
      return DefaultLanguage.decode(Preferences.getString(Preferences.languageSettingsKey));
    } catch (_) {
      // Preferences not opened yet (a screen shown on its own in a test).
      return null;
    }
  }
}
