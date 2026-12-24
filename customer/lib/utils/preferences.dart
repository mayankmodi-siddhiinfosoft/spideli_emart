import 'package:customer/utils/transaction_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Preferences {
  static const isFinishOnBoardingKey = "isFinishOnBoardingKey";
  static const isLogin = "isLogin";
  static const accessToken = "accessToken";
  static const userData = "userData";
  static const themKey = "themKey";
  static const languageCodeKey = 'languageCodeKey';

  /// The last `settings/languages` read (DefaultLanguage), never a choice.
  static const languageSettingsKey = 'languageSettings';
  static const zipcode = 'zipcode';
  static const foodDeliveryType = "foodDeliveryType";
  static const payFastSettings = "payFastSettings";
  static const mercadoPago = "MercadoPago";
  static const paypalSettings = "paypalSettings";
  static const stripeSettings = "stripeSettings";
  static const flutterWave = "flutterWave";
  static const payStack = "payStack";
  static const paytmSettings = "PaytmSettings";
  static const walletSettings = "walletSettings";
  static const razorpaySettings = "razorpaySettings";
  static const codSettings = "CODSettings";
  static const midTransSettings = "midTransSettings";
  static const orangeMoneySettings = "orangeMoneySettings";
  static const xenditSettings = "xenditSettings";
  // The hosted gateways (HostedGateways): their keys are on the server only.
  static const myCoolPaySettings = "myCoolPaySettings";
  static const myPvitSettings = "myPvitSettings";
  static const sebpayCmSettings = "sebpayCmSettings";
  static const sebpayGnSettings = "sebpayGnSettings";
  static const pispiSettings = "pispiSettings";

  static const isClickOnNotification = "isClickOnNotification";

  static late SharedPreferences pref;

  static Future<void> initPref() async {
    pref = await SharedPreferences.getInstance();
  }

  /// Get boolean safely, fallback if stored value is string
  static bool getBoolean(String key) {
    final value = pref.get(key);
    if (value is bool) return value;
    if (value is String) {
      // fallback for old string "Dark"/"Light"
      return value.toLowerCase() == "dark";
    }
    return false;
  }

  static Future<void> setBoolean(String key, bool value) async {
    await pref.setBool(key, value);
  }

  static String getString(String key, {String? defaultValue}) {
    return pref.getString(key) ?? defaultValue ?? "";
  }

  static Future<void> setString(String key, String value) async {
    await pref.setString(key, value);
  }

  static int getInt(String key) {
    return pref.getInt(key) ?? 0;
  }

  static Future<void> setInt(String key, int value) async {
    await pref.setInt(key, value);
  }

  static Future<void> clearSharPreference() async {
    // A transaction still pending is kept (spec F27).
    final Map<String, String> kept = {
      for (final key in TransactionGuard.keptKeys) key: ?pref.getString(key),
    };
    // F86: each account's Finance PIN (FinancePinStore.prefix) stays on the
    // phone, so signing in again does not lose it.
    final Map<String, Object> pins = {
      for (final key in pref.getKeys())
        if (key.startsWith('financePin_')) key: ?pref.get(key),
    };
    await pref.clear();
    for (final e in kept.entries) {
      await pref.setString(e.key, e.value);
    }
    for (final e in pins.entries) {
      final Object value = e.value;
      if (value is String) await pref.setString(e.key, value);
      if (value is int) await pref.setInt(e.key, value);
    }
  }

  static Future<void> clearKeyData(String key) async {
    await pref.remove(key);
  }
}
