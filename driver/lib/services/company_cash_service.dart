import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/send_notification.dart';
import 'package:driver/models/company_cash_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/carrier_dispatch_service.dart';
import 'package:driver/services/company_cash_push.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';

/// Service managing company driver cash collections, settlements, and auditable balances.
/// Enforces:
/// 1. Outstanding Cash = Total Confirmed Cash Collections - Total Confirmed Cash Settlements
/// 2. Atomic Firestore transactions for settlements and prevents duplicates
/// 3. Owner-only authorization for settlement confirmation & adjustments
/// 4. Push notifications across driver and company owner, text only from the
///    `dynamic_notification` templates in [CompanyCashPush]
class CompanyCashService {
  static CollectionReference<Map<String, dynamic>> get _collection =>
      FireStoreUtils.fireStore.collection(CollectionName.companyCashLedger);

  /// Records a confirmed COD collection when a company driver completes a COD order.
  /// Idempotent: refuses duplicate collection records for the same orderId
  /// (a fixed row id; rows of older versions of the app, under a random id,
  /// are looked for first). Throws when there was no answer: the parcel's
  /// completion then stays owed and is finished later (spec F27).
  static Future<bool> recordCodCollection({
    required ParcelOrderModel order,
    required UserModel driver,
    required double amount,
  }) async {
    final String? orderId = order.id;
    final String? ownerId = driver.ownerId;
    if (orderId == null || orderId.isEmpty || ownerId == null || ownerId.isEmpty || amount <= 0) {
      return false;
    }

    try {
      // Check for existing collection record for this order
      final existing = await _collection
          // Their own records only: the rules let a driver list no others.
          .where('driverId', isEqualTo: driver.id ?? FireStoreUtils.getCurrentUid())
          .where('orderId', isEqualTo: orderId)
          .where('type', isEqualTo: CompanyCashTransactionType.collection)
          .limit(1)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 10));

      if (existing.docs.isNotEmpty) {
        debugPrint('CompanyCashService: Collection already recorded for order $orderId');
        return true;
      }

      final String txId = 'collection_$orderId';
      final tx = CompanyCashTransactionModel(
        id: txId,
        ownerId: ownerId,
        driverId: driver.id ?? FireStoreUtils.getCurrentUid(),
        driverName: driver.fullName(),
        orderId: orderId,
        orderType: 'parcel',
        type: CompanyCashTransactionType.collection,
        amount: amount,
        paymentMethod: order.paymentMethod ?? 'cod',
        status: CompanyCashTransactionStatus.confirmed,
        createdAt: Timestamp.now(),
        confirmedAt: Timestamp.now(),
        notes: 'Cash collected on delivery for order #$orderId',
      );

      await _create(txId, tx);

