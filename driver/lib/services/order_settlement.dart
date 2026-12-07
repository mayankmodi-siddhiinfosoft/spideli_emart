import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/models/wallet_transaction_model.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/transaction_guard.dart';

/// One wallet row of a completion and what it changes on the balance
/// (negative for a debit). The row's `id` is fixed by the order and the
/// purpose, so a retry finds it.
class WalletMovement {
  final WalletTransactionModel row;
  final num amount;

  const WalletMovement(this.row, this.amount);
}

/// The order was cancelled or rejected meanwhile: it is not completed and
/// nothing is paid.
class OrderCancelledException implements Exception {
  const OrderCancelledException();

  @override
  String toString() => 'OrderCancelledException';
}

/// The end of a Cab / Intercity ride or of a rental booking (spec F27): its
/// wallet rows, the balance and the order's `Order Completed`, all in ONE
/// transaction and once per order.
///
/// Each row used to be a plain write under a new id followed by its own
/// balance transaction, then the order's status: a try that stopped half-way
/// paid again on the next one, and a failed credit still completed the order.
///
/// `driverCredited: true` is written by that transaction, as for a parcel
/// (`ParcelCompletionRules`). An order the driver ended without signal, or
/// whose wallet write was refused, is left `creditPending: true` and its
/// money follows later ([resume]).
abstract final class OrderSettlement {
  static const String credited = 'driverCredited';
  static const String pending = 'creditPending';

  static String creditRowId(String kind, String orderId) => '${kind}_credit_$orderId';
  static String commissionRowId(String kind, String orderId) => '${kind}_commission_$orderId';

  /// The order's fields when its money is still to come.
  static Map<String, dynamic> pendingFields(Map<String, dynamic> fields) => {...fields, 'status': Constant.orderCompleted, pending: true};

  static void _refuseCancelled(Map<String, dynamic>? order) {
    if (const [Constant.orderCancelled, Constant.orderRejected].contains(order?['status'])) throw const OrderCancelledException();
  }

  /// Completes the order through [TransactionGuard]: throws as it does, so an
  /// unanswered try is checked before another one. [userId] is whose wallet
  /// moves. False when the order is ended and its money is left owed.
  static Future<bool> complete({
    required String collection,
    required String orderId,
    required String label,
    required String? userId,
    required List<WalletMovement> movements,
    Map<String, dynamic> fields = const {},
    FutureOr<void> Function()? onLate,
  }) async {
    await TransactionGuard.requireOnline();
    // The trip's start, the kilometers: queued writes of this phone go first,
    // else they would land after the completion and reopen the order.
    if (!await FireStoreUtils.queuedWritesSent()) throw const OfflineException();
    final Set<String> made = await _olderRows(orderId, userId, movements);
    final Map<String, dynamic> completion = {...fields, 'status': Constant.orderCompleted};
    Future<void> settle() => _settle(collection: collection, orderId: orderId, userId: userId, movements: movements, fields: completion, made: made);
    try {
      await TransactionGuard.run<void>(
        settle,
        scope: 'settle:$collection:$orderId',
        id: orderId,
        label: label,
        checks: [GuardCheck('$collection/$orderId', field: credited, values: const ['true'])],
        // Pays nothing twice; puts the status back if it was written over.
        readBack: () => settle().timeout(TransactionGuard.firestoreLimit),
        precheck: false,
        onLate: onLate,
      );
      return true;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      // The wallet refused the money: the order still ends, its money owed.
      log('OrderSettlement: $collection/$orderId is left pending: $e');
      final ref = _ref(collection, orderId);
      await FireStoreUtils.fireStore.runTransaction<void>((tx) async {
        _refuseCancelled((await tx.get(ref)).data());
        tx.update(ref, pendingFields(fields));
      }).timeout(TransactionGuard.firestoreLimit);
      return false;
    }
  }

  /// Ends an order paid in cash without signal: its status waits on the phone
  /// (false) with the money owed, and [onSent] runs once the server has it.
  static Future<bool> queueEnd({
    required String collection,
    required String orderId,
    Map<String, dynamic> fields = const {},
    required FutureOr<void> Function() onSent,
  }) async {
    final ref = _ref(collection, orderId);
    Map<String, dynamic>? known;
    try {
      known = (await ref.get(const GetOptions(source: Source.cache)).timeout(const Duration(seconds: 3))).data();
    } catch (e) {
      log('OrderSettlement.queueEnd: $collection/$orderId not in the cache: $e');
    }
    _refuseCancelled(known);
    final Future<void> write = ref.update(pendingFields(fields));
    unawaited(write.then((_) => onSent()).catchError((Object e) => log('OrderSettlement.queueEnd: $e')));
    return FireStoreUtils.sendOrQueue(write);
  }

  static DocumentReference<Map<String, dynamic>> _ref(String collection, String orderId) => FireStoreUtils.fireStore.collection(collection).doc(orderId);

