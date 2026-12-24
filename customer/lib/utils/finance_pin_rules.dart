import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:customer/utils/preferences.dart';

/// F86 (24 Dec 2026): the Spideli Finance PIN, to open Finance and confirm a
/// payment without an SMS code.
///
/// The PIN never leaves the phone: only a salted, slowed hash of it is kept
/// in the app's preferences, per account, and it survives signing out.
/// Nothing is stored in Firebase, and the security rules are unchanged:
/// where they want a fresh sign-in (card actions, and wallet withdrawals,
/// transfers and bill payments from the admin's threshold), the app still
/// asks the customer to sign in again, PIN or not.
abstract final class FinancePinRules {
  static const int length = 4;

  /// Wrong PINs in a row before it is blocked; "Forgot PIN?" unblocks it.
  static const int maxTries = 5;

  static final RegExp _digits = RegExp(r'^[0-9]+$');

  static bool wellFormed(String pin) => pin.length == length && _digits.hasMatch(pin);

  /// Too easy to guess: one digit repeated (1111) or a straight run up or
  /// down (1234, 9876).
  static bool tooEasy(String pin) {
    if (!wellFormed(pin)) return false;
    final List<int> d = pin.codeUnits.map((u) => u - 48).toList();
    if (d.every((x) => x == d.first)) return true;
    bool run(int step) {
      for (int i = 1; i < d.length; i++) {
        if (d[i] - d[i - 1] != step) return false;
      }
      return true;
    }

    return run(1) || run(-1);
  }

  static const String _version = 'v1';
  static const int _rounds = 2000;

  static String _hash(String uid, String pin, String salt) {
    final List<int> seed = utf8.encode('$salt:$uid:$pin');
    List<int> digest = sha256.convert(seed).bytes;
    for (int i = 0; i < _rounds; i++) {
      digest = sha256.convert([...digest, ...seed]).bytes;
    }
    return base64Url.encode(digest);
  }

  /// What is kept for [pin]: `v1:<salt>:<hash>`.
  static String record(String uid, String pin, {Random? random}) {
    final Random r = random ?? Random.secure();
    final String salt = base64Url.encode(List<int>.generate(16, (_) => r.nextInt(256)));
    return '$_version:$salt:${_hash(uid, pin, salt)}';
  }

  /// True when [pin] is the one [record] was made from, for [uid].
  static bool matches(String? record, String uid, String pin) {
    if (record == null || !wellFormed(pin)) return false;
    final List<String> parts = record.split(':');
    if (parts.length != 3 || parts[0] != _version) return false;
    final String expected = parts[2];
    final String actual = _hash(uid, pin, parts[1]);
    if (expected.length != actual.length) return false;
    int diff = 0;
    for (int i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ actual.codeUnitAt(i);
    }
    return diff == 0;
  }

  static int triesLeft(int fails) => max(0, maxTries - fails);

  static bool blocked(int fails) => fails >= maxTries;
}

/// Where the PIN is kept: the app's preferences, per account.
abstract final class FinancePinStore {
  /// Kept when the preferences are cleared at sign-out.
  static const String prefix = 'financePin_';

  static String recordKey(String uid) => '${prefix}record_$uid';
  static String failsKey(String uid) => '${prefix}fails_$uid';

  static String? record(String uid) {
    final String value = Preferences.getString(recordKey(uid));
    return value.isEmpty ? null : value;
  }

  static bool isSet(String uid) => record(uid) != null;

  static int fails(String uid) => Preferences.getInt(failsKey(uid));

  static Future<void> save(String uid, String pin) async {
    await Preferences.setString(recordKey(uid), FinancePinRules.record(uid, pin));
    await Preferences.setInt(failsKey(uid), 0);
  }

  static Future<void> remove(String uid) async {
    await Preferences.clearKeyData(recordKey(uid));
    await Preferences.clearKeyData(failsKey(uid));
  }

  /// Checks [pin] and counts a wrong one. Blocked: always false.
  static Future<FinancePinCheck> check(String uid, String pin) async {
    final int before = fails(uid);
    if (FinancePinRules.blocked(before)) return const FinancePinCheck(ok: false, triesLeft: 0);
    if (FinancePinRules.matches(record(uid), uid, pin)) {
      if (before != 0) await Preferences.setInt(failsKey(uid), 0);
      return const FinancePinCheck(ok: true, triesLeft: FinancePinRules.maxTries);
    }
    final int now = before + 1;
    await Preferences.setInt(failsKey(uid), now);
    return FinancePinCheck(ok: false, triesLeft: FinancePinRules.triesLeft(now));
  }
}

class FinancePinCheck {
  final bool ok;
  final int triesLeft;

  const FinancePinCheck({required this.ok, required this.triesLeft});

  bool get blocked => !ok && triesLeft == 0;
}
