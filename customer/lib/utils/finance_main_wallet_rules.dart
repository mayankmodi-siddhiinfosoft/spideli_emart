/// Spideli Finance F6 (APP-SPEC-F6-MAIN-WALLET-TRANSFER, 17 Nov 2026):
/// moving money between the customer's two own wallets, the main wallet
/// (`users/{uid}.wallet_amount`, a number in the currency's main unit) and
/// the Finance wallet (`financial_accounts/wallet_{uid}_{CUR}`, integer
/// minor units). No fee; limits per region and per direction in
/// `finance_settings/{regionId}_wallet.mainWallet`. Everything here is
/// data (unit tested in test/finance_main_wallet_test.dart); the service
/// writes it in one transaction (FinanceMainWalletService).
library;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_security_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';

/// The two directions of a move, as `wallet_moves.direction` stores them.
enum MainWalletDirection {
  /// Main wallet -> Finance wallet (`main_wallet_in`).
  toFinance('toFinance', 'main_wallet_in'),

  /// Finance wallet -> main wallet (`main_wallet_out`).
  toMain('toMain', 'main_wallet_out');

  const MainWalletDirection(this.key, this.ledgerType);

  /// `toFinance` / `toMain`.
  final String key;

  /// The ledger posting's type.
  final String ledgerType;

  static MainWalletDirection? of(String? key) => values.where((d) => d.key == key).firstOrNull;
}

/// One direction of `mainWallet`: offered or not, and its limits (minor
/// units per currency; a missing currency has no limit on that side).
class MainWalletMoveConfig {
  final bool enabled;
  final WalletLimits limits;

  const MainWalletMoveConfig({required this.enabled, this.limits = const WalletLimits()});

  static const MainWalletMoveConfig off = MainWalletMoveConfig(enabled: false);

  static MainWalletMoveConfig parse(dynamic raw) {
    if (raw is! Map) return off;
    final m = Map<String, dynamic>.from(raw);
    return MainWalletMoveConfig(enabled: m['enabled'] == true, limits: WalletLimits.parse(m));
  }
}

/// `finance_settings/{regionId}_wallet.mainWallet` (admin: Finance >
/// Settings > Wallet). A direction missing or not `enabled` is not offered.
class MainWalletConfig {
  final MainWalletMoveConfig toFinance;
  final MainWalletMoveConfig toMain;

  const MainWalletConfig({this.toFinance = MainWalletMoveConfig.off, this.toMain = MainWalletMoveConfig.off});

  static const MainWalletConfig none = MainWalletConfig();

  /// From the whole wallet settings document (null: nothing offered).
  static MainWalletConfig parse(Map<String, dynamic>? walletSettings) {
    final raw = walletSettings?['mainWallet'];
    if (raw is! Map) return none;
    return MainWalletConfig(toFinance: MainWalletMoveConfig.parse(raw['toFinance']), toMain: MainWalletMoveConfig.parse(raw['toMain']));
  }

  MainWalletMoveConfig of(MainWalletDirection d) => d == MainWalletDirection.toFinance ? toFinance : toMain;

  bool get any => toFinance.enabled || toMain.enabled;
}

/// What the customer may do right now: the region and currency of the move,
/// and the directions offered there.
class MainWalletOffer {
  final String regionId;

  /// The Finance region's currency, which is also the main wallet's.
  final String currency;
  final MainWalletConfig config;

  const MainWalletOffer({required this.regionId, required this.currency, required this.config});

  bool offers(MainWalletDirection d) => config.of(d).enabled;

  List<MainWalletDirection> get directions => [for (final d in MainWalletDirection.values) if (offers(d)) d];
}

/// The figures of one move.
class MainWalletMove {
  final MainWalletDirection direction;
  final String currency;

  /// Integer minor units (the Finance side).
  final int amount;

  /// The same amount in the main unit (the main wallet side).
  final double mainAmount;

  const MainWalletMove({required this.direction, required this.currency, required this.amount, required this.mainAmount});
}

/// The move's checks and writes (spec F6 section 3).
abstract final class MainWalletRules {
  static const String collection = 'wallet_moves';