      // Notify the Company Owner (template, amount in the order's currency).
      unawaited(TransactionGuard.after(() => _notifyCollected(order, driver, ownerId, amount)));
      return true;
    } catch (e) {
      debugPrint('CompanyCashService.recordCodCollection error: $e');
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) rethrow;
      return false;
    }
  }

  static Future<void> _notifyCollected(ParcelOrderModel order, UserModel driver, String ownerId, double amount) async {
    final String orderId = order.id!;
    final UserModel? owner = await FireStoreUtils.getUserProfile(ownerId);
    await _push(
      CompanyCashPush.collected,
      recipient: owner,
      payload: {
        'type': 'company_cash_collection',
        'orderId': orderId,
        'driverId': driver.id ?? '',
        'amount': amount.toString(),
      },
      placeholders: CompanyCashPush.values(
        amount: Constant.amountShow(amount: amount.toString(), currency: RegionService.currencyForRecord(order.regionId)),
        driverName: driver.fullName(),
        companyName: await CarrierDispatchService.companyNameFor(owner),
        orderId: orderId,
      ),
    );
  }

  /// Creates a ledger record in a transaction (it needs the server), under the
  /// id its attempt keeps. The record is not read first: the rules may refuse
  /// to read one that does not exist.
  static Future<void> _create(String id, CompanyCashTransactionModel record) =>
      FireStoreUtils.fireStore.runTransaction<void>((transaction) async => transaction.set(_collection.doc(id), record.toJson()));

  static GuardCheck _check(String id, {String? status}) => status == null
      ? GuardCheck('${CollectionName.companyCashLedger}/$id')
      : GuardCheck('${CollectionName.companyCashLedger}/$id', field: 'status', values: [status]);

  static const String _label = 'Settlement';

  /// Submits a settlement request from the driver to the owner.
  /// Status is initially `pending`. Once per request ([TransactionGuard],
  /// which throws as documented); false when it cannot be made.
  static Future<bool> submitSettlementRequest({
    required String ownerId,
    required double amount,
    String? notes,
  }) async {
    final user = Constant.userModel;
    if (user == null || amount <= 0 || ownerId.isEmpty) return false;

    final String scope = 'settlement:$ownerId:$amount';
    final String txId = AttemptIds.of(scope, Constant.getUuid);
    final tx = CompanyCashTransactionModel(
      id: txId,
      ownerId: ownerId,
      driverId: user.id ?? FireStoreUtils.getCurrentUid(),
      driverName: user.fullName(),
      type: CompanyCashTransactionType.settlement,
      amount: amount,
      status: CompanyCashTransactionStatus.pending,
      createdAt: Timestamp.now(),
      notes: notes ?? 'Cash settlement handed over by driver',
    );

    // Notify Company Owner (template).
    Future<void> notify() async {
      final UserModel? owner = await FireStoreUtils.getUserProfile(ownerId);
      await _push(
        CompanyCashPush.settlementSubmitted,
        recipient: owner,
        payload: {
          'type': 'company_settlement_submitted',
          'settlementId': txId,
          'driverId': user.id ?? '',
          'amount': amount.toString(),
        },
        placeholders: CompanyCashPush.values(
          amount: _money(amount, user),
          driverName: user.fullName(),
          companyName: await CarrierDispatchService.companyNameFor(owner),
          reference: txId,
        ),
      );
    }

    await TransactionGuard.run<void>(() => _create(txId, tx),
        scope: scope, id: txId, label: _label, checks: [_check(txId)], readBack: () {}, onLate: notify);
    unawaited(TransactionGuard.after(notify));
    return true;
  }

  /// Owner-only: Confirms receipt of cash settlement in an atomic Firestore transaction.
  static Future<bool> confirmSettlement({
    required String transactionId,
  }) async {
    final ownerUid = TransactionGuard.uid();
    String? driverId;
    String? driverName;
    double amount = 0.0;

    // Notify Driver (template).
    Future<void> notify() async {
      if (driverId == null || driverId!.isEmpty) return;
      final UserModel? driver = await FireStoreUtils.getUserProfile(driverId!);
      await _push(
        CompanyCashPush.settlementConfirmed,
        recipient: driver,
        payload: {
          'type': 'company_settlement_confirmed',
          'settlementId': transactionId,
        },
        placeholders: CompanyCashPush.values(
          amount: _money(amount, driver),
          driverName: driverName ?? driver?.fullName(),
          companyName: await _myCompanyName(),
          reference: transactionId,
        ),
      );
    }

    await TransactionGuard.run<void>(
      () => FireStoreUtils.fireStore.runTransaction<void>((transaction) async {
        final ref = _collection.doc(transactionId);
        final snap = await transaction.get(ref);
        if (!snap.exists || snap.data() == null) {
          throw 'Settlement transaction not found';
        }
        final data = snap.data()!;
        if (data['ownerId'] != ownerUid) {
          throw 'Unauthorized: Only the company owner can confirm settlements';
        }
        if (data['status'] == CompanyCashTransactionStatus.confirmed) {
          return; // Already confirmed
        }
        if (data['status'] == CompanyCashTransactionStatus.rejected) {
          throw _alreadyAnswered;
        }

        driverId = data['driverId']?.toString();
        driverName = data['driverName']?.toString();
        amount = (data['amount'] as num?)?.toDouble() ?? 0.0;

        transaction.update(ref, {
          'status': CompanyCashTransactionStatus.confirmed,
          'confirmedAt': Timestamp.now(),
          'verifiedBy': ownerUid,
        });
      }),
      scope: 'settlement:confirm:$transactionId',
      id: transactionId,
      label: _label,
      checks: [_check(transactionId, status: CompanyCashTransactionStatus.confirmed)],
      readBack: () {},
      onLate: notify,
    );
    unawaited(TransactionGuard.after(notify));
    return true;
  }

  static const String _alreadyAnswered = 'This settlement was already confirmed or rejected.';

  /// Owner-only: Rejects a cash settlement with a mandatory rejection reason.
  /// Only one still pending: it could overwrite a confirmed one.
  static Future<bool> rejectSettlement({
    required String transactionId,
    required String reason,
  }) async {
    final ownerUid = TransactionGuard.uid();
    Map<String, dynamic>? rejected;

    // Notify Driver (template).
    Future<void> notify() async {
      final String? driverId = rejected?['driverId']?.toString();
      final double amount = (rejected?['amount'] as num?)?.toDouble() ?? 0.0;
      if (driverId == null || driverId.isEmpty) return;
      final UserModel? driver = await FireStoreUtils.getUserProfile(driverId);
      await _push(
        CompanyCashPush.settlementRejected,
        recipient: driver,
        payload: {
          'type': 'company_settlement_rejected',
          'settlementId': transactionId,
        },
        placeholders: CompanyCashPush.values(
          amount: _money(amount, driver),
          driverName: rejected?['driverName']?.toString() ?? driver?.fullName(),
          companyName: await _myCompanyName(),
          reference: transactionId,
          reason: reason,
        ),
      );
    }

    await TransactionGuard.run<void>(
      () => FireStoreUtils.fireStore.runTransaction<void>((transaction) async {
        final ref = _collection.doc(transactionId);
        final data = (await transaction.get(ref)).data();
        if (data == null) throw 'Settlement transaction not found';
        if (data['ownerId'] != ownerUid) {
          throw 'Unauthorized: Only the company owner can reject settlements';
        }
        if (data['status'] == CompanyCashTransactionStatus.rejected) {
          return; // Already rejected
        }
        if (data['status'] == CompanyCashTransactionStatus.confirmed) {
          throw _alreadyAnswered;
        }
        rejected = data;
        transaction.update(ref, {
          'status': CompanyCashTransactionStatus.rejected,
          'confirmedAt': Timestamp.now(),
          'verifiedBy': ownerUid,
          'rejectionReason': reason,
        });
      }),
      scope: 'settlement:reject:$transactionId',
      id: transactionId,
      label: _label,
      checks: [_check(transactionId, status: CompanyCashTransactionStatus.rejected)],
      readBack: () {},
      onLate: notify,
    );
    unawaited(TransactionGuard.after(notify));
    return true;
  }

  /// Owner-only: Records an auditable balance adjustment, once per adjustment.
  static Future<bool> recordOwnerAdjustment({
    required String driverId,
    required String driverName,
    required double amount,
    required String reason,
    required bool isCredit,
  }) async {
    final ownerUid = TransactionGuard.uid();
    final String scope = 'adjustment:$driverId:$amount:$isCredit:$reason';
    final String txId = AttemptIds.of(scope, Constant.getUuid);
    final tx = CompanyCashTransactionModel(
      id: txId,
      ownerId: ownerUid,
      driverId: driverId,
      driverName: driverName,
      type: CompanyCashTransactionType.adjustment,
      amount: amount,
      isCredit: isCredit,
      status: CompanyCashTransactionStatus.confirmed,
      createdAt: Timestamp.now(),
      confirmedAt: Timestamp.now(),
      verifiedBy: ownerUid,
      notes: reason,
    );

    // Notify Driver (template).
    Future<void> notify() async {
      final UserModel? driver = await FireStoreUtils.getUserProfile(driverId);
      await _push(
        CompanyCashPush.adjustment,
        recipient: driver,
        payload: {
          'type': 'company_cash_adjustment',
          'adjustmentId': txId,
        },
        placeholders: CompanyCashPush.values(
          amount: _money(amount, driver),
          driverName: driverName,
          companyName: await _myCompanyName(),
          reference: txId,
          reason: reason,
          isCredit: isCredit,
        ),
      );
    }

    await TransactionGuard.run<void>(() => _create(txId, tx),
        scope: scope, id: txId, label: _label, checks: [_check(txId)], readBack: () {}, onLate: notify);
    unawaited(TransactionGuard.after(notify));
    return true;
  }

  /// The templated company cash push [template] (`CompanyCashPush`) to
  /// [recipient] (its live token), on the driver app's general channel, with
  /// [placeholders] filled in. No template, or no token: no push (logged by
  /// `SendNotification`). Never throws: the ledger write already happened.
  static Future<void> _push(String template, {required UserModel? recipient, required Map<String, dynamic> payload, required Map<String, String> placeholders}) async {
    try {
      await SendNotification.sendFcmMessage(template, (recipient?.fcmToken ?? '').trim(), payload, recipient: PushRecipient.driver, placeholders: placeholders);
    } catch (e) {
      debugPrint('CompanyCashService push $template failed: $e');
    }
  }

  /// [amount] formatted in [driver]'s region currency (the ledger has no
  /// currency of its own; a company's drivers work in its region), else the
  /// app's live currency.
  static String _money(double amount, UserModel? driver) => Constant.amountShow(amount: amount.toString(), currency: RegionService.currencyForRecord(driver?.regionId));

  /// `{companyName}` for pushes the signed-in owner sends.
  static Future<String> _myCompanyName() => CarrierDispatchService.companyNameFor(Constant.userModel);

  /// Stream of transactions for a specific driver, newest first.
  ///
  /// One equality filter and the order applied on the device: an
  /// `orderBy('createdAt')` next to the filter needs a composite index that
  /// `company_cash_ledger` (a new collection) does not have, and the query
  /// then failed - the settlement screens showed only an error.
  static Stream<List<CompanyCashTransactionModel>> streamDriverTransactions(String driverId) {
    return _collection
        .where('driverId', isEqualTo: driverId)
        .snapshots()
        .map((snap) => CompanyCashTransactionModel.newestFirst(snap.docs.map((d) => CompanyCashTransactionModel.fromJson(d.data()))));
  }

  /// Stream of transactions for a company owner across all drivers, newest
  /// first (sorted on the device, see [streamDriverTransactions]).
  static Stream<List<CompanyCashTransactionModel>> streamOwnerTransactions(String ownerId) {
    return _collection
        .where('ownerId', isEqualTo: ownerId)
        .snapshots()
        .map((snap) => CompanyCashTransactionModel.newestFirst(snap.docs.map((d) => CompanyCashTransactionModel.fromJson(d.data()))));
  }
}
