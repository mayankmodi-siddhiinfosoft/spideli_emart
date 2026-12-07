import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/models/cab_order_model.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/ride_paid_price.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:get/get.dart';

/// Refuses, inside a wallet payment's own transaction, a booking that is
/// already paid: no money is taken, and the customer is told it is done
/// instead of that it failed.
class PaidOnce {
  /// The transaction found the booking already paid.
  bool alreadyPaid = false;

  static bool _paymentStatus(Map<String, dynamic> stored) => stored['paymentStatus'] == true;

  /// [write] (the paid state), refused when the stored document is [paid].
  WalletOrderWrite refuse(WalletOrderWrite write, {bool Function(Map<String, dynamic> stored) paid = _paymentStatus}) {
    // A new document is never written twice by itself.
    if (write.create) return write;
    Map<String, dynamic> fields(Map<String, dynamic> stored) {
      // Reset on every attempt: Firestore re-runs the transaction.
      alreadyPaid = paid(stored);
      if (alreadyPaid) throw AlreadyDoneException(write.ref.id);
      return write.fromStored?.call(stored) ?? const {};
    }

    return write.update ? WalletOrderWrite.update(write.ref, write.data, fromStored: fields) : WalletOrderWrite.setKnownFields(write.ref, write.data, fromStored: fields);
  }
}

/// An earlier attempt, of the same or of another booking, just turned out to
/// have gone through: nothing was sent now.
class EarlierDone extends AlreadyDoneException {
  final String label;

  const EarlierDone(super.id, this.label);
}

/// The payments of the bookings (rides, rentals, parcels, On Demand) against a
/// lost connection (spec F27). [scope] names one payment of one booking,
/// whatever its method: a payment whose result is not known yet is never made
/// again with another method.
abstract final class BookingPayment {
  static const String refusedMessage = "Something went wrong, please contact admin.";

  static String rideScope(String? id) => 'ride:${id ?? ''}:pay';

  static String rentalScope(String? id) => 'rental:${id ?? ''}:pay';

  /// The ride (or rental, ...) is paid: what its payment changes on it.
  static GuardCheck paid(String collection, String? id) => GuardCheck('$collection/$id', field: 'paymentStatus', values: const ['true']);

  /// A gateway took the money of [scope] and its record is still to be saved.
  static bool isSaving(String scope) => TransactionGuard.pending.any((p) => p.paid && p.scope.startsWith('$scope|'));

  /// [isSaving], telling the customer not to pay again.
  static bool blocked(String scope) {
    if (!isSaving(scope)) return false;
    TransactionGuard.show(const UnconfirmedException(paid: true));
    return true;
  }

  /// Fails when [scope] is paid, or may be: before any other way to pay it.
  static Future<void> requireUnpaid(String scope) async {
    if (isSaving(scope)) throw const UnconfirmedException(paid: true);
    final PendingTransaction? earlier = TransactionGuard.pendingOf(scope);
    if (earlier == null) return;
    final String? open = AttemptIds.open(scope);
    await TransactionGuard.settlePending();
    if (TransactionGuard.pendingOf(scope) != null || open == null) throw const UnconfirmedException();
    // Its identifier is closed only when it went through.
    if (AttemptIds.open(scope) != open) throw EarlierDone(scope, earlier.label);
  }

  /// Tells the customer about [e], once the loader is closed.
  static void tell(Object e, {String? refused}) {
    ShowToastDialog.closeLoader();
    if (e is EarlierDone) {
      ShowToastDialog.showToast('Confirmed: @label'.trParams({'label': e.label.tr}));
    } else {
      TransactionGuard.show(e, refused: refused);
    }
  }

  static bool _opening = false;

  /// Opens a payment gateway for [scope]: one at a time, never offline, never
  /// while an earlier payment of it may have gone through. [open] makes its
  /// requests with a time limit and closes the loader before its page; on any
  /// error the loader is closed here and the customer is told.
  static Future<void> openGateway(String scope, Future<void> Function() open, {Future<void> Function()? prepare}) async {
    if (_opening) return;
    _opening = true;
    try {
      ShowToastDialog.showLoader("Please wait");
      await TransactionGuard.requireOnline();
      await requireUnpaid(scope);
      await prepare?.call();
      await open();
    } catch (e) {
      log('gateway not opened: $e');
      tell(e, refused: refusedMessage);
    } finally {
      _opening = false;
    }
  }

