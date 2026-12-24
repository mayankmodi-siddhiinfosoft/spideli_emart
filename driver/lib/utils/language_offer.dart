import 'default_language.dart';

/// The languages a user can switch between before signing in: the language
/// button of the Login and Sign Up screens. They are the languages the app
/// has real words for, less those the admin's list (`settings/languages`,
/// read and kept on the device by AppLanguage at every start) switched off
/// or removed, the way [DefaultLanguage.resolve] decides the next start.
///
/// Reads nothing from the server: signed out, the button never waits and
/// never fails, also when the security rules refuse a read.
///
/// The same file in the five apps.
class LanguageOffer {
  LanguageOffer._();

  /// Each language's name in itself, as a language picker shows it: someone
  /// who cannot read the app's language still finds theirs. Also the order
  /// of the list.
  static const Map<String, String> names = {'en': 'English', 'fr': 'Français', 'ar': 'العربية', 'de': 'Deutsch', 'pt': 'Português', 'ru': 'Русский', 'zh': '中文', 'ja': '日本語', 'hi': 'हिन्दी'};

  /// Written right to left: GetX turns the layout for these.
  static const Set<String> rightToLeft = {'ar', 'fa', 'he', 'ps', 'ur'};

  /// The share of English's words a language must give its own words for to
  /// be offered. The Driver and Store files for German, Portuguese, Russian,
  /// Chinese, Japanese and Hindi translate a fifth or less: choosing one
  /// showed an English app.
  static const double enough = 0.5;

  static String nameOf(String slug) => names[slug] ?? slug.toUpperCase();

  static bool isRtl(String slug) => rightToLeft.contains(slug);

  /// The slugs of [keys] (a `Translations.keys`: 'en' or 'en_US' to its
  /// words) with real words: English, and each language whose own words
  /// differ from English's for at least [enough] of English's keys.
  static Set<String> withWords(Map<String, Map<String, String>> keys) {
    final Map<String, Map<String, String>> bySlug = {for (final MapEntry<String, Map<String, String>> e in keys.entries) e.key.split('_').first: e.value};
    final Map<String, String>? english = bySlug['en'];
    if (english == null || english.isEmpty) return bySlug.keys.toSet();
    bool translated(Map<String, String> words) {
      int own = 0;
      english.forEach((key, value) {
        final String? word = words[key];
        if (word != null && word.trim().isNotEmpty && word != value) own++;
      });
      return own >= english.length * enough;
    }

    return {
      for (final MapEntry<String, Map<String, String>> e in bySlug.entries)
        if (e.key == 'en' || translated(e.value)) e.key,
    };
  }

  /// The languages to list, English first: those of [withWords] the admin's
  /// [settings] still offer (none known: all), and always [inUse], so the
  /// list shows which one is in use.
  static List<String> offered({required Set<String> withWords, DefaultLanguage? settings, required String inUse}) {
    final List<String> slugs = [
      for (final String slug in {...withWords, inUse})
        if (slug == inUse || settings == null || settings.offers(slug)) slug,
    ];
    final List<String> order = names.keys.toList();
    int rank(String slug) => order.contains(slug) ? order.indexOf(slug) : order.length;
    slugs.sort((a, b) => rank(a) != rank(b) ? rank(a).compareTo(rank(b)) : a.compareTo(b));
    return slugs;
  }
}
