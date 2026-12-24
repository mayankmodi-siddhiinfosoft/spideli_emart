import 'dart:async';
import 'dart:developer' show log;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:customer/utils/transaction_guard.dart';

/// A conversion refused because the rate read again just before writing is
/// not the one the customer confirmed (F67 §3.6, 23 Dec 2026): nothing was
/// written; [conversion] and [rate] are the new figures to confirm. Its
/// reason stays `state_changed`.
class WalletRateChanged extends FinanceException {
  final WalletConversion conversion;
  final ({double rate, DateTime observedAt, String source, String id}) rate;

  const WalletRateChanged(this.conversion, this.rate) : super('state_changed');
}

/// The Spideli Finance wallet's own operations, written directly to
/// Firestore (.claude/FINANCE-DIRECT-FIRESTORE.md section 3.2): deposit
/// (gateway -> wallet, completed at once), withdrawal (wallet -> platform,
/// pending until the admin pays it out), conversion (two postings in one
/// batch). A deposit's id is its gateway payment's receipt id, any other
/// operation's the request key of its intent: a retried batch can never
/// post twice, and a retry first reads the operation back.
abstract final class FinanceWalletService {
  static FirebaseFirestore get _db => FinancePaymentService.db;
  static String get _uid => FinanceService.uid;

  static DateTime? _date(dynamic v) => v is Timestamp ? v.toDate() : null;

  /// An `observedAt` as the conversion reads it (a Timestamp, else null),
  /// for the Convert screen's rates ([WalletRules.latestRate]).
  static DateTime? toDate(dynamic v) => _date(v);

  /// The wallet settings of the customer's Finance region
  /// (`finance_settings/{regionId}_wallet`), or null when the admin has not
  /// set them up there.
  static Future<WalletConfig?> config() async => WalletConfig.parse(await FinanceRegion.settings(FinanceModules.wallet));

  static Stream<Map<String, dynamic>?> operation(String id) =>
      _db.collection('wallet_operations').doc(id).snapshots().map((s) => s.data() == null ? null : {...s.data()!, 'id': s.id});