  /// The main wallet history's payment method and notes.
  static const String paymentMethod = 'Spideli Finance';
  static const String noteToFinance = 'To Spideli Finance';
  static const String noteFromFinance = 'From Spideli Finance';

  /// 10^decimals(CUR).
  static int unit(String currency) {
    int u = 1;
    for (int i = 0; i < FinanceMoney.exponent(currency); i++) {
      u *= 10;
    }
    return u;
  }

  /// [minor] in the main unit: 5000 XAF -> 5000, 1050 INR -> 10.5.
  static double major(int minor, String currency) => minor / unit(currency);

  /// [value] (main unit) in minor units, rounded: 10.5 INR -> 1050.
  static int minorOf(num value, String currency) => (value * unit(currency)).round();

  /// A main balance in minor units, never rounded up (what can be moved):
  /// 9,999.6 XAF -> 9,999.
  static int movableMinor(num value, String currency) => (value * unit(currency) + 0.000001).floor();

  /// A main wallet balance as stored: a number, or text from an older
  /// writer; anything else (missing) is 0.
  static double mainBalance(Object? walletAmount) =>
      walletAmount is num ? walletAmount.toDouble() : (double.tryParse('${walletAmount ?? ''}') ?? 0);

  /// [value] rounded to 2 decimals, as the main wallet keeps it.
  static double round2(num value) => (value * 100).round() / 100;

  /// Whether a main wallet of [balance] holds [mainAmount] (main units,
  /// compared as numbers, as the security rules compare them: 10.499 does
  /// not hold 10.50).
  static bool holds(double balance, double mainAmount) => balance >= mainAmount - 0.000001;

