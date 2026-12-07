import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_group_service.dart' show FinanceRequestKeys, FinanceTontineAutopay;
import 'package:customer/service/finance_investment_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/finance_group_rules.dart' show TontineAutopayRules;
import 'package:customer/utils/finance_investment_rules.dart' show InvestmentOrders;
import 'package:customer/utils/finance_pocket_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_rules.dart' show FinanceSummary;
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// F17: the customer's wallet pockets (APP-SPEC-F17-WALLET-POCKETS), each
/// step written by the app in ONE Firestore transaction (reads first, then
/// the writes), as F6's moves are.
///
/// A move's posting id comes from the request key of its intent (pocket,
/// direction, currency, amount): the transaction finds a move already made
/// by the pocket's `lastTxId`, and after a lost answer the posting is read
/// back, so a retry never moves the money twice.
abstract final class FinancePocketService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;
  static String get _uid => FinanceService.uid;

  /// Tests: the database instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;

  /// The pockets settings of the customer's Finance region ([regionId]: a
  /// pocket's own), off when there are none.
  static Future<PocketsConfig> config({String? regionId}) async =>
      PocketsConfig.parse(await FinanceRegion.settings(FinanceModules.wallet, regionId: regionId));

  /// The currencies a new pocket can be in: the region's wallet currencies,
  /// the region's own first.
  static Future<List<String>> currencies() async {
    final cfg = WalletConfig.parse(await FinanceRegion.settings(FinanceModules.wallet));
    final List<String> list = [...?cfg?.currencies];
    final String? own = FinanceRegion.currency;
    if (own != null && list.remove(own)) list.insert(0, own);
    return list;
  }

  /// The customer's pocket names (`wallet_pockets`), live; none when they
  /// cannot be read (the accounts still show).
  static Stream<List<Map<String, dynamic>>> _names() => _db
      .collection(PocketRules.collection)
      .where('userId', isEqualTo: _uid)
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList());

  /// The customer's pockets with their balances, live (names joined to the
  /// accounts of [accounts], `FinanceService.myAccounts()` by default).
  static Stream<List<WalletPocket>> pockets({Stream<List<Map<String, dynamic>>>? accounts}) {
    late final StreamController<List<WalletPocket>> c;
    StreamSubscription<List<Map<String, dynamic>>>? a, b;
    List<Map<String, dynamic>>? names, accs;
    void emit() {
      if (names != null && accs != null && !c.isClosed) c.add(WalletPocket.join(names!, accs!));
    }

    c = StreamController<List<WalletPocket>>(
      onListen: () {
        a = _names().listen((v) {
          names = v;
          emit();
        }, onError: (Object _) {
          names = const [];
          emit();
        });
        b = (accounts ?? FinanceService.myAccounts()).listen((v) {
          accs = v;
          emit();
        }, onError: c.addError);
      },
      onCancel: () async {
        await a?.cancel();
        await b?.cancel();
      },
    );
    return c.stream;
  }

  /// The names of the customer's pockets by account id (`pocket_{id}` ->
  /// name), for the history; empty when they cannot be read.
  static Future<Map<String, String>> names() async {
    final uid = _uid;
    if (uid.isEmpty) return const {};
    try {
      final s = await _db.collection(PocketRules.collection).where('userId', isEqualTo: uid).get().timeout(FinanceLedger.readLimit);
      return {for (final d in s.docs) FinanceLedger.pocketAccountId(d.id): (d.data()['name'] ?? '').toString()};
    } catch (_) {
      return const {};
    }
  }

  /// The active pockets in [currency] that may pay or take money now:
  /// none when pockets are off in the customer's region (spec section 2).
  static Future<List<WalletPocket>> payable(String currency) async {
    final uid = _uid;
    if (uid.isEmpty || !(await config()).enabled) return const [];
    final results = await Future.wait([
      _db.collection(PocketRules.collection).where('userId', isEqualTo: uid).get(),
      _db.collection('financial_accounts').where('userId', isEqualTo: uid).get(),
    ]).timeout(FinanceLedger.readLimit);
    List<Map<String, dynamic>> rows(QuerySnapshot<Map<String, dynamic>> s) => [for (final d in s.docs) {...d.data(), 'id': d.id}];
    return WalletPocket.activeIn(WalletPocket.join(rows(results[0]), rows(results[1])), currency);
  }

  /// Creates a pocket named [name] in [currency] (spec section 4). Returns
  /// its id. Refused when pockets are off, the customer is restricted for
  /// the wallet or has [PocketsConfig.maxPockets] active pockets already
  /// (counted before the transaction: the rules cannot count).
  static Future<String> create({required String name, String? purpose, required String currency}) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    final String? clean = PocketRules.cleanName(name);
    if (clean == null) throw const FinanceException('pocket_name_invalid');
    final String? why = PocketRules.cleanPurpose(purpose);
    await FinancePaymentService.requireAllowed('wallet');
    final String region = await FinanceRegion.require();
    final int active;
    try {
      final own = await _db.collection(PocketRules.collection).where('userId', isEqualTo: uid).get().timeout(FinanceLedger.readLimit);
      active = own.docs.where((d) => d.data()['status'] == 'active').length;
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    final String intent = 'wallet.pocket.create:$uid:$clean:$currency';
    return FinanceRequestKeys.run(
      intent,
      (key) => _create(PocketRules.newId(uid, key), uid: uid, region: region, active: active, name: clean, purpose: why, currency: currency),
      checks: (key) => [GuardCheck('${PocketRules.collection}/${PocketRules.newId(uid, key)}')],
      label: 'Request',
    );
  }

  static Future<String> _create(String pocketId,
      {required String uid, required String region, required int active, required String name, required String? purpose, required String currency}) async {
    final String path = '${PocketRules.collection}/$pocketId';
    try {
      await FinanceLedger.transaction<void>((t) async {
        final made = await t.get(_db.doc(path));
        final settings = await t.get(_settings(region));
        if (made.exists) return;
        // F36: a new pocket, refused while the wallet is switched off.
        FinanceRegion.refuseIfOff(FinanceModules.wallet, FinanceServiceState.of(settings.data()));
        final cfg = PocketsConfig.parse(settings.data());
        if (!cfg.enabled) throw const FinanceException('service_unavailable');
        if (!cfg.allowsAnother(active)) throw const FinanceException('pockets_full');
        if (!(WalletConfig.parse(settings.data())?.currencies.contains(currency) ?? false)) throw const FinanceException('service_unavailable');
        FinanceLedger.applyTx(t, PocketRules.create(uid: uid, regionId: region, pocketId: pocketId, name: name, purpose: purpose, currency: currency), db: _db);
      }, db: _db);
    } on FinanceException {
      rethrow;
    } catch (e) {
      // The answer was lost: the pocket may be made. Read it back.
      final made = await _serverRead(path);
      if (made == null || made['userId'] != uid) throw FinancePaymentService.mapError(e);
    }
    return pocketId;
  }

  /// Moves [amount] (minor units) [direction] between the wallet and
  /// [pocket] (spec section 5). Returns `{status: succeeded, reference, txId}`.
  static Future<Map<String, dynamic>> move({required WalletPocket pocket, required PocketDirection direction, required int amount}) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    if (amount <= 0) throw const FinanceException('amount_out_of_range');
    // Money going back to the customer's own wallet is never blocked.
    if (direction == PocketDirection.toPocket) await FinancePaymentService.requireAllowed('wallet');
    final String cur = pocket.currency;
    final String region = pocket.regionId.isNotEmpty ? pocket.regionId : await FinanceRegion.require();
    // The wallet as spec 97 finds it (an older active wallet keeps its id):
    // a query, so before the transaction, which reads it again.
    final ({String id, bool exists, int balance}) wallet;
    try {
      wallet = await FinanceLedger.wallet(uid, cur, db: _db);
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    final String intent = 'wallet.pocket:$uid:${pocket.id}:${direction.name}:$cur:$amount';
    return FinanceRequestKeys.run(intent, (key) => _move(FinancePaymentService.txIdOf(key), pocket, direction, uid: uid, region: region, wallet: wallet, amount: amount));
  }

  static Future<Map<String, dynamic>> _move(String txId, WalletPocket pocket, PocketDirection direction,
      {required String uid, required String region, required ({String id, bool exists, int balance}) wallet, required int amount}) async {
    final String cur = pocket.currency;
    String reference;
    try {
      reference = await FinanceLedger.transaction<String>((t) async {
        final account = await t.get(_db.doc('financial_accounts/${pocket.accountId}'));
        final name = await t.get(_db.doc('${PocketRules.collection}/${pocket.id}'));
        final settings = await t.get(_settings(region));
        final w = await t.get(_db.doc('financial_accounts/${wallet.id}'));
        // Made already (a retry after a lost answer).
        if (account.data()?['lastTxId'] == txId) return (await t.get(_db.doc('ledger_transactions/$txId'))).data()?['reference']?.toString() ?? '';
        // F36: money into a pocket is a new use of the wallet, refused while
        // it is switched off (in the pocket's region); out of one never is.
        if (direction == PocketDirection.toPocket) FinanceRegion.refuseIfOff(FinanceModules.wallet, FinanceServiceState.of(settings.data()));
        // The limits as saved now, not as the screen last saw them.
        final problem = PocketRules.moveProblem(d: direction, config: PocketsConfig.parse(settings.data()), currency: cur, amount: amount);
        if (problem != null) {
          throw FinanceException(problem.key == 'The smallest amount is'
              ? 'amount_below_min'
              : problem.key == 'The largest amount is'
                  ? 'amount_above_max'
                  : 'service_unavailable');
        }
        final String? refused = PocketRules.moveRefusal(
            d: direction, amount: amount, uid: uid, currency: cur, wallet: w.exists ? w.data() : null, account: account.data(), name: name.data());
        if (refused != null) throw FinanceException(refused);
        final posting = PocketRules.move(
          uid: uid,
          regionId: region,
          pocketId: pocket.id,
          pocketName: (name.data()?['name'] ?? pocket.name).toString(),
          d: direction,
          currency: cur,
          amount: amount,
          walletId: wallet.id,
          walletExists: w.exists,
          txId: txId,
        );
        FinanceLedger.applyTx(t, posting.writes, db: _db);
        return posting.reference;
      }, db: _db);
    } on FinanceException {
      // A clear refusal: nothing was written.
      rethrow;
    } catch (e) {
      // The answer was lost: the move may be made. Read its posting back.
      final made = await _serverRead('ledger_transactions/$txId');
      if (made == null || made['createdBy'] != uid) throw FinancePaymentService.mapError(e);
      reference = made['reference']?.toString() ?? '';
    }
    return {'status': 'succeeded', 'reference': reference, 'txId': txId};
  }

  /// Closes [pocket] (spec section 7): what it holds goes back to the
  /// wallet in the same transaction. Returns `{status: succeeded, reference}`
  /// (no reference for an empty pocket).
  static Future<Map<String, dynamic>> close(WalletPocket pocket) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    final String cur = pocket.currency;
    final String region = pocket.regionId.isNotEmpty ? pocket.regionId : await FinanceRegion.require();
    final ({String id, bool exists, int balance}) wallet;
    try {
      wallet = await FinanceLedger.wallet(uid, cur, db: _db);
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    // An investment's commission (F8) still owed by an order this pocket
    // paid comes only out of this pocket: posted first, or the pocket waits.
    await _settleCommissions(uid, pocket.id);
    // F29: the automatic tontine payments it makes stop with it.
    final List<String> autopays;
    try {
      autopays = [for (final a in await FinanceTontineAutopay.paidFromPocket(pocket.id)) a.id];
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    final String intent = 'wallet.pocket.close:$uid:${pocket.id}';
    return FinanceRequestKeys.run(
      intent,
      (key) => _close(FinancePaymentService.txIdOf(key), pocket, uid: uid, region: region, wallet: wallet, autopays: autopays),
      checks: (_) => [GuardCheck('${PocketRules.collection}/${pocket.id}', field: 'status', values: const ['closed'])],
      label: 'Request',
    );
  }

  static Future<Map<String, dynamic>> _close(String txId, WalletPocket pocket,
      {required String uid,
      required String region,
      required ({String id, bool exists, int balance}) wallet,
      required List<String> autopays}) async {
    final String cur = pocket.currency;
    final String namePath = '${PocketRules.collection}/${pocket.id}';
    String reference = '';
    try {
      reference = await FinanceLedger.transaction<String>((t) async {
        final account = await t.get(_db.doc('financial_accounts/${pocket.accountId}'));
        final name = await t.get(_db.doc(namePath));
        final w = await t.get(_db.doc('financial_accounts/${wallet.id}'));
        final paying = [for (final id in autopays) await t.get(_db.doc('${TontineAutopayRules.collection}/$id'))];
        final a = account.data();
        final n = name.data();
        // Closed already (a retry after a lost answer).
        if (a?['status'] == 'closed' && n?['status'] == 'closed') return '';
        if (!PocketRules.usable(uid, cur, a, n)) throw const FinanceException('pocket_unavailable');
        final int balance = (a!['balance'] is num) ? (a['balance'] as num).toInt() : 0;
        if (balance > 0 && w.exists && w.data()?['status'] != 'active') throw const FinanceException('finance_wallet_inactive');
        final plan = PocketRules.close(
          uid: uid,
          regionId: region,
          pocketId: pocket.id,
          pocketName: (n!['name'] ?? pocket.name).toString(),
          currency: cur,
          balance: balance,
          walletId: wallet.id,
          walletExists: w.exists,
          txId: txId,
        );
        FinanceLedger.applyTx(
            t,
            [
              ...plan.writes,
              for (final p in paying)
                // Changed to another account meanwhile: it goes on.
                if (p.data() case {'enabled': true, 'source': {'pocketId': final String id}} when id == pocket.id) TontineAutopayRules.stop(p.id),
            ],
            db: _db);
        return plan.reference ?? '';
      }, db: _db);
    } on FinanceException {
      rethrow;
    } catch (e) {
      final made = await _serverRead(namePath);
      if (made == null || made['userId'] != uid || made['status'] != 'closed') throw FinancePaymentService.mapError(e);
    }
    return {'status': 'succeeded', 'reference': reference};
  }

  /// Posts the F8 commissions still owed by the investment orders [pocketId]
  /// paid; fails with `pocket_commission_pending` when one cannot be posted now.
  static Future<void> _settleCommissions(String uid, String pocketId) async {
    final QuerySnapshot<Map<String, dynamic>> orders;
    try {
      orders = await _db.collection('investment_subscriptions').where('userId', isEqualTo: uid).get().timeout(FinanceLedger.readLimit);
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    for (final d in orders.docs) {
      final o = d.data();
      final Object? source = o['fundingSource'];
      if (source is! Map || source['pocketId'] != pocketId) continue;
      if (FinanceSummary.intOf(o['commission']) <= 0 || (o['commissionTxId'] ?? '').toString().isNotEmpty || InvestmentOrders.ended(o['status']?.toString())) continue;
      try {
        if (await FinanceInvestmentService.settleSubscriptionCommission(d.id)) continue;
      } catch (_) {
        // Read again below: another try may have posted it meanwhile.
      }
      final now = await _serverRead('investment_subscriptions/${d.id}');
      if ((now?['commissionTxId'] ?? '').toString().isEmpty) throw const FinanceException('pocket_commission_pending');
    }
  }

  static DocumentReference<Map<String, dynamic>> _settings(String regionId) =>
      _db.collection(FinanceRegionRules.settingsCollection).doc(FinanceRegionRules.settingsId(regionId, FinanceModules.wallet));

  /// The document at [path] as the server has it now, or null.
  static Future<Map<String, dynamic>?> _serverRead(String path) async {
    try {
      final snap = await _db.doc(path).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.exists ? snap.data() : null;
    } catch (_) {
      return null;
    }
  }
}