  /// The user's operations still in progress (withdrawals waiting for the payout), newest first.
  static Stream<List<Map<String, dynamic>>> pendingOperations() => _db
      .collection('wallet_operations')
      .where('userId', isEqualTo: _uid)
      .where('status', isEqualTo: 'pending')
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList()
        ..sort((a, b) => (_date(b['createdAt']) ?? DateTime(9999)).compareTo(_date(a['createdAt']) ?? DateTime(9999))));

  static String _referenceOf(List<FinanceWrite> writes, String path) => writes.firstWhere((w) => w.path == path).data['reference']?.toString() ?? '';

  /// Deposits a gateway payment ([funding], [amount] charged) into the
  /// user's [currency] wallet, once per gateway payment: the operation's id
  /// is the payment's receipt id, so a retry finds it done. [purposeKind] /
  /// [purposeId] name the request the money then pays (a transfer, a bill),
  /// [regionId] its region (default: the customer's Finance region).
  /// Returns the operation.
  static Future<Map<String, dynamic>> depositGateway({
    required FinanceFunding funding,
    required String currency,
    required int amount,
    String? purposeKind,
    String? purposeId,
    String? regionId,
  }) async {
    if (funding.isWallet || funding.receiptId == null) throw const FinanceException('gateway_unavailable');
    if (amount <= 0) throw const FinanceException('amount_out_of_range');
    final String path = 'wallet_operations/${WalletRules.depositId(funding)}';
    final already = await _existing(path);
    if (already != null) return already;
    final String region = regionId ?? await FinanceRegion.require();
    final ({String id, bool exists, int balance}) wallet;
    try {
      wallet = await FinanceLedger.wallet(_uid, currency, db: _db);
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    final writes = FinanceRegion.stamp(
        WalletRules.depositWrites(
          uid: _uid,
          currency: currency,
          amount: amount,
          funding: funding,
          wallet: (id: wallet.id, exists: wallet.exists),
          purposeKind: purposeKind,
          purposeId: purposeId,
        ),
        region);
    final done = await FinancePaymentService.commit(writes, guard: path);
    return done ?? {...writes.first.data, 'id': WalletRules.depositId(funding)};
  }

  /// The user's own document at [path], or null when it does not exist yet
  /// (the rules refuse reading a document that does not exist: same answer).
  static Future<Map<String, dynamic>?> _existing(String path) async {
    try {
      final snap = await _db.doc(path).get().timeout(FinanceLedger.readLimit);
      return snap.data() == null ? null : {...snap.data()!, 'id': snap.id};
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      throw FinancePaymentService.mapError(e);
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
  }

  /// "Add money": records a deposit already paid by a gateway ([funding]).
  static Future<Map<String, dynamic>> deposit({required String currency, required int amount, required FinanceFunding funding}) async {
    final op = await depositGateway(funding: funding, currency: currency, amount: amount);
    return {'status': 'succeeded', 'reference': op['reference'] ?? '', 'operationId': op['id']};
  }

  /// Saves the gateway payments an earlier run of the app left unrecorded
  /// (F27) whose deposit, as it was planned then, can no longer be written:
  /// their wallet was opened meanwhile. Never fails the screen.
  static Future<void> recoverCharged() async {
    try {
      for (final p in TransactionGuard.pending) {
        if (!p.scope.startsWith(FinancePaymentService.chargedScope) || DateTime.now().isBefore(p.deadline)) continue;
        final op = p.writes.where((w) => w.path.startsWith('wallet_operations/')).firstOrNull?.data;
        final Object? gateway = op?['gateway'];
        if (op == null || gateway is! Map) continue;
        // Recorded since, by its own operation or here: nothing more to save.
        if (await _existing('payment_receipts/${p.id}') != null) continue;
        final Object? purpose = op['purpose'];
        await depositGateway(
          funding: FinanceFunding.gateway('${gateway['method']}', '${gateway['reference']}'),
          currency: '${op['currency']}',
          amount: (op['amount'] as num).toInt(),
          purposeKind: purpose is Map ? '${purpose['kind']}' : null,
          purposeId: purpose is Map ? '${purpose['id']}' : null,
          regionId: op['regionId']?.toString(),
        );
      }
      await TransactionGuard.settlePending();
    } catch (e) {
      log('finance: a payment already taken is not recorded yet (${e.runtimeType})');
    }
  }

  /// Asks for [amount] to be paid out to [destination]; the wallet is
  /// debited of amount + fee now, the admin pays out (or refunds).
  static Future<Map<String, dynamic>> withdraw({required WalletConfig config, required String currency, required int amount, required Map<String, dynamic> destination}) async {
    final String method = destination['method']?.toString() ?? '';
    if (!config.withdraw.enabled || !config.withdraw.methods.contains(method) || !config.currencies.contains(currency)) throw const FinanceException('service_unavailable');
    if (config.withdraw.limits.problem(amount, currency) != null) throw const FinanceException('amount_out_of_range');
    await FinancePaymentService.requireAllowed('wallet');
    final int fee = WalletRules.withdrawFee(config, amount, currency);
    final String intent = 'wallet.withdraw:$currency:$amount:$method:${destination['number'] ?? destination['accountNumber'] ?? ''}';
    return FinanceRequestKeys.run(intent, (id) => _withdraw(id, currency, amount, fee, destination), label: 'Withdrawal');
  }

  static Future<Map<String, dynamic>> _withdraw(String id, String currency, int amount, int fee, Map<String, dynamic> destination) async {
    // A retry after a lost answer: the request (and its debit) is already there.
    final already = await _existing('wallet_operations/$id');
    if (already != null) return {'status': 'pending', 'reference': already['reference'] ?? '', 'operationId': id};
    final String region = await FinanceRegion.require();
    final wallet = await FinancePaymentService.requireBalance(currency, amount + fee);
    final writes = FinanceRegion.stamp(
        WalletRules.withdrawWrites(
          uid: _uid,
          opId: id,
          currency: currency,
          amount: amount,
          fee: fee,
          destination: destination,
          walletId: wallet.id,
          txId: FinancePaymentService.txIdOf(id),
        ),
        region);
    final done = await FinancePaymentService.commit(writes, guard: 'wallet_operations/$id');
    return {'status': 'pending', 'reference': done?['reference'] ?? _referenceOf(writes, 'wallet_operations/$id'), 'operationId': id};
  }

  /// The latest admin-published rate [from] -> [to] (the pair, else its
  /// inverse), or null when none is recent enough.
  static Future<({double rate, DateTime observedAt, String source, String id})?> rate(String from, String to, Duration maxAge) async {
    Future<List<Map<String, dynamic>>> pair(String a, String b) async => (await _db
            .collection('exchange_rate_snapshots')
            .where('pair', isEqualTo: '${a}_$b')
            .orderBy('observedAt', descending: true)
            .limit(1)
            .get()
            .timeout(FinanceLedger.readLimit))
        .docs
        .map((d) => {...d.data(), 'id': d.id})
        .toList();
    try {
      final found = await Future.wait([pair(from, to), pair(to, from)]);
      return WalletRules.rateOf([...found[0], ...found[1]], from, to, DateTime.now(), maxAge, _date);
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
  }

  /// The newest snapshot of both directions of each pair of [from] with
  /// [others] (`{from}_{x}` and `{x}_{from}`), with their ids, together and
  /// kept current: the rates the Convert screen lists (client point 67), so a
  /// rate published while it is open shows at once. The query of [rate]
  /// (same index); the screen judges them with [WalletRules.latestRate]. An
  /// error of any pair is the stream's.
  static Stream<List<Map<String, dynamic>>> rateSnapshots(String from, List<String> others) => _pairSnapshots({
        for (final x in others)
          if (x != from) ...['${from}_$x', '${x}_$from'],
      });

  /// The newest snapshot of both directions of every pair of [currencies]
  /// (the region's `convert.currencies`), kept current as [rateSnapshots]:
  /// "Today's rates" and the rate line of the Convert screen (F67 §3.1 and
  /// §3.4, 23 Dec 2026), so a swap or another currency needs no new read.
  static Stream<List<Map<String, dynamic>>> allRateSnapshots(List<String> currencies) => _pairSnapshots({
        for (final a in currencies)
          for (final b in currencies)
            if (a != b) '${a}_$b',
      });

  static Stream<List<Map<String, dynamic>>> _pairSnapshots(Set<String> pairs) {
    late final StreamController<List<Map<String, dynamic>>> out;
    final List<StreamSubscription<QuerySnapshot<Map<String, dynamic>>>> subscriptions = [];
    final Map<String, List<Map<String, dynamic>>> byPair = {};
    out = StreamController<List<Map<String, dynamic>>>(
      onListen: () {
        if (pairs.isEmpty) out.add(const []);
        for (final pair in pairs) {
          subscriptions.add(_db
              .collection('exchange_rate_snapshots')
              .where('pair', isEqualTo: pair)
              .orderBy('observedAt', descending: true)
              .limit(1)
              .snapshots()
              .listen((s) {
            byPair[pair] = [for (final d in s.docs) {...d.data(), 'id': d.id}];
            // Once every pair has answered, so the screen never judges half.
            if (byPair.length == pairs.length) out.add([for (final docs in byPair.values) ...docs]);
          }, onError: (Object e) => out.addError(FinancePaymentService.mapError(e))));
        }
      },
      onCancel: () async {
        for (final s in subscriptions) {
          await s.cancel();
        }
      },
    );
    return out.stream;
  }

  /// Converts [amount] of the [from] wallet into the [to] wallet at the
  /// latest rate ([expected]: the conversion the user confirmed; refused
  /// with `state_changed` when the rate moved since).
  static Future<Map<String, dynamic>> convert({required WalletConfig config, required String from, required String to, required int amount, WalletConversion? expected}) async {
    final cc = config.convert;
    if (!cc.enabled || !cc.currencies.contains(from) || !cc.currencies.contains(to) || from == to) throw const FinanceException('service_unavailable');
    await FinancePaymentService.requireAllowed('wallet');
    final r = await rate(from, to, cc.maxRateAge);
    if (r == null) throw const FinanceException('rate_unavailable');
    final c = WalletRules.conversion(amount: amount, from: from, to: to, rate: r.rate, feePercent: cc.feePercent);
    if (c == null) throw const FinanceException('amount_out_of_range');
    // The rate (or the fee) moved since the customer confirmed: nothing is
    // written, and they confirm the new figures (F67 §3.6), which come with
    // the refusal.
    if (expected != null && (expected.receive != c.receive || expected.rate != c.rate || expected.fee != c.fee)) throw WalletRateChanged(c, r);
    // Not the rate's: a retry after the rate moved is the same conversion.
    final String intent = 'wallet.convert:$from:$to:$amount';
    return FinanceRequestKeys.run(intent, (id) => _convert(id, c, r, from, to, amount));
  }

  static Future<Map<String, dynamic>> _convert(
      String id, WalletConversion c, ({double rate, DateTime observedAt, String source, String id}) r, String from, String to, int amount) async {
    final already = await _existing('wallet_operations/$id');
    if (already != null) return {'status': 'succeeded', 'reference': already['reference'] ?? '', 'operationId': id};
    final String region = await FinanceRegion.require();
    // F36: a new conversion, refused while the wallet is switched off.
    await FinanceRegion.requireOn(FinanceModules.wallet, regionId: region);
    final fromWallet = await FinancePaymentService.requireBalance(from, amount);
    final ({String id, bool exists, int balance}) toWallet;
    try {
      toWallet = await FinanceLedger.wallet(_uid, to, db: _db);
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    final String tx = FinancePaymentService.txIdOf(id);
    final writes = FinanceRegion.stamp(WalletRules.convertWrites(
      uid: _uid,
      opId: id,
      c: c,
      fromWalletId: fromWallet.id,
      toWallet: (id: toWallet.id, exists: toWallet.exists),
      txIdFrom: tx,
      txIdTo: '${tx}b',
      rateSource: r.source,
      rateObservedAt: r.observedAt,
      rateSnapshotId: r.id,
    ), region);
    final done = await FinancePaymentService.commit(writes, guard: 'wallet_operations/$id');
    return {'status': 'succeeded', 'reference': done?['reference'] ?? _referenceOf(writes, 'wallet_operations/$id'), 'operationId': id};
  }

  /// The label of an operation's destination or source, for lists.
  static String describe(Map<String, dynamic> op) => switch (op['type']) {
        WalletOps.withdrawal => FinanceDestination.describe(op['destination'] is Map ? Map<String, dynamic>.from(op['destination'] as Map) : null),
        WalletOps.deposit => FinanceGateways.label('${(op['gateway'] is Map ? (op['gateway'] as Map)['method'] : null) ?? ''}'),
        WalletOps.conversion => '${op['currency'] ?? ''} → ${op['toCurrency'] ?? ''}',
        _ => '',
      };
}
