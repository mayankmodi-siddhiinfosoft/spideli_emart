import 'package:driver/utils/transaction_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Preferences {
  static const languageCodeKey = "languageCodeKey";

  /// The last `settings/languages` read (DefaultLanguage), never a choice.
  static const languageSettingsKey = "languageSettings";
  static const isFinishOnBoardingKey = "isFinishOnBoardingKey";
  static const foodDeliveryType = "foodDeliveryType";
  static const themKey = "themKey";

  static const payFastSettings = "payFastSettings";
  static const mercadoPago = "MercadoPago";
  static const paypalSettings = "paypalSettings";
  static const stripeSettings = "stripeSettings";
  static const flutterWave = "flutterWave";
  static const payStack = "payStack";
  static const paytmSettings = "PaytmSettings";
  static const walletSettings = "walletSettings";
  static const razorpaySettings = "razorpaySettings";
  static const midTransSettings = "midTransSettings";
  static const orangeMoneySettings = "orangeMoneySettings";
  static const xenditSettings = "xenditSettings";
  // The hosted gateways (HostedGateways): their settings, keys included, like the other gateways.
  static const myCoolPaySettings = "myCoolPaySettings";
  static const myPvitSettings = "myPvitSettings";
  static const sebpayCmSettings = "sebpayCmSettings";
  static const sebpayGnSettings = "sebpayGnSettings";
  static const pispiSettings = "pispiSettings";
  static const codSettings = "CODSettings";
  static const orderRingtone = "audioSound";
  static const isClickOnNotification = "isClickOnNotification";

  static late SharedPreferences pref;

  static Future<void> initPref() async {
    pref = await SharedPreferences.getInstance();
  }

  static bool getBoolean(String key) {
    return pref.getBool(key) ?? false;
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
    await pref.clear();
    for (final e in kept.entries) {
      await pref.setString(e.key, e.value);
    }
  }

  static Future<void> clearKeyData(String key) async {
    await pref.remove(key);
  }
}
