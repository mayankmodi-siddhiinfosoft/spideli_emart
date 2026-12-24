import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/topupTranHistory.dart';
import 'package:spideliprovider/utils/product_service_commission.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:uuid/uuid.dart';

/// The booking is not in a state that takes the action ([status]: the one found,
/// '' when the booking is gone). Nothing was written.
class BookingClosedException implements Exception {
  final String status;

  const BookingClosedException(this.status);

  @override
  String toString() => 'BookingClosedException($status)';
}

/// The booking cannot be completed yet: [message] says why (a translation key).
/// Nothing was written.
class BookingNotReadyException implements Exception {
  final String message;

  const BookingNotReadyException(this.message);

  @override
  String toString() => 'BookingNotReadyException($message)';
}

/// A part of the money that goes with a booking's status, done on its own when
/// the server refuses it with the status. Safe to repeat; [alone]'s `fresh` is
/// true when the status was just written without it.
typedef BookingMoneyPart = ({String step, Future<void> Function({required bool fresh}) alone});

/// What a booking owes its provider at one moment, gathered for ONE transaction
/// with the status that earns it (spec F27): the `wallet` rows, the change of the
/// balance and the booking's own fields. The flags on the booking
/// (`providerCredited`, `extraChargesCredited`, `tasksCredited`) keep each part to
/// once, whichever app, device or version gets there first. Mirrored in the
/// Provider and Worker apps: keep the two copies identical but for the imports.
class BookingSettlement {
  /// The notes of the wallet lines a closed booking writes.
  static const String amountNote = 'Booking Amount';
  static const String extraChargesNote = 'Booking Extra charges';

  BookingSettlement(this.order, this.stored);

  final OnProviderOrderModel order;

  /// The booking as read in the transaction.
  final Map<String, dynamic> stored;

  /// `wallet` rows by id.
  final Map<String, Map<String, dynamic>> rows = {};

  /// The booking's fields that go with them.
  final Map<String, dynamic> fields = {};

  double balanceChange = 0;

  String get _providerId => order.provider.author.toString();

  bool get _cash => order.payment_method.toLowerCase() == "cod";

  void _row(double amount, {required bool topUp, required String note}) {
    final TopupTranHistoryModel history = TopupTranHistoryModel(
      amount: amount,
      id: const Uuid().v4(),
      orderId: order.id,
      userId: _providerId,
      date: Timestamp.now(),
      isTopup: topUp,
      paymentMethod: "Wallet",
      paymentStatus: "success",
      serviceType: 'ondemand-service',
      note: note,
      transactionUser: "provider",
    );
    rows[history.id] = history.toJson();
    balanceChange += topUp ? amount : -amount;
  }

  void _commissionRow(double amount, {String suffix = ''}) {
    rows[ProductServiceCommission.walletRowId(order.id, suffix: suffix)] =
        ProductServiceCommission.walletRow(orderId: order.id, userId: _providerId, amount: amount, transactionUser: 'provider', date: Timestamp.now(), serviceType: 'ondemand-service', suffix: suffix);
    balanceChange -= amount;
  }

  /// The service itself: what the booking earns, less the current admin
  /// commission and the Admin Product & Service Commission, what the booking's
  /// rule comes to on it (nothing when a panel took it already, or the booking
  /// records no rule).
  void service() {
    if (stored['providerCredited'] == true) return;
    double taxAmount = 0.0;
    final double base = order.jobPrice - (double.tryParse(order.discount.toString()) ?? 0);
    final double adminRate = double.tryParse(order.adminCommission ?? '') ?? 0;
    final double adminCommission = (order.adminCommissionType == 'Percent' || order.adminCommissionType == 'percentage') ? (base * adminRate) / 100 : adminRate;
    if (order.taxModel != null) {
      for (var element in order.taxModel!) {
        taxAmount = taxAmount + getTaxValue(amount: base.toString(), taxModel: element);
      }
    }
    // Every extra charge of the booking (an older one: its one charge).
    final double extras = _cash ? 0 : order.extraChargesTotal;
    final double credit = _cash ? 0 : base + taxAmount + extras;
    final double productService = ProductServiceCommission.dueOn(stored, base: base, items: ProductServiceCommission.bookingItems(stored));
    if (credit > 0) _row(credit, topUp: true, note: amountNote);
    if (adminCommission > 0) _row(adminCommission, topUp: false, note: 'Admin commission Deducted');
    if (productService > 0) _commissionRow(productService);
    fields['providerCredited'] = true;
    if (extras > 0) fields['extraChargesCredited'] = extras;
    if (productService > 0) fields[ProductServiceCommission.amountField] = productService;
  }

  /// The extra charges of a fixed-price booking, credited at Accept before the
  /// job added any: the paid ones not credited yet, at completion, without
  /// commission (`.claude/EXTRA-CHARGES-SPEC.md` section 5). Cash stays with the
  /// provider. `extraChargesCredited` keeps it to once per charge.
  void extraCharges() {
    if (_cash) return;
    final double paid = OnProviderOrderModel.fromJson(stored).extraChargeItems.where((e) => e.paid).fold(0.0, (total, e) => total + e.amount);
    final double due = paid - (double.tryParse('${stored['extraChargesCredited'] ?? 0}') ?? 0);
    if (due <= 0) return;
    _row(due, topUp: true, note: extraChargesNote);
    fields['extraChargesCredited'] = paid;
  }