  /// [openGateway]'s checks alone, for a gateway that handles its own errors.
  static Future<bool> ready(String scope, {Future<void> Function()? prepare}) async {
    bool ok = false;
    await openGateway(scope, () async {
      ShowToastDialog.closeLoader();
      ok = true;
    }, prepare: prepare);
    return ok;
  }

  /// Saves a payment a gateway has ALREADY taken (`TransactionGuard.record`):
  /// kept on the device until it is saved. [send] is the transaction of the
  /// first attempt, when it needs the document as it is stored; [writes] is
  /// what is saved later otherwise. [check] proves this payment.
  ///
  /// Throws [UnconfirmedException] with `paid` for anything that is not saved:
  /// never ask to pay again.
  static Future<void> record({
    required String scope,
    required String id,
    required GuardCheck check,
    required List<GuardWrite> writes,
    String label = 'Payment',
    Future<void> Function()? send,
    FutureOr<void> Function()? onLate,
  }) async {
    final String own = '$scope|$id';
    try {
      if (send == null) {
        await TransactionGuard.record(scope: scope, id: id, label: label, check: check, writes: writes);
      } else {
        await TransactionGuard.run<void>(send, scope: own, id: id, label: label, checks: [check], writes: writes, precheck: false);
      }
    } on TransactionBusyException {
      rethrow;
    } catch (e) {
      log('a paid booking is not saved yet: $e');
      if (onLate != null) {
        TransactionGuard.settled[own] = (t, done) async {
          if (t.scope != own) return;
          TransactionGuard.settled.remove(own);
          if (done) await onLate();
        };
      }
      throw const UnconfirmedException(paid: true);
    }
  }

  /// Commits [writes] in one transaction, unless [check] says it was done.
  static Future<void> commitOnce(GuardCheck check, List<WalletOrderWrite> writes) {
    final FirebaseFirestore db = FireStoreUtils.fireStore;
    return db.runTransaction<void>((transaction) async {
      final Map<String, dynamic>? proof = (await transaction.get(db.doc(check.path))).data();
      if (proof != null && check.passes(proof)) return;
      final List<Map<String, dynamic>>? fields = await WalletOrderWrite.fieldsOf(writes, transaction);
      if (fields == null) return;
      for (int i = 0; i < writes.length; i++) {
        writes[i].write(transaction, fields[i]);
      }
    }, timeout: TransactionGuard.firestoreLimit);
  }

  /// [commitOnce] through [TransactionGuard]: an existing booking changed
  /// without a wallet or gateway payment. Throws the guard's exceptions.
  static Future<void> saveOnce(GuardCheck check, List<WalletOrderWrite> writes, {required String scope, required String id, required String label, FutureOr<void> Function()? onLate}) =>
      TransactionGuard.run<void>(() => commitOnce(check, writes), scope: scope, id: id, label: label, checks: [check], onLate: onLate);

  /// [record] for a ride paid on [paidSubTotal] (see `FireStoreUtils.payRide`):
  /// the price paid is the ride's price.
  static Future<void> recordRide(CabOrderModel ride, {required double paidSubTotal, FutureOr<void> Function()? onLate}) {
    final WalletOrderWrite write = FireStoreUtils.ridePaymentWrite(ride, paidSubTotal: paidSubTotal);
    return _recordBooking(
      rideScope(ride.id),
      CollectionName.rides,
      write,
      // Saved later, the stored ride is not read: the price paid is always
      // written, and the traffic block judged from the ride as last read.
      {...write.data, ...RidePaidPrice.fields({'trafficPricing': ride.trafficPricing}, paidSubTotal)},
      onLate,
    );
  }

  static Future<void> recordRental(RentalOrderModel order, {FutureOr<void> Function()? onLate}) {
    final WalletOrderWrite write = FireStoreUtils.rentalPaymentWrite(order);
    return _recordBooking(rentalScope(order.id), CollectionName.rentalOrders, write, write.data, onLate);
  }

  static Future<void> _recordBooking(String scope, String collection, WalletOrderWrite write, Map<String, dynamic> fields, FutureOr<void> Function()? onLate) => record(
        scope: scope,
        id: AttemptIds.of(scope, () => write.ref.id),
        label: 'Payment',
        check: paid(collection, write.ref.id),
        writes: [GuardWrite.update(write.ref.path, fields)],
        send: () => FireStoreUtils.commitOrderWrites([write]),
        onLate: onLate,
      );
}
