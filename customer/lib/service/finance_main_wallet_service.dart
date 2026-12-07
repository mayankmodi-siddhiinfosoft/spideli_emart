import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/service/finance_group_service.dart' show FinanceRequestKeys;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/finance_main_wallet_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// F6: money between the customer's main wallet and their Finance wallet
/// (APP-SPEC-F6-MAIN-WALLET-TRANSFER), written by the app in ONE Firestore
/// transaction (decision of 17 Nov 2026), all of it or nothing.
///
/// The move's id is the request key of its intent (direction, currency,
/// amount): `wallet_moves` is create-only and the transaction reads it
/// first, so a retry after a lost answer finds the move made instead of
/// moving the money twice.
abstract final class FinanceMainWalletService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;
  static String get _uid => FinanceService.uid;

  /// Tests: the database instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;

  /// The currency the main wallet is shown in (the customer's region's).
  static String? get appCurrency => RegionService.customerCurrency?.code;

  /// What the customer may move right now, or null: nothing offered (no
  /// Finance region, another currency, restricted, no direction enabled).
  static Future<MainWalletOffer?> offer() async {
    if (_uid.isEmpty) return null;
    final pick = await FinanceRegion.current();
    if (!pick.isReady || pick.regionId == null) return null;
    final results = await Future.wait<Map<String, dynamic>?>([
      FinanceRegion.settings(FinanceModules.wallet, regionId: pick.regionId),
      _db.collection('users').doc(_uid).get().then((s) => s.data()),
    ]);
    return MainWalletRules.offer(
      regionId: pick.regionId,
      regionCurrency: FinanceRegion.currency,
      appCurrency: appCurrency,
      profile: results[1],
      walletSettings: results[0],
    );
  }

  /// The main wallet now (`users/{uid}.wallet_amount`).
  static Stream<double> mainBalance() =>
      _db.collection('users').doc(_uid).snapshots().map((s) => MainWalletRules.mainBalance(s.data()?['wallet_amount']));

  /// Moves [amount] (minor units) [direction], as [offer] allowed it.
  /// Returns `{status: succeeded, reference, moveId, mainAfter}`.
  static Future<Map<String, dynamic>> move({required MainWalletOffer offer, required MainWalletDirection direction, required int amount}) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    if (!offer.offers(direction)) throw const FinanceException('service_unavailable');
    final String cur = offer.currency;
    // The main wallet must still be shown in the region's currency.
    if ((appCurrency ?? '').toUpperCase() != cur) throw const FinanceException('service_unavailable');
    await FinancePaymentService.requireAllowed('wallet');
    final String region = await FinanceRegion.require();
    if (region != offer.regionId) throw const FinanceException('state_changed');
    final String intent = 'wallet.main:$uid:${direction.key}:$cur:$amount';
    return FinanceRequestKeys.run(
      intent,
      (moveId) => _move(moveId, uid: uid, region: region, direction: direction, cur: cur, amount: amount),
      checks: (moveId) => [GuardCheck('${MainWalletRules.collection}/$moveId')],
    );
  }

  static Future<Map<String, dynamic>> _move(String moveId,
      {required String uid, required String region, required MainWalletDirection direction, required String cur, required int amount}) async {
    final String path = '${MainWalletRules.collection}/$moveId';
    // The Finance wallet as spec 97 finds it (an older active wallet keeps
    // its id): a query, so before the transaction, which reads it again.
    final ({String id, bool exists, int balance}) wallet;
    try {
      wallet = await FinanceLedger.wallet(uid, cur, db: _db);
      // The platform account exists for every Finance region: without it the
      // move is refused (a read the rules refuse means it exists).
      if (!await _platformExists(cur)) throw const FinanceException('service_unavailable');
    } catch (e) {
      throw FinancePaymentService.mapError(e);
    }
    final m = MainWalletRules.move(direction, cur, amount);
    Map<String, dynamic> done;
    try {
      done = await FinanceLedger.transaction<Map<String, dynamic>>((t) async {
        // Every read first (a transaction writes only after its reads).
        final moved = await t.get(_db.doc(path));
        final user = await t.get(_db.collection('users').doc(uid));
        final settings = await t.get(_db.collection(FinanceRegionRules.settingsCollection).doc(FinanceRegionRules.settingsId(region, FinanceModules.wallet)));
        final account = await t.get(_db.collection('financial_accounts').doc(wallet.id));
        if (moved.exists) return {...?moved.data(), 'already': true};
        // F36: a new move (either way), refused while the wallet is switched
        // off, as this transaction reads its settings.
        FinanceRegion.refuseIfOff(FinanceModules.wallet, FinanceServiceState.of(settings.data()));
        // The limits as saved now, not as the screen last saw them.
        final config = MainWalletConfig.parse(settings.data());
        final problem = MainWalletRules.problem(d: direction, config: config, currency: cur, amount: amount);
        if (problem != null) {
          throw FinanceException(!config.of(direction).enabled
              ? 'service_unavailable'
              : problem.key == 'The smallest amount is'
                  ? 'amount_below_min'
                  : 'amount_above_max');
        }
        final double before = MainWalletRules.mainBalance(user.data()?['wallet_amount']);
        final String? refused = MainWalletRules.refusal(m, mainBefore: before, finance: account.data());
        if (refused != null) throw FinanceException(refused);
        final writes = MainWalletRules.writes(
          uid: uid,
          regionId: region,
          moveId: moveId,
          m: m,
          walletId: wallet.id,
          walletExists: account.exists,
          mainBefore: before,
        );
        FinanceLedger.applyTx(t, writes, db: _db);
        return {
          'reference': writes.firstWhere((w) => w.path == path).data['reference'],
          'mainAfter': MainWalletRules.mainAfter(m, before),
        };
      }, db: _db);
    } on FinanceException {
      // A clear refusal: nothing was written.
      rethrow;
    } catch (e) {
      // The answer was lost: the move may be made. Read it back.
      final made = await _made(path, uid);
      if (made == null) throw FinancePaymentService.mapError(e);
      done = {...made, 'already': true};
    }
    final double? after = (done['mainAfter'] as num?)?.toDouble();
    if (after != null && Constant.userModel?.id == uid) Constant.userModel!.walletAmount = after;
    return {'status': 'succeeded', 'reference': done['reference'] ?? '', 'moveId': moveId, 'mainAfter': ?after};
  }

  /// The move at [path] when it was made by [uid], else null.
  static Future<Map<String, dynamic>?> _made(String path, String uid) async {
    try {
      final snap = await _db.doc(path).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      final data = snap.data();
      return snap.exists && data != null && data['userId'] == uid ? data : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _platformExists(String currency) async {
    try {
      return await FinanceLedger.exists(FinanceLedger.platformId(currency), db: _db);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return true;
      rethrow;
    }
  }
}
