import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:get/get.dart';

/// The app's own "no" to a cancellation, with the message for the customer.
class CancelRefused implements Exception {
  final String message;

  const CancelRefused(this.message);

  @override
  String toString() => message;
}

/// A customer's cancellation of a booking (with its refund, if any) in one
/// transaction through [TransactionGuard] (spec F27).
abstract final class CancelOnce {
  /// [stored] was cancelled by the customer already: an earlier attempt whose
  /// answer was lost.
  static bool isDone(Map<String, dynamic> stored, String cancelledStatus) => stored['status'] == cancelledStatus && stored['cancelledBy'] == 'customer';

  /// The row of the refund of booking [id]: one per booking, so it is never
  /// given twice.
  static String refundId(String id) => 'refund_$id';

  /// Runs [cancel] on the document at [path]; null on success, else a message
  /// for the customer ('' = nothing to say: a second tap). [cancel] throws
  /// [CancelRefused] to refuse; a `cancelledBy` of the customer proves it. Its
  /// `readRow` goes to `FireStoreUtils.applyRefundTx`.
  static Future<String?> run(String path, Future<void> Function(Transaction tx, bool readRow) cancel, {required String failed}) async {
    Future<void> attempt({required bool readRow}) =>
        FireStoreUtils.fireStore.runTransaction<void>((tx) => cancel(tx, readRow), timeout: TransactionGuard.firestoreLimit);
    try {
      await TransactionGuard.run<void>(
        () async {
          try {
            await attempt(readRow: true);
          } on FirebaseException catch (e) {
            // Rules that refuse to read a wallet row that does not exist yet.
            if (e.code != 'permission-denied') rethrow;
            await attempt(readRow: false);
          }
        },
        scope: 'cancel:$path',
        id: path,
        label: 'Request',
        checks: [GuardCheck(path, field: 'cancelledBy', values: const ['customer'])],
      );
      return null;
    } on CancelRefused catch (e) {
      return e.message;
    } catch (e) {
      log('not cancelled: $path ($e)');
      if (TransactionGuard.failureOf(e) == TransactionFailure.busy) return '';
      return (TransactionGuard.messageOf(e) ?? failed).tr;
    }
  }

  /// The session's copy of the balance, after a refund to [userId].
  static Future<void> walletChanged(String userId) => TransactionGuard.after(() async {
        final data = (await FireStoreUtils.fireStore.collection(CollectionName.users).doc(userId).get()).data();
        final num? total = num.tryParse('${data?['wallet_amount'] ?? ''}');
        if (total != null && Constant.userModel?.id == userId) Constant.userModel!.walletAmount = total;
      });
}
