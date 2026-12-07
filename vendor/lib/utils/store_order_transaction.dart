import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:get/get.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/models/wallet_transaction_model.dart';
import 'package:vendor/utils/customer_refund.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/product_service_commission.dart';
import 'package:vendor/utils/region_service.dart';
import 'package:vendor/utils/store_credit_once.dart';
import 'package:vendor/utils/store_money.dart';
import 'package:vendor/utils/store_order_write.dart';
import 'package:vendor/utils/transaction_guard.dart';
import 'package:vendor/utils/wallet_once.dart';

/// Money that goes with a change of an order's status, in the same
/// transaction (spec F27: a lost connection never leaves one without the
/// other). Each writes rows with ids fixed by the order and does nothing when
/// they exist, so it can be run again.
abstract class OrderMoneyPart {
  /// What the store reads when it could not be done (a translation key).
  String get step;

  /// Not recognisable as done: never run a second time.
  bool get onlyWithStatus => false;

  /// Why it was left out of a transaction that went through, or null.
  Object? problem;

  Future<void> read(Transaction t, Map<String, dynamic>? order);

  /// Returns the fields to set on the order. [totals]: the balances the
  /// transaction has already changed, by document path (the customer may be
  /// the store's owner).
  Map<String, dynamic> write(Transaction t, Map<String, num> totals);

  /// The transaction went through.
  void committed() {}
}

/// The store's credit for an order - once per order, whichever of the Store
/// app (accept, self-delivery assign, shipped, completed) and the Driver app
/// (delivery completed) gets there first. The rule is [StoreCreditOnce],
/// shared with the Driver app's `VendorWalletService`: the two `wallet` rows
/// have deterministic ids and are written in ONE transaction with the owner's
/// and the store's `wallet_amount` and the order's `vendorCredited`, after
/// reading the credit row and the order. The order amount and its tax go to
/// the owner `vendor.author` and to the store that took the order, less the
/// Admin Product & Service Commission ([ProductServiceCommission]), whose row
/// goes in the same transaction.
class StoreCreditPart extends OrderMoneyPart {
  final String _orderId;
  final String _ownerId;
  final String _storeId;
  final double _basePrice;
  final double _tax;
  final double _productServiceBase;

  StoreCreditPart._(this._orderId, this._ownerId, this._storeId, this._basePrice, this._tax, this._productServiceBase);

  @override
  String get step => 'Store credit';

  /// Null when nothing is to be credited; [rows] are the order's `wallet`
  /// rows (a credit an older build wrote under a random id is recognised).
  static StoreCreditPart? of(OrderModel order, Iterable<(String, Map<String, dynamic>)> rows) {
    final String orderId = (order.id ?? '').toString();
    // The store owner the credit belongs to: an order whose embedded store
    // snapshot is missing has none.
    final String ownerId = (order.vendor?.author ?? '').toString();
    if (orderId.isEmpty || ownerId.isEmpty) {
      log("store credit: order '$orderId' without an id or a store owner, nothing credited");
      return null;
    }
    if (StoreCreditOnce.anyCreditRow(rows.map((r) => r.$2))) return null;
    final credit = FireStoreUtils.vendorOrderCredit(order);
    return StoreCreditPart._(orderId, ownerId, (order.vendorID ?? order.vendor?.id ?? '').toString(), credit.basePrice, credit.totalTaxAmount, credit.productServiceBase);
  }

  /// Credited by this transaction.
  bool credited = false;
  Map<String, dynamic>? _order;
  VendorWallets? _wallets;
  num? _ownerTotal;

  DocumentReference<Map<String, dynamic>> _row(String id) => FireStoreUtils.fireStore.collection(CollectionName.wallet).doc(id);

  @override
  Future<void> read(Transaction t, Map<String, dynamic>? order) async {
    credited = false;
    _ownerTotal = null;
    _order = order;
    final creditSnap = await t.get(_row(StoreCreditOnce.creditRowId(_orderId)));
    _wallets = StoreCreditOnce.alreadyCredited(creditRowExists: creditSnap.exists, order: order)
        ? null
        : await VendorWallets.read(t, vendorId: _storeId, ownerId: _ownerId);
  }

