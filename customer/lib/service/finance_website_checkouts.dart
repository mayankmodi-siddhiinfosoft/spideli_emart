import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:crypto/crypto.dart';
import 'package:customer/utils/transaction_guard.dart';

/// Where a purchase on the website stands: the request to open, or ([over])
/// one that was paid since the customer left it.
typedef WebsiteCheckout = ({String id, Map<String, dynamic>? data, bool over});

/// Spec F27: the requests whose payment the website runs (F14's top-ups,
/// #114's subscriptions, F5's tickets). Each keeps its id on the device from
/// before it is made until its result is known, so a retry after a lost
/// answer makes the same request, and one just left unfinished is found
/// again (its status read from the server) before it can be paid again.
abstract final class WebsiteCheckouts {
  /// How long a request left unfinished is gone back to (the website's own
  /// pages wait 10 minutes); after it, buying again is a new purchase.
  static const Duration goesOn = Duration(minutes: 15);

  static String _scope(String target) => 'checkout:$target';

  static String _choice(String target, String choice) => '${_scope(target)}#${sha1.convert(utf8.encode(choice))}';

  /// The request for [target] (what is bought) with [choice] (how): the same
  /// one left unfinished a moment ago, with its data as the server has it,
  /// else a new id ([newId]), its data null: to be made. Never one of another
  /// choice. Throws when the server cannot be asked about the earlier one:
  /// nothing may be paid then.
  static Future<WebsiteCheckout> attempt({
    required String target,
    required String choice,
    required String Function() newId,
    required Future<Map<String, dynamic>?> Function(String id) read,
    required bool Function(Map<String, dynamic> data) isFinal,
  }) async {
    final String scope = _choice(target, choice);
    final String? last = AttemptIds.open(scope);
    if (last != null) {
      final Map<String, dynamic>? data = await _read(last, read);
      // Not there: the same request again (its answer was lost).
      if (data == null) return (id: last, data: null, over: false);
      final bool ended = isFinal(data);
      if (_fresh(data) && data['status'] != 'failed') {
        // Paid since the customer left it: told once, never paid again.
        if (ended) AttemptIds.done(scope);
        return (id: last, data: data, over: ended);
      }
      AttemptIds.done(scope);
    }
    return (id: AttemptIds.of(scope, newId), data: null, over: false);
  }

  static Future<Map<String, dynamic>?> _read(String id, Future<Map<String, dynamic>?> Function(String id) read) async {
    try {
      return await read(id).timeout(TransactionGuard.readLimit);
    } on FirebaseException catch (e) {
      // The rules may not let a missing request be read: never made.
      if (e.code == 'permission-denied' || e.code == 'not-found') return null;
      rethrow;
    }
  }

  static bool _fresh(Map<String, dynamic> data) {
    final Object? at = data['createdAt'];
    return at is! Timestamp || TransactionGuard.now().difference(at.toDate()) < goesOn;
  }

  /// The customer is back from the page of [target]'s request: once [data]
  /// is its result, the next one is a new request.
  static void settle(String target, Map<String, dynamic>? data, bool Function(Map<String, dynamic> data) isFinal) {
    if (data != null && isFinal(data)) AttemptIds.done(_scope(target));
  }
}
