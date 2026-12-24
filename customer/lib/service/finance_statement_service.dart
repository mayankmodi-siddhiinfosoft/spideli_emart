import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_direct.dart';
import 'package:customer/service/finance_group_service.dart' show FinanceRequestKeys;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_statement_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// F22 (client point 74): paid account statements. Reads the admin's
/// settings (`finance_settings/{regionId}_wallet.statements`) and the months
/// the customer bought (`statement_unlocks`), and buys a month: from the
/// Finance wallet to `platform_{CUR}` (`statement_fee`), with its unlock
/// record, in one batch the security rules check (fStatementUnlockOk).
abstract final class FinanceStatementService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;
  static String get _uid => FinanceService.uid;

  /// Tests: the database instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;

  /// The longest wait for the settings (the region is resolved first).
  static const Duration _limit = Duration(seconds: 15);

  /// The admin's statement settings in the customer's Finance region (or in
  /// [regionId]). No region or no settings: free. A failed read throws.
  static Future<StatementsConfig> config({String? regionId}) async {
    final Map<String, dynamic>? settings = await FinanceRegion.settings(FinanceModules.wallet, regionId: regionId);
    return StatementsConfig.parse(settings, regionCurrency: FinanceRegion.currency);
  }

  /// The months the customer bought: '{CUR}_{YYYY-MM}'.
  static Future<Set<String>> unlocked() async {
    final String uid = _uid;
    if (uid.isEmpty) return const {};
    final s = await _db.collection(StatementWrites.collection).where('userId', isEqualTo: uid).get().timeout(FinanceLedger.readLimit);
    return {
      for (final d in s.docs)
        if (d.data()['currency'] is String && d.data()['month'] is String) StatementAccess.keyOf(d.data()['currency'] as String, d.data()['month'] as String),
    };
  }

  /// What the customer may see now. A failed read throws (no statement is
  /// made, nothing is charged).
  static Future<StatementAccess> access({DateTime? now}) async {
    final StatementsConfig cfg = await config().timeout(_limit);
    Set<String> mine = const {};
    if (cfg.paywall) {
      try {
        mine = await unlocked();
      } on FirebaseException catch (e) {
        // The rules that let a customer buy a month (match /statement_unlocks)
        // are not published yet: nothing can be bought, so nothing is hidden
        // (free, as before), instead of no statement at all.
        if (e.code != 'permission-denied') rethrow;
        return StatementAccess(config: StatementsConfig.off, now: now ?? DateTime.now());
      }
    }
    return StatementAccess(config: cfg, unlocked: mine, now: now ?? DateTime.now());
  }

  /// [access] now, then again when the admin changes the settings.
  static Stream<StatementAccess> watch() => FinanceRegion.live(() => access());

  /// F74: the currencies of the customer's history: the region's first, then
  /// those of their accounts (wallets, pockets). Their accounts unread: the
  /// region's alone.
  static Future<List<String>> currencies() async {
    final List<String> out = [?FinanceRegion.currency];
    final String uid = _uid;
    if (uid.isEmpty) return out;
    try {
      final s = await _db.collection('financial_accounts').where('userId', isEqualTo: uid).get().timeout(FinanceLedger.readLimit);
      for (final d in s.docs) {
        final Object? c = d.data()['currency'];
        if (c is String && !out.contains(c)) out.add(c);
      }
    } catch (_) {}
    return out;
  }

  /// F74 (client point 74, 23 Dec 2026): the days the "Select range" picker
  /// lets the customer choose with [access].
  static Future<StatementDays> days(StatementAccess access) async =>
      StatementDays(access, currencies: access.config.paywall ? await currencies() : const []);

  /// A page of the older postings read for [lockedMonths].
  static const int _page = 200;

  /// F74: the older months the customer can unlock, newest first: each
  /// (currency, month) that holds at least one of their postings hidden now,
  /// with how many (never an empty month, never one bought). Reads their
  /// postings older than the free window, newest first, at most
  /// [FinanceService.statementMax]. A failed read throws.
  static Future<List<LockedMonth>> lockedMonths(StatementAccess access) async {
    final String uid = _uid;
    if (!access.config.paywall || uid.isEmpty) return const [];
    final List<Map<String, dynamic>> older = [];
    DocumentSnapshot<Map<String, dynamic>>? after;
    for (;;) {
      Query<Map<String, dynamic>> q = _db
          .collection('ledger_transactions')
          .where('userIds', arrayContains: uid)
          .where('createdAt', isLessThan: Timestamp.fromDate(access.freeFrom))
          .orderBy('createdAt', descending: true)
          .limit(_page);
      if (after != null) q = q.startAfterDocument(after);
      final page = await q.get().timeout(FinanceLedger.readLimit);
      older.addAll(page.docs.map((d) => d.data()));
      if (page.docs.length < _page || older.length >= FinanceService.statementMax) break;
      after = page.docs.last;
    }
    return access.lockedMonthEntries(older).reversed.toList();
  }

  /// F74: [m] holds at least one of the customer's postings in its currency
  /// (other than a statement fee): an empty month is never charged.
  static Future<bool> _holdsPostings(String uid, StatementMonth m) async {
    final DateTime from = m.start;
    final s = await _db
        .collection('ledger_transactions')
        .where('userIds', arrayContains: uid)
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('createdAt', isLessThan: Timestamp.fromDate(DateTime(from.year, from.month + 1)))
        .orderBy('createdAt', descending: true)
        .limit(_page)
        .get()
        .timeout(FinanceLedger.readLimit);
    return s.docs.any((d) => '${d.data()['currency'] ?? ''}' == m.currency && !StatementAccess.isStatementFee(d.data()));
  }

  /// The balance of the customer's [currency] wallet (0 without one).
  static Future<int> balance(String currency) async => (await FinanceLedger.wallet(_uid, currency, db: _db)).balance;

  /// Buys [m] from the Finance wallet: one guarded request per month, its id
  /// fixed (`statement_unlocks/{uid}_{CUR}_{YYYY-MM}`, F27), so a retry after
  /// a lost answer finds the month bought and never pays twice.
  static Future<Map<String, dynamic>> unlock(StatementMonth m) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    final String id = StatementWrites.unlockId(uid, m.currency, m.month);
    return FinanceRequestKeys.send(
      'statement.unlock',
      '$uid:${m.currency}:${m.month}',
      m.price,
      const {},
      (key) => _unlock(uid, id, m, FinancePaymentService.txIdOf(key)),
      checks: (key) => [GuardCheck('${StatementWrites.collection}/$id', field: 'txId', values: [FinancePaymentService.txIdOf(key)])],
    );
  }

  static Future<Map<String, dynamic>> _unlock(String uid, String id, StatementMonth m, String txId) async {
    final String path = '${StatementWrites.collection}/$id';
    // Bought already (a lost answer, another phone): open, nothing more to pay.
    final Map<String, dynamic>? made = await FinanceDirect.existing(path);
    if (made != null) return {'status': 'succeeded', 'reference': made['reference'] ?? ''};
    await FinancePaymentService.requireAllowed('wallet');
    final String region = await FinanceRegion.require();
    // The price as saved now, not as the sheet showed it.
    final StatementsConfig cfg = await config(regionId: region);
    final int price = cfg.priceOf(m.currency);
    // Free meanwhile (switched off): the month is shown without paying.
    if (price <= 0) return {'status': 'succeeded', 'reference': '', 'free': true};
    if (price != m.price) throw const FinanceException('state_changed');
    // F74: never charged for a month without postings (the sheets offer only
    // months that hold some; anything else changed since).
    if (!await _holdsPostings(uid, m)) throw const FinanceException('state_changed');
    return FinanceDirect.payPlatform(
      funding: const FinanceFunding.wallet(),
      type: StatementWrites.feeType,
      currency: m.currency,
      amount: price,
      sourceKind: StatementWrites.collection,
      sourceId: id,
      description: StatementWrites.description(m.month),
      existing: () => FinanceDirect.existing(path),
      writes: (p) => StatementWrites.unlock(uid: uid, regionId: region, currency: m.currency, month: m.month, amount: price, posting: p),
      regionId: region,
      txId: txId,
      // F36: buying is new use of the wallet.
      gate: () => FinanceRegion.requireOn(FinanceModules.wallet, regionId: region),
    );
  }

  /// Several months bought one after the other, each its own guarded
  /// purchase ([unlock]); stops at the first that fails. Never throws: the
  /// months bought, and why the next one was not.
  static Future<({List<StatementMonth> paid, Object? error})> unlockInTurn(List<StatementMonth> months) async {
    final List<StatementMonth> paid = [];
    for (final m in months) {
      try {
        await unlock(m);
        paid.add(m);
      } catch (e) {
        return (paid: paid, error: e);
      }
    }
    return (paid: paid, error: null);
  }
}