  /// True when the money moved now.
  static Future<bool> _settle({
    required String collection,
    required String orderId,
    required String? userId,
    required List<WalletMovement> movements,
    required Map<String, dynamic> fields,
    required Set<String> made,
  }) async {
    final FirebaseFirestore db = FireStoreUtils.fireStore;
    final DocumentReference<Map<String, dynamic>> orderRef = _ref(collection, orderId);
    final DocumentReference<Map<String, dynamic>>? userRef = (userId == null || userId.isEmpty) ? null : db.collection(CollectionName.users).doc(userId);
    DocumentReference<Map<String, dynamic>> rowRef(WalletMovement m) => db.collection(CollectionName.wallet).doc(m.row.id);
    num? newTotal;
    final bool paid = await db.runTransaction<bool>((tx) async {
      newTotal = null;
      final DocumentSnapshot<Map<String, dynamic>> stored = await tx.get(orderRef);
      final Map<String, dynamic> order = stored.data() ?? const {};
      if (order[credited] == true) {
        // Paid already. A stale write of this phone may have reopened it
        // since; a cancellation after the payment stays.
        final bool cancelled = const [Constant.orderCancelled, Constant.orderRejected].contains(order['status']);
        final Map<String, dynamic> missing = {
          if (!cancelled)
            for (final e in {...fields, 'status': Constant.orderCompleted}.entries)
              if (order[e.key] != e.value) e.key: e.value,
          if (order[pending] == true) pending: false,
        };
        if (missing.isNotEmpty) tx.update(orderRef, missing);
        return false;
      }
      _refuseCancelled(order);
      final List<WalletMovement> due = [];
      for (final WalletMovement m in movements) {
        if (!made.contains(m.row.id) && !(await tx.get(rowRef(m))).exists) due.add(m);
      }
      final DocumentSnapshot<Map<String, dynamic>>? user = userRef == null ? null : await tx.get(userRef);
      for (final WalletMovement m in due) {
        tx.set(rowRef(m), m.row.toJson());
      }
      if (user != null && user.exists && due.isNotEmpty) {
        newTotal = due.fold<num>(num.tryParse(user.data()?['wallet_amount']?.toString() ?? '') ?? 0, (total, m) => total + m.amount);
        tx.update(userRef!, {'wallet_amount': newTotal});
      }
      final Map<String, dynamic> done = {...fields, credited: true, pending: false};
      stored.exists ? tx.update(orderRef, done) : tx.set(orderRef, done, SetOptions(merge: true));
      return true;
    });
    // Keep the signed-in user's copy in step.
    if (newTotal != null && Constant.userModel?.id == userId) {
      Constant.userModel!.walletAmount = newTotal;
    }
    return paid;
  }

  /// The movements an older version of the app made for this order, under
  /// random row ids (it was stopped before the order was completed).
  static Future<Set<String>> _olderRows(String orderId, String? userId, List<WalletMovement> movements) async {
    try {
      final rows = await FireStoreUtils.fireStore
          .collection(CollectionName.wallet)
          .where('order_id', isEqualTo: orderId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 10));
      return {
        for (final WalletMovement m in movements)
          if (rows.docs.any((d) => d.data()['user_id'] == userId && d.data()['note'] == m.row.note && d.data()['isTopUp'] == m.row.isTopup)) m.row.id!,
      };
    } catch (e) {
      // Nothing is sent yet.
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) throw const OfflineException();
      log('OrderSettlement: older rows of $orderId not read: $e');
      return const {};
    }
  }

  /// The orders of [driverId] ended without their money: pays it now.
  /// [movementsOf] works them out from the stored order; [onPaid] runs for
  /// each one paid now. Waits for the orders' own queued writes. Never throws.
  static Future<void> resume({
    required String collection,
    required String driverId,
    required ({String? userId, List<WalletMovement> movements}) Function(Map<String, dynamic> order) movementsOf,
    Future<void> Function(Map<String, dynamic> order)? onPaid,
  }) async {
    if (driverId.isEmpty) return;
    if (!await FireStoreUtils.queuedWritesSent()) {
      FireStoreUtils.whenQueueSent(() => resume(collection: collection, driverId: driverId, movementsOf: movementsOf, onPaid: onPaid));
      return;
    }
    try {
      final orders = await FireStoreUtils.fireStore
          .collection(collection)
          .where('driverId', isEqualTo: driverId)
          .where(pending, isEqualTo: true)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 15));
      for (final doc in orders.docs) {
        // Not on the server yet: its own write brings it there first.
        if (doc.metadata.hasPendingWrites || doc.data()['status'] != Constant.orderCompleted) continue;
        try {
          final due = movementsOf(doc.data());
          final Set<String> made = await _olderRows(doc.id, due.userId, due.movements);
          final bool paid = await _settle(collection: collection, orderId: doc.id, userId: due.userId, movements: due.movements, fields: const {}, made: made)
              .timeout(TransactionGuard.firestoreLimit);
          if (paid) await onPaid?.call(doc.data());
        } catch (e) {
          log('OrderSettlement.resume ${doc.id}: $e');
        }
      }
    } catch (e) {
      log('OrderSettlement.resume $collection: $e');
    }
  }
}
