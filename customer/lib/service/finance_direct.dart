import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// The writes of paying the platform (.claude/FINANCE-DIRECT-FIRESTORE.md
/// section 2.3), as data: unit tested in test/finance_direct_test.dart.
///
/// Money paid OUT of Spideli (card load, card fee, fund subscription,
/// insurance premium) is posted from the user's wallet to `platform_{CUR}`
/// at once; the admin then completes the request (loads the card, executes
/// the order, activates the policy) or posts a `reversal` back to the wallet.
///
/// A gateway payment cannot be posted `platform -> platform`: it lands in
/// the user's wallet first ([gatewayDeposit], the deposit of section 3.2 with
/// its `payment_receipts`), then pays from the wallet like a wallet payment.
/// If the second step fails, the money is safe and visible in the wallet.
abstract final class FinancePay {
  /// The deposit of a gateway payment of [amount] into the user's wallet:
  /// `wallet_operations/{receiptId}` (one per gateway payment), the receipt
  /// and the posting `platform -> wallet` (`deposit`, funding gateway).
  /// [purposeKind] / [purposeId] name the request it pays.
  static List<FinanceWrite> gatewayDeposit({
    required String uid,
    required String currency,
    required String walletId,
    required bool walletExists,
    required int amount,
    required FinanceFunding funding,
    required String purposeKind,
    required String purposeId,
    String? txId,
    String? reference,
  }) {
    final String id = funding.receiptId!;
    final posting = FinanceLedger.plan(
      type: 'deposit',
      currency: currency,
      from: FinanceLedger.platformId(currency),
      to: walletId,
      amount: amount,
      newAccounts: walletExists ? const {} : {walletId: FinanceLedger.walletFields(uid, currency)},
      userIds: [uid],
      sourceKind: 'wallet_operations',
      sourceId: id,
      createdBy: uid,
      funding: funding,
      description: 'Deposit',
      txId: txId,
      reference: reference,
    );
    return [
      FinanceWrite('wallet_operations/$id', 'create', {
        'id': id,
        'userId': uid,
        'type': 'deposit',
        'status': 'completed',
        'amount': amount,
        // The same shape as a deposit made from the Wallet tab.
        'fee': 0,
        'total': amount,
        'accountId': walletId,
        'currency': currency,
        'gateway': funding.toMap(),
        'txId': posting.txId,
        'reference': posting.reference,
        'purpose': {'kind': purposeKind, 'id': purposeId},
        'createdAt': FieldValue.serverTimestamp(),
        'completedAt': FieldValue.serverTimestamp(),
      }),
      ...posting.writes,
    ];
  }

  /// The posting of [amount] from the user's wallet [walletId] to the
  /// platform, for the request [sourceKind]/[sourceId]. A fee is part of
  /// [amount] (the platform receives it all; the request records the split).
  static FinancePosting toPlatform({
    required String type,
    required String uid,
    required String currency,
    required String walletId,
    required int amount,
    required String sourceKind,
    required String sourceId,
    String description = '',
    String? txId,
    String? reference,
  }) =>
      FinanceLedger.plan(
        type: type,
        currency: currency,
        from: walletId,
        to: FinanceLedger.platformId(currency),
        amount: amount,
        userIds: [uid],
        sourceKind: sourceKind,
        sourceId: sourceId,
        createdBy: uid,
        description: description,
        txId: txId,
        reference: reference,
      );
}

/// Direct Firestore writes of Spideli Finance: one batch per step, checked
/// by the security rules. Requests have deterministic ids
/// (`FinanceRequestKeys`), are created once (create-only), and a retry reads
/// them back first: an existing request is a request already made.
abstract final class FinanceDirect {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;

  /// Tests: the database instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;

  /// A lost connection (offline, timed out) as the finance `network` error.
  static Object _connection(Object e) {
    if (e is OfflineException) return e;
    return TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed ? const FinanceException('network') : e;
  }

  /// A refusal of the security rules, as the finance error the screens show.
  static Object _mapped(Object e) => e is FirebaseException && e.code == 'permission-denied' ? const FinanceException('permission_denied') : e;

  /// Commits [writes] all or nothing, online only ([FinanceLedger.commit]):
  /// offline, the step fails with a connection error instead of waiting
  /// forever or being sent later without the customer knowing.
  static Future<void> commit(Iterable<FinanceWrite> writes) async {
    try {
      await FinanceLedger.commit(writes, db: _db);
    } catch (e) {
      throw _connection(_mapped(e));
    }
  }

  /// The document at [path], or null when it does not exist.
  static Future<Map<String, dynamic>?> get(String path) async {
    try {
      return (await _db.doc(path).get().timeout(FinanceLedger.readLimit)).data();
    } catch (e) {
      throw _connection(_mapped(e));
    }
  }

