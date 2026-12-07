import 'dart:convert';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The new booking (a ride, a service) being sent: what it is for (spec F27),
/// so that another booking is never taken for one whose result is not known
/// yet, nor written under its id.
abstract final class BookingAttempt {
  static const String storeKey = 'bookingAttempts';
  static const String rides = 'ride:new:';

  /// What tells one booking from another, as text.
  static String sign(List<Object?> parts) => jsonEncode(parts, toEncodable: (o) => '$o');

  /// [sign] of an On Demand booking. [total]: what is paid for it now.
  static String signService(OnProviderOrderModel order, {String method = '', double total = 0}) => sign([
        order.provider.id,
        order.quantity,
        order.address?.id,
        order.address?.location?.latitude,
        order.address?.location?.longitude,
        order.scheduleDateTime?.millisecondsSinceEpoch,
        order.notes,
        order.couponCode,
        method,
        total,
      ]);

  /// The id to send the booking [what] of [scope] under: its earlier attempt's
  /// when it is the same booking. Throws when an earlier, different one may
  /// still go through or just did: nothing is sent then.
  static Future<String> begin(String scope, String what, String Function() create) async {
    final String? open = AttemptIds.open(scope);
    if (open == null || !await isFor(scope, open, what)) {
      await BookingPayment.requireUnpaid(scope);
      // It is certain that the other one was not made: this one has its own id.
      AttemptIds.done(scope);
    }
    final String id = AttemptIds.of(scope, create);
    await _remember(scope, id, what);
    return id;
  }

  static String _key(String scope) => '${TransactionGuard.uid()}|$scope';

  static Future<Map<String, dynamic>> _stored() async {
    final stored = jsonDecode((await SharedPreferences.getInstance()).getString(storeKey) ?? '{}');
    return stored is Map<String, dynamic> ? stored : {};
  }

  static Future<void> _remember(String scope, String id, String what) async {
    try {
      final Map<String, dynamic> all = await _stored();
      all[_key(scope)] = {'id': id, 'what': what};
      await (await SharedPreferences.getInstance()).setString(storeKey, jsonEncode(all));
    } catch (e) {
      log('booking attempt not kept: $e');
    }
  }

  /// Whether [id] was for the booking [what]; unknown is no.
  static Future<bool> isFor(String scope, String id, String what) async {
    try {
      final Object? stored = (await _stored())[_key(scope)];
      return stored is Map && stored['id'] == id && stored['what'] == what;
    } catch (e) {
      log('booking attempt not read: $e');
      return false;
    }
  }

  /// At the start of the app: a ride only confirmed now (the app may have been
  /// closed since) is put in the customer's rides in progress.
  static void register() => TransactionGuard.settled[rides] = _rideSettled;

  static Future<void> _rideSettled(PendingTransaction t, bool done) async {
    if (!done || t.id.isEmpty || t.uid.isEmpty) return;
    await FireStoreUtils.fireStore.collection(CollectionName.users).doc(t.uid).update({
      'inProgressOrderID': FieldValue.arrayUnion([t.id]),
    }).timeout(const Duration(seconds: 8));
    final user = Constant.userModel;
    if (user != null && user.id == t.uid && !(user.inProgressOrderID ?? const []).contains(t.id)) {
      user.inProgressOrderID = [...?user.inProgressOrderID, t.id];
    }
  }
}