  @override
  Map<String, dynamic> write(Transaction t, Map<String, num> totals) {
    final VendorWallets? wallets = _wallets;
    if (wallets == null) return const {};
    // What the order's rule comes to on what it credits; nothing when a panel
    // took it already, or the order records no rule.
    final double productServiceCommission = ProductServiceCommission.dueOn(_order, base: _productServiceBase, items: ProductServiceCommission.storeItems(_order));
    Map<String, dynamic> row(String id, double amount, String method, String note) => WalletTransactionModel(
          amount: amount,
          id: id,
          orderId: _orderId,
          userId: _ownerId,
          date: Timestamp.now(),
          isTopup: true,
          note: note,
          paymentMethod: method,
          paymentStatus: "success",
          transactionUser: "vendor",
        ).toJson();
    t.set(_row(StoreCreditOnce.creditRowId(_orderId)), row(StoreCreditOnce.creditRowId(_orderId), _basePrice, "Wallet", "Order Amount credited"));
    t.set(_row(StoreCreditOnce.taxRowId(_orderId)), row(StoreCreditOnce.taxRowId(_orderId), _tax, "tax", "Order Tax credited"));
    if (productServiceCommission > 0) {
      t.set(
        _row(ProductServiceCommission.walletRowId(_orderId)),
        ProductServiceCommission.walletRow(orderId: _orderId, userId: _ownerId, amount: productServiceCommission, transactionUser: 'vendor', date: Timestamp.now()),
      );
    }
    _ownerTotal = wallets.move(t, _basePrice + _tax - productServiceCommission, totals: totals);
    credited = true;
    return {
      StoreCreditOnce.orderFlag: true,
      if (productServiceCommission > 0) ProductServiceCommission.amountField: productServiceCommission,
    };
  }

  @override
  void committed() => VendorWallets.keepCopy(_ownerId, _ownerTotal);
}

/// The customer's cashback: one row per order (`cashback_<orderId>`, shared
/// with the Driver app), with the wallet balance.
class CashbackPart extends OrderMoneyPart {
  final String _orderId;
  final String _customerId;
  final double _amount;

  CashbackPart._(this._orderId, this._customerId, this._amount);

  @override
  String get step => 'Cashback';

  static CashbackPart? of(OrderModel order) {
    if (order.cashback?.cashbackValue == null || order.cashback?.id == null || (order.id ?? '').isEmpty) return null;
    return CashbackPart._(order.id!, order.author?.id ?? '', double.parse("${order.cashback?.cashbackValue ?? 0.0}"));
  }

  bool _paid = false;
  num? _balance;

  DocumentReference<Map<String, dynamic>> get _rowRef => FireStoreUtils.fireStore.collection(CollectionName.wallet).doc(WalletOnce.cashbackRowId(_orderId));
  DocumentReference<Map<String, dynamic>> get _userRef => FireStoreUtils.fireStore.collection(CollectionName.users).doc(_customerId);

  @override
  Future<void> read(Transaction t, Map<String, dynamic>? order) async {
    _balance = null;
    _paid = (await t.get(_rowRef)).exists;
    if (_paid || _customerId.isEmpty) return;
    final user = await t.get(_userRef);
    if (user.exists) _balance = VendorWallets.parse(user.data()?['wallet_amount']);
  }

  @override
  Map<String, dynamic> write(Transaction t, Map<String, num> totals) {
    if (_paid) return const {};
    t.set(
      _rowRef,
      WalletTransactionModel(
        id: WalletOnce.cashbackRowId(_orderId),
        amount: _amount,
        date: Timestamp.now(),
        paymentMethod: "Cashback Amount",
        transactionUser: "user",
        userId: _customerId.isEmpty ? null : _customerId,
        isTopup: true,
        orderId: _orderId,
        note: "Cashback Amount",
        paymentStatus: "success",
      ).toJson(),
    );
    if (_balance != null) t.update(_userRef, {'wallet_amount': totals[_userRef.path] = (totals[_userRef.path] ?? _balance!) + _amount});
    return const {};
  }
}

/// One order of the store's plan is used up - only once the order really is
/// accepted (a refused or abandoned accept used to cost one too).
class PlanOrderPart extends OrderMoneyPart {
  final String storeId;

