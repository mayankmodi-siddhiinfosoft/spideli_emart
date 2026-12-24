import 'dart:ui' show Locale;

import 'package:get/get.dart';
import 'package:intl/intl.dart';

/// PDFs and the Store's printed ticket are written with standard fonts (and
/// a printer table) that only have Latin-1 letters, so a text in a language
/// written in other letters (Arabic, Russian, Chinese, Japanese, Hindi...)
/// prints as "?" for every letter. Until fonts with those letters are added,
/// a document made while the app is in such a language is made in English:
/// its texts (`.tr`) and the dates and numbers it formats. A document in a
/// language written in Latin-1 letters (English, French, German, Spanish,
/// Italian, Portuguese...) is made in that language, as before.
///
/// The same file is in four apps (customer, vendor, spideli_provider, driver):
/// change all copies together.
class PrintLanguage {
  const PrintLanguage._();

  /// The languages written in Latin-1 letters (French's œ and ’ have a
  /// nearest way on the documents).
  static const Set<String> _latin1Languages = {'en', 'fr', 'de', 'es', 'it', 'pt', 'nl', 'ca', 'da', 'sv', 'no', 'nb', 'nn', 'is', 'id', 'ms', 'sw'};

  /// Whether a document can be printed in [locale] (the app's language by
  /// default) as it is. With no language at all it can (English).
  static bool printable([Locale? locale]) {
    final String? code = (locale ?? Get.locale)?.languageCode;
    return code == null || _latin1Languages.contains(code.toLowerCase());
  }

  /// Runs [build] in a language the document's fonts can print. [build] must
  /// make the whole document without waiting (no `await` between its texts):
  /// the app's own language is put back as soon as it returns, or throws.
  static T run<T>(T Function() build) {
    final Locale? current = Get.locale;
    if (printable(current)) return build();
    Get.locale = const Locale('en', 'US');
    try {
      return Intl.withLocale('en_US', build);
    } finally {
      Get.locale = current;
    }
  }
}
