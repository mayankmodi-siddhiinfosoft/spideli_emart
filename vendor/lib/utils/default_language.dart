import 'dart:convert';

/// The language the app opens in (spec F26): the one the user chose while it
/// is still active, else the default set in the admin panel
/// (`settings/languages.defaultLanguage`), else what the app always did
/// (English). The phone's language never decides.
///
/// The same file in the five apps. Odd data never throws: it counts as not set.
class DefaultLanguage {
  /// `defaultLanguage`; null when the admin has chosen none.
  final String? slug;

  /// The languages of `list` with their `isActive`; null when the list is not known.
  final Map<String, bool?>? languages;

  const DefaultLanguage({this.slug, this.languages});

  /// From the document `settings/languages` (null when there is none).
  factory DefaultLanguage.fromData(Object? data) {
    if (data is! Map) return const DefaultLanguage();
    final Map<String, bool?> languages = {};
    final Object? list = data['list'];
    if (list is List) {
      for (final Object? entry in list) {
        final String? slug = entry is Map ? _slug(entry['slug']) : null;
        if (slug == null) continue;
        final Object? active = (entry as Map)['isActive'];
        // Listed twice: active when one of the two is.
        if (languages[slug] != true) languages[slug] = active is bool ? active : null;
      }
    }
    return DefaultLanguage(slug: _slug(data['defaultLanguage']), languages: languages.isEmpty ? null : languages);
  }

  /// What [encode] saved on the device; null when nothing readable was.
  static DefaultLanguage? decode(String saved) {
    final Object? data = _json(saved);
    if (data is! Map) return null;
    final Map<String, bool?> languages = {};
    final Object? list = data['languages'];
    if (list is Map) {
      list.forEach((key, active) {
        final String? slug = _slug(key);
        if (slug != null) languages[slug] = active is bool ? active : null;
      });
    }
    return DefaultLanguage(slug: _slug(data['default']), languages: languages.isEmpty ? null : languages);
  }

  String encode() => jsonEncode({'default': slug, 'languages': languages});

  /// The slug the user chose, from what is saved on the device: the language
  /// screen's entry (JSON) or its slug alone. Null when none was chosen.
  static String? chosen(String saved) {
    if (saved.trim().isEmpty) return null;
    final Object? value;
    try {
      value = jsonDecode(saved);
    } catch (_) {
      return _slug(saved);
    }
    if (value is String) return _slug(value);
    if (value is! Map || _automaticEnglish(value)) return null;
    return _slug(value['slug']);
  }

  /// The English the driver app used to save by itself at the first start.
  /// The language screen only lists (and saves) languages with
  /// `isActive: true`, so an entry with neither that nor a flag is not a choice.
  static bool _automaticEnglish(Map value) =>
      value['slug'] == 'en' && value['title'] == 'English' && value['is_rtl'] == false && value['isActive'] == null && value['flag'] == null && value['image'] == null;

  /// Whether a chosen [slug] is still offered: not switched off and not removed
  /// in the admin panel. A list that is not known takes nothing away.
  bool offers(String slug) {
    final Map<String, bool?>? known = languages;
    return known == null || (known.containsKey(slug) && known[slug] != false);
  }

  /// The slug to open in, or null for what the app always did. [texts]: the
  /// slugs this app has words for.
  static String? resolve({String? chosen, DefaultLanguage? settings, required Set<String> texts}) {
    if (chosen != null && texts.contains(chosen) && (settings == null || settings.offers(chosen))) return chosen;
    final String? slug = settings?.slug;
    if (slug != null && settings?.languages?[slug] == true && texts.contains(slug)) return slug;
    return null;
  }

  static String? _slug(Object? value) {
    if (value is! String) return null;
    final String slug = value.trim();
    return slug.isEmpty ? null : slug;
  }

  static Object? _json(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
}