  /// Told the orders left once the order is accepted.
  final void Function(String left) onCounted;

  PlanOrderPart(this.storeId, this.onCounted);

  @override
  String get step => 'Subscription';

  @override
  bool get onlyWithStatus => true;

  String? _left;

  DocumentReference<Map<String, dynamic>> get _ref => FireStoreUtils.fireStore.collection(CollectionName.vendors).doc(storeId);

  @override
  Future<void> read(Transaction t, Map<String, dynamic>? order) async {
    final int? left = int.tryParse('${(await t.get(_ref)).data()?['subscriptionTotalOrders'] ?? ''}'.trim());
    // -1 is unlimited; 0 stays 0 (another device took the last one).
    _left = left == null || left <= 0 ? null : (left - 1).toString();
  }

  @override
  Map<String, dynamic> write(Transaction t, Map<String, num> totals) {
    if (_left != null) t.update(_ref, {'subscriptionTotalOrders': _left});
    return const {};
  }

  @override
  void committed() {
    if (_left != null) onCounted(_left!);
  }
}

/// The refund of a prepaid order the store rejected or cancelled, by the
/// panels' rule ([CustomerRefund]): what the customer paid from the wallet,
/// else the order's bill; nothing for cash on delivery, and nothing when the
/// order is already refunded (by a panel, an older build or a second tap).
class RefundPart extends OrderMoneyPart {
  final String _orderId;
  final String _customerId;
  final double amount;

  RefundPart._(this._orderId, this._customerId, this.amount);

  @override
  String get step => 'Refund';

  static RefundPart? of(OrderModel order, Iterable<(String, Map<String, dynamic>)> rows) {
    final String orderId = order.id?.toString() ?? '';
    final String customerId = (order.author?.id ?? order.authorID ?? '').toString();
    if (orderId.isEmpty || customerId.isEmpty || !CustomerRefund.appliesTo(order.paymentMethod)) return null;
    if (CustomerRefund.alreadyRefunded(rows, customerId: customerId, orderId: orderId)) return null;
    final int decimals = RegionService.currencyForOrder(order.regionId)?.decimalDigits ?? 2;
    final double amount = CustomerRefund.amountFor(order: order, paidFromWallet: CustomerRefund.paidFromWallet(rows, customerId: customerId), decimals: decimals);
    return amount <= 0 ? null : RefundPart._(orderId, customerId, amount);
  }

  bool _refunded = false;
  Map<String, dynamic>? _customer;

  DocumentReference<Map<String, dynamic>> get _rowRef => FireStoreUtils.fireStore.collection(CollectionName.wallet).doc(CustomerRefund.rowId(_orderId));
  DocumentReference<Map<String, dynamic>> get _userRef => FireStoreUtils.fireStore.collection(CollectionName.users).doc(_customerId);

  @override
  Future<void> read(Transaction t, Map<String, dynamic>? order) async {
    final row = await t.get(_rowRef);
    _refunded = CustomerRefund.isRefundRow(row.id, row.data(), customerId: _customerId, orderId: _orderId);
    _customer = _refunded ? null : (await t.get(_userRef)).data();
    // A deleted account does not stop the order from being ended.
    problem = !_refunded && _customer == null ? StateError('customer $_customerId not found') : null;
  }

  @override
  Map<String, dynamic> write(Transaction t, Map<String, num> totals) {
    if (_customer == null) return const {};
    t.update(_userRef, {'wallet_amount': totals[_userRef.path] = CustomerRefund.newBalance(totals[_userRef.path] ?? _customer!['wallet_amount'], amount)});
    t.set(_rowRef, CustomerRefund.row(orderId: _orderId, customerId: _customerId, amount: amount, date: Timestamp.now()));
    return const {};
  }
}