  /// When the move is offered at all (spec section 2): Finance is open in a
  /// region offering it ([regionId] non-null), the main wallet is shown in
  /// that region's currency ([appCurrency] == [regionCurrency]: there is no
  /// conversion between the two wallets), the customer is not restricted for
  /// the wallet ([profile] = `users/{uid}`), and a direction is enabled.
  static MainWalletOffer? offer({
    required String? regionId,
    required String? regionCurrency,
    required String? appCurrency,
    required Map<String, dynamic>? profile,
    required Map<String, dynamic>? walletSettings,
  }) {
    if (regionId == null || regionId.isEmpty) return null;
    final String cur = (regionCurrency ?? '').trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(cur)) return null;
    if ((appCurrency ?? '').trim().toUpperCase() != cur) return null;
    if (FinanceRestriction.blocks(profile, 'wallet')) return null;
    final config = MainWalletConfig.parse(walletSettings);
    if (!config.any) return null;
    return MainWalletOffer(regionId: regionId, currency: cur, config: config);
  }

  /// What is wrong with moving [amount] (minor units) [d], or null: the
  /// limits of the settings, then what each side holds (null: not known yet).
  /// Returns `(key, amount)`: the translation key and the limit it names.
  static ({String key, int? limit})? problem({
    required MainWalletDirection d,
    required MainWalletConfig config,
    required String currency,
    required int? amount,
    double? mainBalance,
    int? financeBalance,
  }) {
    final c = config.of(d);
    if (!c.enabled) return (key: 'This service is not available right now.', limit: null);
    if (amount == null || amount <= 0) return (key: 'Enter a valid amount.', limit: null);
    final int? min = c.limits.min[currency];
    if (min != null && amount < min) return (key: 'The smallest amount is', limit: min);
    final int? max = c.limits.max[currency];
    if (max != null && amount > max) return (key: 'The largest amount is', limit: max);
    if (d == MainWalletDirection.toFinance && mainBalance != null && !holds(mainBalance, major(amount, currency))) {
      return (key: 'Not enough money in your main wallet', limit: null);
    }
    if (d == MainWalletDirection.toMain && financeBalance != null && financeBalance < amount) {
      return (key: 'Not enough money in your Finance wallet', limit: null);
    }
    return null;
  }

  /// The move of [amount] minor units in [currency].
  static MainWalletMove move(MainWalletDirection d, String currency, int amount) =>
      MainWalletMove(direction: d, currency: currency, amount: amount, mainAmount: major(amount, currency));

  /// The main wallet after [m] from [before] (rounded to 2 decimals).
  static double mainAfter(MainWalletMove m, double before) =>
      round2(m.direction == MainWalletDirection.toFinance ? before - m.mainAmount : before + m.mainAmount);

  /// The checks that need the data read in the transaction (spec section
  /// 3, "Checks"): the refusal reason, or null. [finance] is the Finance
  /// wallet read (null: it does not exist yet).
  static String? refusal(MainWalletMove m, {required double mainBefore, required Map<String, dynamic>? finance}) {
    // A Finance wallet that exists but is not active (frozen, closed) takes
    // no money in and gives none out.
    if (finance != null && finance['status'] != 'active') return 'finance_wallet_inactive';
    if (m.direction == MainWalletDirection.toFinance) {
      return holds(mainBefore, m.mainAmount) ? null : 'main_wallet_insufficient';
    }
    if (finance == null) return 'finance_wallet_insufficient';
    final Object? b = finance['balance'];
    final int balance = b is num ? b.toInt() : (num.tryParse('${b ?? ''}')?.toInt() ?? 0);
    return balance < m.amount ? 'finance_wallet_insufficient' : null;
  }

  /// Every write of [m] (spec section 3), in one transaction: the ledger
  /// posting and the two account balances (the Finance wallet created by a
  /// first move in), the move, the main history record, and the new main
  /// wallet. [walletId] is the customer's Finance wallet in the currency
  /// ([walletExists]: whether it exists).
  static List<FinanceWrite> writes({
    required String uid,
    required String regionId,
    required String moveId,
    required MainWalletMove m,
    required String walletId,
    required bool walletExists,
    required double mainBefore,
    String? txId,
    String? reference,
  }) {
    final bool toFinance = m.direction == MainWalletDirection.toFinance;
    final String platform = FinanceLedger.platformId(m.currency);
    final posting = FinanceLedger.plan(
      type: m.direction.ledgerType,
      currency: m.currency,
      from: toFinance ? platform : walletId,
      to: toFinance ? walletId : platform,
      amount: m.amount,
      newAccounts: toFinance && !walletExists ? {walletId: FinanceLedger.walletFields(uid, m.currency)} : const {},
      userIds: [uid],
      sourceKind: collection,
      sourceId: moveId,
      createdBy: uid,
      funding: const FinanceFunding.mainWallet(),
      description: toFinance ? 'Main wallet to Finance' : 'Finance to main wallet',
      txId: txId,
      reference: reference,
    );
    final List<FinanceWrite> ledger = [
      for (final w in posting.writes)
        w.path == 'ledger_transactions/${posting.txId}' ? FinanceWrite(w.path, w.op, {...w.data, 'regionId': regionId}) : w,
    ];
    return [
      ...ledger,
      FinanceWrite('$collection/$moveId', 'create', {
        'id': moveId,
        'userId': uid,
        'regionId': regionId,
        'currency': m.currency,
        'direction': m.direction.key,
        'amount': m.amount,
        'mainAmount': m.mainAmount,
        'ledgerTxId': posting.txId,
        'reference': posting.reference,
        'mainWalletRecordId': moveId,
        'status': 'completed',
        'createdAt': FieldValue.serverTimestamp(),
      }),
      FinanceWrite('wallet/$moveId', 'create', {
        'id': moveId,
        'amount': m.mainAmount,
        'date': FieldValue.serverTimestamp(),
        'isTopUp': !toFinance,
        'order_id': '',
        'payment_method': paymentMethod,
        'payment_status': 'success',
        'transactionUser': 'user',
        'user_id': uid,
        'note': toFinance ? noteToFinance : noteFromFinance,
        // The history shows it in the region's currency (WalletController.currencyFor).
        'regionId': regionId,
      }),
      // The move this change of the main wallet pays for (the rules accept
      // one move per change).
      FinanceWrite('users/$uid', 'update', {'wallet_amount': mainAfter(m, mainBefore), 'lastWalletMoveId': moveId}),
    ];
  }
}
