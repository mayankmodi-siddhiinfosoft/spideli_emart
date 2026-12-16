import 'app_language.dart';

/// F62 (14 Dec 2026): the names of sections, service groups and services in
/// English and French. The admin gives each of these documents a `names`
/// map, `{en: "Pharmacy", fr: "Pharmacie"}`, next to `name`, which always
/// holds the English name. Documents saved before F62 have no `names`, and
/// `names.fr` may be "" (not translated yet).
///
/// The name shown is French when the app is in French and `names.fr` is
/// filled, else `names.en` when filled, else `name`. Arabic and every other
/// language show the English name, as the web panels do.
///
/// Only what is shown changes. Comparisons, routing and the copies the apps
/// store (`users.sectionNames`, ...) keep using `name`, ids and flags. Work
/// the name out when it is drawn (in build), never when the data loads, so
/// it follows a change of language without a reload.
///
/// The same file is in the customer, driver, store and provider apps.
abstract final class LocalizedName {
  /// The `names` map of a document: its `en` and `fr` texts, trimmed and
  /// HTML-decoded. Null when the document has no map (saved before F62).
  static Map<String, String>? parse(dynamic raw) {
    if (raw is! Map) return null;
    final Map<String, String> names = {};
    for (final String code in const ['en', 'fr']) {
      final dynamic value = raw[code];
      if (value is String) names[code] = decode(value.trim());
    }
    return names;
  }

  /// The name to show: [names] `fr` in French when filled, else `en` when
  /// filled, else [name]. [language] is the app's language code
  /// ([AppLanguage.inUse] when not given).
  static String of(Map<String, String>? names, String? name, {String? language}) {
    final String code = language ?? AppLanguage.inUse;
    final String fr = (names?['fr'] ?? '').trim();
    if (code == 'fr' && fr.isNotEmpty) return fr;
    final String en = (names?['en'] ?? '').trim();
    if (en.isNotEmpty) return en;
    return decode((name ?? '').trim());
  }

  /// [name] and every text of [names], for search boxes: a customer may type
  /// the name in either language.
  static List<String> all(Map<String, String>? names, String? name) => [
        for (final String text in [decode((name ?? '').trim()), ...?names?.values]) if (text.isNotEmpty) text,
      ];

  /// The first seeding stored some names HTML-escaped ("Online Shopping
  /// &amp; Restaurant"); shown as typed. Handles the named entities a name
  /// can contain and numeric ones (&#39; / &#x27;); anything else is kept.
  static String decode(String text) {
    if (!text.contains('&')) return text;
    const Map<String, String> named = {'&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&apos;': "'", '&nbsp;': ' '};
    return text.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'), (m) {
      final String entity = m.group(0)!;
      final String body = m.group(1)!;
      if (body.startsWith('#x') || body.startsWith('#X')) {
        final int? code = int.tryParse(body.substring(2), radix: 16);
        return code == null || code > 0x10FFFF ? entity : String.fromCharCode(code);
      }
      if (body.startsWith('#')) {
        final int? code = int.tryParse(body.substring(1));
        return code == null || code > 0x10FFFF ? entity : String.fromCharCode(code);
      }
      return named[entity.toLowerCase()] ?? entity;
    });
  }
}