/// Takes back exactly what an order credited the store — read from its own
/// `wallet` rows ([netCredit]), never recomputed — when it is rejected or
/// cancelled. The two rows (with ids fixed by the order) and the debit of the
/// store and of its owner (not the signed-in user, who may be an employee) go
/// together.
///
/// An order that was never credited (rejected before it was accepted, or
/// completed by a driver on a build that did not yet credit the store) has a
/// net credit of 0 and is **not** debited. Nor is one that was already
/// reversed, by this build or an older one (rows under random ids).
class CreditReversalPart extends OrderMoneyPart {
  final String _orderId;
  final String _ownerId;
  final String _storeId;
  final ({double orderAmount, double tax, double total}) _credited;

  CreditReversalPart._(this._orderId, this._ownerId, this._storeId, this._credited);

  static String amountRowId(String orderId) => 'vendorcreditreversal_$orderId';
  static String taxRowId(String orderId) => 'vendortaxreversal_$orderId';

  @override
  String get step => 'Store credit';

  static CreditReversalPart? of(OrderModel order, Iterable<(String, Map<String, dynamic>)> rows) {
    final String orderId = order.id?.toString() ?? '';
    if (orderId.isEmpty) return null;
    final credited = netCredit(rows.map((r) => r.$2));
    if (credited.total <= 0) return null;
    return CreditReversalPart._(orderId, (order.vendor?.author ?? FireStoreUtils.getCurrentUid()).toString(), (order.vendorID ?? order.vendor?.id ?? '').toString(), credited);
  }

  /// What an order has credited the store so far, net of earlier reversals,
  /// from its vendor rows in `wallet`: `payment_method` 'Wallet' is the order
  /// amount and 'tax' the tax, as both panels write them.
  static ({double orderAmount, double tax, double total}) netCredit(Iterable<Map<String, dynamic>> rows) {
    double orderAmount = 0;
    double tax = 0;
    for (final data in rows) {
      if (data['transactionUser'] != 'vendor') continue;
      final double amount = double.tryParse(data['amount']?.toString() ?? '') ?? 0;
      final double signed = data['isTopUp'] == true ? amount : -amount;
      if (data['payment_method'] == 'Wallet') {
        orderAmount += signed;
      } else if (data['payment_method'] == 'tax') {
        tax += signed;
      }
    }
    orderAmount = orderAmount < 0 ? 0 : orderAmount;
    tax = tax < 0 ? 0 : tax;
    return (orderAmount: orderAmount, tax: tax, total: orderAmount + tax);
  }

  VendorWallets? _wallets;
  num? _ownerTotal;

  DocumentReference<Map<String, dynamic>> _row(String id) => FireStoreUtils.fireStore.collection(CollectionName.wallet).doc(id);

  @override
  Future<void> read(Transaction t, Map<String, dynamic>? order) async {
    _ownerTotal = null;
    final done = await t.get(_row(amountRowId(_orderId)));
    _wallets = done.exists ? null : await VendorWallets.read(t, vendorId: _storeId, ownerId: _ownerId);
  }

  @override
  Map<String, dynamic> write(Transaction t, Map<String, num> totals) {
    final VendorWallets? wallets = _wallets;
    if (wallets == null) return const {};
    void row(String id, double amount, String method, String note) => t.set(
          _row(id),
          WalletTransactionModel(
            amount: amount,
            id: id,
            orderId: _orderId,
            userId: _ownerId,
            date: Timestamp.now(),
            isTopup: false,
            paymentMethod: method,
            paymentStatus: "success",
            note: note,
            transactionUser: "vendor",
          ).toJson(),
        );
    row(taxRowId(_orderId), _credited.tax, "tax", "Order tax refunded to customer");
    row(amountRowId(_orderId), _credited.orderAmount, "Wallet", "Order amount refunded to customer");
    _ownerTotal = wallets.move(t, -_credited.total, totals: totals);
    return const {};
  }

  @override
  void committed() => VendorWallets.keepCopy(_ownerId, _ownerTotal);
}

/// The cashback redemption of an order that ended is given back.
class RedeemReleasePart extends OrderMoneyPart {
  final List<DocumentReference<Map<String, dynamic>>> _refs;

  RedeemReleasePart._(this._refs);

  @override
  String get step => 'Cashback';

