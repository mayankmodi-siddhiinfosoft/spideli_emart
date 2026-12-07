import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Preferences {
  static const languageKey = "languageKey";

  /// The last `settings/languages` read (DefaultLanguage), never a choice.
  static const languageSettingsKey = "languageSettings";
  static const themeKey = "themeKey";
  static const isFinishOnBoardingKey = "isFinishOnBoardingKey";
  static const isClickOnNotification = "isClickOnNotification";

  /// Older builds saved the login password here in plain text. Nothing reads
  /// it (the FirebaseAuth session keeps the user signed in), so it is never
  /// written again and any saved copy is removed at startup.
  static const _legacyPasswordKey = "password";

  static late SharedPreferences pref;

  static Future<void> initPref() async {
    pref = await SharedPreferences.getInstance();
    await _removeLegacyPassword();
  }

  static Future<void> _removeLegacyPassword() async {
    try {
      if (pref.containsKey(_legacyPasswordKey)) {
        await pref.remove(_legacyPasswordKey);
      }
    } catch (_) {
      // Best effort: never block startup on this cleanup.
    }
  }

  static String getString(String key) {
    return pref.getString(key) ?? "";
  }

  static Future<void> setString(String key, String value) async {
    await pref.setString(key, value);
  }

  /// Sign-out. The language stays: it belongs to the phone, and one chosen in
  /// the app wins until another is chosen (spec F26). So does a transaction still
  /// pending (spec F27).
  static Future<void> clearSharPreference() async {
    final Set<String> cleared = pref.getKeys().difference(const {languageKey, languageSettingsKey, ...TransactionGuard.keptKeys});
    await Future.wait([for (final String key in cleared) pref.remove(key)]);
  }

  static bool getBoolean(String key) {
    return pref.getBool(key) ?? false;
  }

  static Future<void> setBoolean(String key, bool value) async {
    await pref.setBool(key, value);
  }
}
