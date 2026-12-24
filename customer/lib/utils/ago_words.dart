import 'package:customer/utils/count_words.dart';
import 'package:get/get.dart';

/// The "… ago" key for a count of minutes or hours (23 Dec 2026, emulator:
/// Arabic read "منذ 9 دقيقة"). Arabic takes the plural (دقائق, ساعات) where
/// CountWords says so; the English and French abbreviations ("min", "h")
/// never change, so they keep the one key, as before.
String agoKey(num n, String one, String many) =>
    Get.locale?.languageCode == 'ar' && !CountWords.singular(n, 'ar') ? many : one;

/// The word "days" after a count (24 Dec 2026, emulator: the Arabic Finance
/// home read "خلال 29 أيام"): Arabic counts 11 to 99 take the singular
/// "يومًا"; English and French, and Arabic 3 to 10, keep "days".
String daysWord(num n) => Get.locale?.languageCode == 'ar' && n >= 11 && n <= 99 ? 'days (11 to 99)'.tr : 'days'.tr;
