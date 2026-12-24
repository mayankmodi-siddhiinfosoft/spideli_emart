import 'package:spideliprovider/services/localization_service.dart';
import 'package:spideliprovider/services/preferences.dart';
import 'package:spideliprovider/utils/app_language.dart';
import 'package:spideliprovider/utils/default_language.dart';
import 'package:spideliprovider/utils/language_offer.dart';

/// How a language is chosen in this app. The language screen (profile) and
/// the language button of the sign-in screens both [apply] it, so a choice
/// made before signing in is the one the language screen marks and the one
/// the next start opens in (AppLanguage reads `languageKey`).
class LanguageChoice {
  LanguageChoice._();

  /// The slug in use now.
  static String get inUse => AppLanguage.inUse;

  /// Switches the app to the language [slug] and keeps it as the user's
  /// choice: the words and the layout (right to left for Arabic) through
  /// GetX, dates through intl (LocalizationService.changeLocale), and the
  /// entry the next start reads.
  static Future<void> apply(String slug) async {
    LocalizationService().changeLocale(slug);
    await Preferences.setString(Preferences.languageKey, slug);
  }

  /// [apply] for a language of [offered].
  static Future<void> applySlug(String slug) => apply(slug);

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