  /// A completed job's paid tasks: their price, with no current admin commission,
  /// as for extra charges, and the Admin Product & Service Commission on it.
  /// `tasksCredited` keeps it to once. Whatever the service was paid with: what
  /// came through the app for tasks is the provider's, cash they already hold.
  void tasks(TaskSettlement settlement) {
    if (stored[TaskJob.tasksCredited] == true) return;
    final double productService = ProductServiceCommission.dueOnTasks(stored, tasksPrice: settlement.commissionBase);
    if (settlement.credit > 0) _row(settlement.credit, topUp: true, note: TaskJob.creditedNote);
    if (productService > 0) {
      _commissionRow(productService, suffix: TaskJob.tasks);
      final double taken = fields.containsKey(ProductServiceCommission.amountField) ? fields[ProductServiceCommission.amountField] as double : ProductServiceCommission.amountOf(stored);
      fields[ProductServiceCommission.amountField] = taken + productService;
    }
    fields[TaskJob.tasksCredited] = true;
  }

  /// What completing a booking credits: an hourly booking now, a fixed-price one
  /// its extra charges (the rest at Accept), and a task job's paid tasks. Nothing
  /// else credits the provider for tasks.
  void completion(TaskSettlement? settlement) {
    if (order.provider.priceUnit == "Fixed") {
      extraCharges();
    } else {
      service();
    }
    if (settlement != null) tasks(settlement);
  }

  /// Writes the rows and, on [provider] (its `users` document, read in the
  /// transaction), the balance with [also]. Only these fields, so no other field
  /// of the provider is touched; a balance stored as text (older panel writes)
  /// reads as its number. Returns the new balance, null when it does not move.
  /// The caller writes [fields] with the status, in one update.
  num? writeTo(Transaction transaction, FirebaseFirestore db, DocumentSnapshot<Map<String, dynamic>> provider, {Map<String, dynamic> also = const {}}) {
    for (final row in rows.entries) {
      transaction.set(db.collection(WALLET).doc(row.key), row.value);
    }
    if (!provider.exists || (rows.isEmpty && also.isEmpty)) return null;
    final num? balance = rows.isEmpty ? null : (num.tryParse('${provider.data()?['wallet_amount'] ?? 0}') ?? 0) + balanceChange;
    transaction.update(provider.reference, {'wallet_amount': ?balance, ...also});
    return balance;
  }

  /// [part] of what [order] owes its provider, in a transaction of its own, while
  /// the booking is in one of [statuses]. Returns the new balance, null when
  /// nothing moves.
  static Future<num?> alone(FirebaseFirestore db, OnProviderOrderModel order, void Function(BookingSettlement settlement) part, {required List<String> statuses}) {
    final DocumentReference<Map<String, dynamic>> bookingRef = db.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> userRef = db.collection(USERS).doc(order.provider.author.toString());
    return db.runTransaction<num?>((transaction) async {
      final Map<String, dynamic>? stored = (await transaction.get(bookingRef)).data();
      if (stored == null || !statuses.contains(stored['status'])) return null;
      final DocumentSnapshot<Map<String, dynamic>> provider = await transaction.get(userRef);
      final BookingSettlement settlement = BookingSettlement(order, stored);
      part(settlement);
      if (settlement.fields.isEmpty) return null;
      final num? balance = settlement.writeTo(transaction, db, provider);
      transaction.update(bookingRef, settlement.fields);
      return balance;
    }, timeout: TransactionGuard.firestoreLimit);
  }

  /// What the server answers when the money, not the status, may not be written.
  static const Set<String> _refusals = {'permission-denied', 'invalid-argument', 'not-found'};

  /// The statuses written without their money whose answer is not known yet.
  static final Set<String> _unsettled = {};

  /// Sends a booking's status with the money that goes with it, [write], in ONE
  /// transaction. Only when the server refuses that is the status written
  /// without its money, and each of [parts] then tried on its own and, refused
  /// again, left out and logged: a booking is never stuck on it.
  static Future<void> send(
    Future<void> Function({required bool money}) write, {
    required List<BookingMoneyPart> parts,
    required String scope,
    required String id,
    required List<GuardCheck> checks,
    FutureOr<void> Function()? onLate,
  }) async {
    // The status is being written without its money, by this call.
    bool split = false;

    Future<void> settle() async {
      // Never for a status written by something else (a panel credits by itself).
      if (!_unsettled.remove(scope)) return;
      await TransactionGuard.after(() async {
        for (final BookingMoneyPart part in parts) {
          try {
            await part.alone(fresh: split).timeout(const Duration(seconds: 15));
          } catch (e) {
            log("${part.step} of booking $id: $e");
          }
        }
      }, limit: const Duration(seconds: 15));
    }

    await TransactionGuard.run<bool?>(
      () async {
        try {
          await write(money: true);
        } on FirebaseException catch (e) {
          if (parts.isEmpty || !_refusals.contains(e.code)) rethrow;
          log("booking $id refused with its money, sent without: $e");
          split = true;
          _unsettled.add(scope);
          try {
            await write(money: false);
          } catch (e) {
            if (TransactionGuard.failureOf(e) == TransactionFailure.refused) _unsettled.remove(scope);
            rethrow;
          }
        }
        return true;
      },
      scope: scope,
      id: id,
      label: 'Booking',
      checks: checks,
      onLate: () async {
        await settle();
        await onLate?.call();
      },
    );
    await settle();
  }

  /// [send] with its proof read in the transaction; the rules can refuse to read
  /// a document that does not exist yet, never one that does: then without.
  static Future<T> withProof<T>(Future<T> Function({required bool readProof}) send) async {
    try {
      return await send(readProof: true);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      return send(readProof: false);
    }
  }
}