  /// The request at [path] when it was already made, else null. Request ids
  /// are random per user: a read the rules refuse can only be a request
  /// that does not exist yet.
  static Future<Map<String, dynamic>?> existing(String path) async {
    try {
      return (await _db.doc(path).get().timeout(FinanceLedger.readLimit)).data();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  /// The user's wallet in [currency] when it holds at least [amount]
  /// (checked here so the user hears why; the rules refuse it anyway).
  static Future<String> walletWith(String uid, String currency, int amount) async {
    final ({String id, bool exists, int balance}) w;
    try {
      w = await FinanceLedger.wallet(uid, currency, db: _db);
    } catch (e) {
      throw _connection(_mapped(e));
    }
    if (!w.exists || w.balance < amount) throw const FinanceException('insufficient_funds');
    return w.id;
  }

  /// Pays [amount] to the platform for the request [sourceKind]/[sourceId]
  /// and writes the request with it, in one batch built by [writes] from the
  /// posting. A gateway payment is deposited into the wallet first (once per
  /// gateway payment). When [existing] finds the request already made (a
  /// retry after a lost answer), nothing more is written. The request, its
  /// posting and the deposit carry [regionId] (the region the request is
  /// made in). [txId]: the posting's id, the same on every try of the
  /// request. Returns the reply of the payment sheet: `{status: succeeded, reference}`.
  static Future<Map<String, dynamic>> payPlatform({
    required FinanceFunding funding,
    required String type,
    required String currency,
    required int amount,
    required String sourceKind,
    required String sourceId,
    required String description,
    required Future<Map<String, dynamic>?> Function() existing,
    required List<FinanceWrite> Function(FinancePosting posting) writes,
    required String regionId,
    int? postingAmount,
    String? txId,
    Future<void> Function()? gate,
  }) async {
    final String uid = FinanceService.uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    if (amount <= 0) throw const FinanceException('amount_out_of_range');
    if (funding.isGateway) await _deposit(uid, funding, currency, amount, sourceKind, sourceId, regionId);
    final done = await existing();
    if (done != null) return {'status': 'succeeded', 'reference': done['reference'] ?? ''};
    // F36: a NEW request of a service switched off is refused here: after a
    // gateway payment already taken went to the wallet (never lost), before
    // anything is paid from it.
    if (gate != null) await gate();
    // The wallet (or the pocket chosen, F17) must hold [amount]; this
    // posting moves [postingAmount] of it (F8: a commission then goes as its
    // own posting, see [settleOnce]).
    final source = await sourceWith(uid, funding, currency, amount);
    final posting = FinancePay.toPlatform(
      type: type,
      uid: uid,
      currency: currency,
      walletId: source.id,
      amount: postingAmount ?? amount,
      sourceKind: sourceKind,
      sourceId: sourceId,
      description: description,
      txId: txId,
    );
    try {
      await commit(FinanceRegion.stamp(withFundingSource(writes(posting), '$sourceKind/$sourceId', source.fundingSource), regionId));
    } catch (_) {
      // Made by an earlier try that reached the server (or by this one, its
      // answer lost): that request is the result.
      final made = await existing().catchError((Object _) => null);
      if (made == null) rethrow;
      return {'status': 'succeeded', 'reference': made['reference'] ?? posting.reference};
    }
    return {'status': 'succeeded', 'reference': posting.reference};
  }

  /// The account a payment of [amount] comes out of: the wallet, or (F17)
  /// the pocket [funding] names, with what the request records about it.
  static Future<({String id, Map<String, dynamic>? fundingSource})> sourceWith(String uid, FinanceFunding funding, String currency, int amount) async {
    if (!funding.isPocket) return (id: await walletWith(uid, currency, amount), fundingSource: null);
    final s = await FinancePaymentService.requireSource(funding, currency, amount);
    return (id: s.id, fundingSource: s.fundingSource);
  }

  /// [writes] with [fundingSource] (F17: the pocket that pays) on the request
  /// at [path], the one write that creates or pays it. Unchanged without one.
  static List<FinanceWrite> withFundingSource(List<FinanceWrite> writes, String path, Map<String, dynamic>? fundingSource) => fundingSource == null
      ? writes
      : [
          for (final w in writes)
            w.path == path && (w.op == 'create' || w.op == 'update') ? FinanceWrite(w.path, w.op, {...w.data, 'fundingSource': fundingSource}) : w,
        ];

  /// A second posting of a request, made once (F8: an investment's commission,
  /// an insurance premium's insurer share): one batch can post to an account
  /// only once, so it follows the request's own posting in a transaction of
  /// its own. The request at [path] is read in it; when its [txField] is set
  /// (posted already) or [plan] returns nothing, nothing is written. [plan]
  /// also writes [txField] on the request. Returns whether it posted.
  static Future<bool> settleOnce(String path, String txField, List<FinanceWrite>? Function(Map<String, dynamic> record) plan, {String? regionId}) async {
    try {
      return await FinanceLedger.transaction<bool>((t) async {
        final record = (await t.get(_db.doc(path))).data();
        if (record == null || (record[txField] ?? '').toString().isNotEmpty) return false;
        final writes = plan(record);
        if (writes == null || writes.isEmpty) return false;
        FinanceLedger.applyTx(t, regionId == null ? writes : FinanceRegion.stamp(writes, regionId), db: _db);
        return true;
      }, db: _db, maxAttempts: 1);
    } catch (e) {
      throw _connection(_mapped(e));
    }
  }

  /// Whether the account [id] exists: a missing one reads as missing; one
  /// the rules do not let this user read is refused, so it exists.
  static Future<bool> accountExists(String id) async {
    try {
      return await FinanceLedger.exists(id, db: _db);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return true;
      throw _connection(e);
    }
  }

  /// The gateway payment [funding] of [amount] into the user's wallet, once:
  /// `wallet_operations/{receiptId}` already there = deposited.
  static Future<void> _deposit(String uid, FinanceFunding funding, String currency, int amount, String purposeKind, String purposeId, String regionId) async {
    final String? id = funding.receiptId;
    if (id == null) throw const FinanceException('provider_unavailable');
    if (await existing('wallet_operations/$id') != null) return;
    final ({String id, bool exists, int balance}) w;
    try {
      w = await FinanceLedger.wallet(uid, currency, db: _db);
    } catch (e) {
      throw _connection(_mapped(e));
    }
    await commit(FinanceRegion.stamp(
        FinancePay.gatewayDeposit(
          uid: uid,
          currency: currency,
          walletId: w.id,
          walletExists: w.exists,
          amount: amount,
          funding: funding,
          purposeKind: purposeKind,
          purposeId: purposeId,
        ),
        regionId));
  }
}
