// Spec F51: each app has its own Terms and Conditions and Privacy Policy.
// The admin writes them in settings/termsAndConditions and
// settings/privacyPolicy, one field per app (tabs Customers, Drivers, Stores,
// Providers). An app whose own text is left empty shows the Customers text,
// the field every app read before.
//
// The same file in the customer, driver, store and provider apps: each passes
// its own [LegalText] app name. Pure Dart, unit tested in
// test/legal_text_test.dart.

abstract final class LegalText {
  /// The documents of `settings`.
  static const String termsDoc = 'termsAndConditions';
  static const String privacyDoc = 'privacyPolicy';

  /// The apps, as the website's `?for=` names them.
  static const String customers = 'customer';
  static const String drivers = 'driver';
  static const String stores = 'store';
  static const String providers = 'provider';

  /// The user's acceptance at sign-up (server time), `users/{uid}`.
  static const String acceptedAtField = 'termsAcceptedAt';

  /// The field holding [app]'s text: `terms_and_condition_driver`,
  /// `privacy_policy_store`; the Customers text has no suffix.
  static String field(String app, {required bool privacy}) {
    final String base = privacy ? 'privacy_policy' : 'terms_and_condition';
    return app == customers ? base : '${base}_$app';
  }

  /// The text [app] shows from the document's [data]: its own when it shows
  /// something, else the Customers text ('' when neither is there).
  static String pick(Map<String, dynamic>? data, String app, {required bool privacy}) {
    final String own = _text(data?[field(app, privacy: privacy)]);
    if (app == customers || hasContent(own)) return own;
    return _text(data?[field(customers, privacy: privacy)]);
  }

  /// Whether the admin's HTML shows anything: visible text or an image.
  /// Missing, "", an empty paragraph (`<p><br></p>`) or only spaces show
  /// nothing.
  static bool hasContent(String? html) {
    String s = html ?? '';
    if (s.trim().isEmpty) return false;
    // Neither comments nor scripts and styles are shown.
    s = s.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ').replaceAll(RegExp(r'<(script|style)\b[\s\S]*?</\1\s*>', caseSensitive: false), ' ');
    if (RegExp(r'<img\b', caseSensitive: false).hasMatch(s)) return true;
    final String text = s
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'&(nbsp|ensp|emsp|thinsp|zwsp|zwnj|zwj|#160|#8194|#8195|#8201|#820[345]|#x0*a0|#x200[239bcd]);', caseSensitive: false), ' ')
        .replaceAll(RegExp('[\u200B\u200C\u200D\u2060\uFEFF]'), '');
    return text.trim().isNotEmpty;
  }

  static String _text(Object? value) => value is String ? value : '';
}
