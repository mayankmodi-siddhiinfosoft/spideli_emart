import 'package:get/get.dart';

/// Whether a number takes the singular of its counted noun in the app's
/// language (23 Dec 2026):
/// - English: 1 ("1 cycle", "12 cycles").
/// - French: 0 and 1 ("0 départ", "1 notification non lue").
/// - Arabic: 1, then 11 to 99 and 100, 101, 102… (after them the noun is
///   singular: "12 دورة", "100 دورة"); 0 and 3 to 10 take the plural
///   ("5 دورات"). 2 is the dual, which needs its own key where it is shown;
///   without one the plural is used.
/// A fraction takes the plural (French: below 2, the singular).
class CountWords {
  CountWords._();

  static bool singular(num n, [String? language]) {
    final String lang = language ?? Get.locale?.languageCode ?? 'en';
    final num a = n.abs();
    if (lang == 'fr') return a < 2;
    if (a != a.truncate()) return false;
    final int i = a.toInt();
    if (lang == 'ar') {
      if (i == 1) return true;
      final int r = i % 100;
      return (i >= 11 && r >= 11) || (i >= 100 && r <= 2);
    }
    return i == 1;
  }

  /// [one] or [many] for [n] (keys, translated).
  static String pick(num n, String one, String many) => (singular(n) ? one : many).tr;
}