  static Future<RedeemReleasePart?> of(OrderModel order) async {
    if (order.cashback?.id == null || order.cashback?.cashbackValue == null) return null;
    final rows = await FireStoreUtils.fireStore
        .collection(CollectionName.cashbackRedeem)
        .where('orderId', isEqualTo: order.id)
        .where('cashbackId', isEqualTo: order.cashback?.id)
        .get(const GetOptions(source: Source.server));
    return rows.docs.isEmpty ? null : RedeemReleasePart._([for (final d in rows.docs) d.reference]);
  }

  @override
  Future<void> read(Transaction t, Map<String, dynamic>? order) async {}

  @override
  Map<String, dynamic> write(Transaction t, Map<String, num> totals) {
    for (final ref in _refs) {
      t.delete(ref);
    }
    return const {};
  }
}

/// The money parts of one change of status, made ready before it is sent:
/// the queries a transaction cannot make.
class OrderMoney {
  final List<OrderMoneyPart> parts = [];

  /// What could not be made ready: the status goes ahead without it.
  final List<String> failed = [];

  static const Duration readLimit = Duration(seconds: 10);

  /// Nothing is sent when the connection is lost while getting ready.
  Future<void> add(String step, FutureOr<OrderMoneyPart?> Function() make) async {
    try {
      final part = await Future<OrderMoneyPart?>.sync(make).timeout(readLimit);
      if (part != null) parts.add(part);
    } catch (e) {
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) throw const OfflineException();
      log("$step not ready: $e");
      failed.add(step);
    }
  }

  /// The order's `wallet` rows, from the server.
  static Future<List<(String, Map<String, dynamic>)>> rowsOf(String? orderId) async {
    final snapshot = await FireStoreUtils.fireStore.collection(CollectionName.wallet).where('order_id', isEqualTo: orderId).get(const GetOptions(source: Source.server));
    return [for (final doc in snapshot.docs) (doc.id, doc.data())];
  }

  /// Accept / assign / ship: the store's credit, and an order of its plan.
  static Future<OrderMoney> accepting(OrderModel order, {PlanOrderPart? planOrder}) async {
    final money = OrderMoney();
    await money.add('Store credit', () async => StoreCreditPart.of(order, await rowsOf(order.id)));
    if (planOrder != null) money.parts.add(planOrder);
    return money;
  }

  /// Complete: the cashback and the store's credit.
  static Future<OrderMoney> completing(OrderModel order) async {
    final money = OrderMoney();
    await money.add('Cashback', () => CashbackPart.of(order));
    await money.add('Store credit', () async => StoreCreditPart.of(order, await rowsOf(order.id)));
    return money;
  }

  /// Reject / cancel: the cashback redemption, the customer's refund and the
  /// store's credit.
  static Future<OrderMoney> ending(OrderModel order) async {
    final money = OrderMoney();
    await money.add('Cashback', () => RedeemReleasePart.of(order));
    // Both, when the rows cannot be read: neither is done without them.
    List<(String, Map<String, dynamic>)>? rows;
    await money.add('Refund', () async => RefundPart.of(order, rows = await rowsOf(order.id)));
    await money.add('Store credit', () async => CreditReversalPart.of(order, rows ?? await rowsOf(order.id)));
    return money;
  }

  /// One part on its own (its status is written already). Safe to repeat.
  static Future<void> settle(OrderMoneyPart part, String orderId) async {
    final db = FireStoreUtils.fireStore;
    final ref = db.collection(CollectionName.vendorOrders).doc(orderId);
    await db
        .runTransaction<void>((t) async {
          final order = (await t.get(ref)).data();
          await part.read(t, order);
          final fields = part.write(t, {});
          if (order != null && fields.isNotEmpty) t.update(ref, fields);
        })
        .timeout(const Duration(seconds: 15));
    part.committed();
    if (part.problem != null) throw part.problem!;
  }
}

class _NotAllowed implements Exception {
  final Map<String, dynamic>? stored;

  const _NotAllowed(this.stored);
}

/// The store's Accept / Assign / Ship / Reject / Cancel / Complete.
abstract final class StoreOrderTransaction {
  /// Updates only [fields] of the order [orderId], in a transaction that
  /// re-reads it first and goes ahead only when [allowed] accepts the stored
  /// order ([StoreOrderWrite] rules): the dispatch Cloud Function and drivers
  /// write the same order (status, driverID / driverId), and a whole-order
  /// write from a stale card put their changes back.
  ///
  /// The [money] that goes with it is in the same transaction. Only when the
  /// server refuses that money is the status written without it, and each
  /// part then tried on its own ([OrderWriteOutcome.failedSteps]).
  ///
  /// [proof]: the field of the order that proves it went through. [onLate]:
  /// what follows a success that is only known later. Never throws.
  static Future<OrderWriteOutcome> run(
    String? orderId, {
    required String action,
    required bool Function(Map<String, dynamic>? stored) allowed,
    required Map<String, dynamic> fields,
    required ({String field, List<String> values}) proof,
    Future<OrderMoney> Function()? money,
    FutureOr<void> Function(OrderWriteOutcome outcome)? onLate,
  }) async {
    final String id = (orderId ?? '').trim();
    if (id.isEmpty || fields.isEmpty) return OrderWriteOutcome.failure();
    final DocumentReference<Map<String, dynamic>> ref = FireStoreUtils.fireStore.collection(CollectionName.vendorOrders).doc(id);
    final GuardCheck check = GuardCheck('${CollectionName.vendorOrders}/$id', field: proof.field, values: proof.values);
    OrderMoney ready = OrderMoney();
    // The order as it was just before the write.
    Map<String, dynamic> before = const {};
    // The money was in the transaction; a status found written earlier may
    // have been written without it.
    bool together = true;
    bool earlier = false;

    Future<Map<String, dynamic>> send(List<OrderMoneyPart> parts) => FireStoreUtils.fireStore.runTransaction<Map<String, dynamic>>((t) async {
          final snapshot = await t.get(ref);
          final Map<String, dynamic>? stored = snapshot.exists ? snapshot.data() : null;
          if (stored == null || !allowed(stored)) {
            // This very write, made by a try whose answer was lost.
            if (stored != null && before.isNotEmpty && check.passes(stored)) {
              earlier = true;
              return before;
            }
            throw _NotAllowed(stored);
          }
          before = stored;
          for (final part in parts) {
            await part.read(t, stored);
          }
          final Map<String, dynamic> more = {};
          final Map<String, num> totals = {};
          for (final part in parts) {
            more.addAll(part.write(t, totals));
          }
          t.update(ref, {...fields, ...more});
          return stored;
        });

    Future<OrderWriteOutcome> finish(Map<String, dynamic> stored) async {
      final List<String> failed = [...ready.failed];
      for (final part in ready.parts) {
        if (together && !earlier) {
          part.committed();
          if (part.problem != null) failed.add(part.step);
        } else if (!earlier || !part.onlyWithStatus) {
          try {
            await OrderMoney.settle(part, id);
          } catch (e) {
            log("${part.step} of order $id: $e");
            failed.add(part.step);
          }
        }
      }
      return OrderWriteOutcome.written(stored, failedSteps: [for (final s in failed.toSet()) s.tr]);
    }

    try {
      if (money != null) {
        await TransactionGuard.requireOnline();
        ready = await money();
      }
      final Map<String, dynamic> stored = await TransactionGuard.run<Map<String, dynamic>>(
        () async {
          try {
            return await send(ready.parts);
          } on FirebaseException catch (e) {
            if (ready.parts.isEmpty || !const {'permission-denied', 'invalid-argument', 'not-found'}.contains(e.code)) rethrow;
            log("order $id: $action refused with its money, sent without: $e");
            together = false;
            return send(const []);
          }
        },
        scope: 'order:$id:$action',
        id: id,
        label: 'Order',
        checks: [check],
        precheck: money == null,
        readBack: () async {
          earlier = true;
          if (before.isNotEmpty) return before;
          try {
            return (await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit)).data() ?? const {};
          } catch (_) {
            return const {};
          }
        },
        onLate: () async {
          final outcome = await finish(before);
          await onLate?.call(outcome);
        },
      );
      return await finish(stored);
    } on _NotAllowed catch (e) {
      return OrderWriteOutcome.refused(e.stored);
    } catch (e, s) {
      log("order $id: $action failed: $e", stackTrace: s);
      return OrderWriteOutcome.failure(e);
    }
  }
}
