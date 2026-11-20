/// Spideli Finance F17 (APP-SPEC-F17-WALLET-POCKETS, 18 Nov 2026): wallet
/// pockets, named parts of the customer's Finance wallet in one currency
/// ("Rent", "School fees"). A pocket is a real ledger account,
/// `financial_accounts/pocket_{id}` (kind `pocket`, the customer's
/// `userId`), named by `wallet_pockets/{id}` (name, purpose, status: never
/// a balance). Money moves wallet -> pocket (`pocket_in`) and back
/// (`pocket_out`), each its own posting; a pocket can also pay what the
/// wallet pays (transfers, bills, loans, investments...), the request then
/// recording `fundingSource`. Closing sends what is left back to the wallet
/// in the same write. Settings per region:
/// `finance_settings/{regionId}_wallet.pockets`. Everything here is data
/// (unit tested in test/finance_pockets_test.dart); FinancePocketService
/// writes it.
library;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_wallet_rules.dart';

int _int(dynamic v) => v is num ? v.toInt() : (num.tryParse('${v ?? ''}')?.toInt() ?? 0);

/// Amounts per currency above 0 (minor units).
Map<String, int> _amounts(dynamic v) {
  if (v is! Map) return const {};
  return {
    for (final e in v.entries)
      if (_int(e.value) > 0) e.key.toString(): _int(e.value),
  };
}

/// `finance_settings/{regionId}_wallet.pockets` (admin: Finance > Settings >
/// Wallet, "Wallet pockets"). Off when missing or not `enabled`.
class PocketsConfig {
  final bool enabled;

  /// The most active pockets a customer may have; null: no limit (the admin
  /// left it blank). A setting without the field has the spec's default, 10.
  final int? maxPockets;

  /// What one move to or from a pocket may be (`minTransfer` / `maxTransfer`,
  /// minor units per currency; a currency without one has no limit there).
  /// Closing a pocket sends back whatever it holds, whatever these say.
  final WalletLimits limits;

  const PocketsConfig({required this.enabled, this.maxPockets = defaultMax, this.limits = const WalletLimits()});

  static const int defaultMax = 10;

  static const PocketsConfig off = PocketsConfig(enabled: false);

  /// From the whole wallet settings document.
  static PocketsConfig parse(Map<String, dynamic>? walletSettings) {
    final raw = walletSettings?['pockets'];
    if (raw is! Map) return off;
    final m = Map<String, dynamic>.from(raw);
    final int n = _int(m['maxPockets']);
    return PocketsConfig(
      enabled: m['enabled'] == true,
      maxPockets: !m.containsKey('maxPockets') ? defaultMax : (n >= 1 ? n : null),
      limits: WalletLimits(min: _amounts(m['minTransfer']), max: _amounts(m['maxTransfer'])),
    );
  }

  /// Whether one more pocket may be created next to [active] ones.
  bool allowsAnother(int active) => enabled && (maxPockets == null || active < maxPockets!);
}

/// A pocket as the app shows it: its name (`wallet_pockets/{id}`) and its
/// account (`financial_accounts/pocket_{id}`: currency, balance, status).
class WalletPocket {
  final String id;
  final String name;
  final String? purpose;
  final String regionId;

  /// The name document's status: `active` | `closed`.
  final String status;
  final String currency;

  /// Minor units, from the account (never stored on the name document).
  final int balance;

  /// The account's status: `active` | `closed`.
  final String accountStatus;
  final DateTime? createdAt;

  const WalletPocket({
    required this.id,
    required this.name,
    this.purpose,
    this.regionId = '',
    required this.status,
    required this.currency,
    required this.balance,
    required this.accountStatus,
    this.createdAt,
  });

  String get accountId => FinanceLedger.pocketAccountId(id);

  bool get isActive => status == 'active' && accountStatus == 'active';

  /// The customer's pockets: each pocket account of [accounts] (the user's
  /// `financial_accounts`, kind `pocket`) with its name from [names] (their
  /// `wallet_pockets`). An account is never hidden for a missing name (the
  /// money stays visible); a name without its account is no pocket. Active
  /// pockets first, then by creation.
  static List<WalletPocket> join(List<Map<String, dynamic>> names, List<Map<String, dynamic>> accounts) {
    final byId = {for (final n in names) (n['id'] ?? '').toString(): n};
    final list = <WalletPocket>[];
    for (final a in accounts) {
      if (a['kind'] != 'pocket') continue;
      final String accountId = (a['id'] ?? '').toString();
      if (!accountId.startsWith('pocket_')) continue;
      final String id = accountId.substring('pocket_'.length);
      final n = byId[id];
      final Object? created = n?['createdAt'] ?? a['createdAt'];
      list.add(WalletPocket(
        id: id,
        name: (n?['name'] ?? '').toString().trim(),
        purpose: (n?['purpose'] ?? '').toString().trim().isEmpty ? null : n!['purpose'].toString().trim(),
        regionId: (n?['regionId'] ?? '').toString(),
        status: (n?['status'] ?? a['status'] ?? '').toString(),
        currency: (a['currency'] ?? '').toString(),
        balance: _int(a['balance']),
        accountStatus: (a['status'] ?? '').toString(),
        createdAt: created is Timestamp ? created.toDate() : (created is DateTime ? created : null),
      ));
    }
    list.sort((x, y) {
      if (x.isActive != y.isActive) return x.isActive ? -1 : 1;
      final DateTime a = x.createdAt ?? DateTime(2100), b = y.createdAt ?? DateTime(2100);
      final int c = a.compareTo(b);
      return c != 0 ? c : x.id.compareTo(y.id);
    });
    return list;
  }

  /// The active ones in [currency] (what can pay, or take money, in it).
  static List<WalletPocket> activeIn(List<WalletPocket> pockets, String currency) =>
      [for (final p in pockets) if (p.isActive && p.currency == currency) p];

  /// What the active ones of [pockets] hold, per currency.
  static Map<String, int> totals(List<WalletPocket> pockets) {
    final out = <String, int>{};
    for (final p in pockets) {
      if (p.isActive) out[p.currency] = (out[p.currency] ?? 0) + p.balance;
    }
    return out;
  }
}

/// A move between the wallet and a pocket.
enum PocketDirection {
  /// Wallet -> pocket (`pocket_in`).
  toPocket('pocket_in'),

  /// Pocket -> wallet (`pocket_out`).
  toWallet('pocket_out');

  const PocketDirection(this.ledgerType);

  final String ledgerType;
}

/// The checks and writes of pockets (spec sections 4 to 7).
abstract final class PocketRules {
  static const String collection = 'wallet_pockets';

  /// The longest name and purpose the app saves (the rules take 60).
  static const int nameMax = 40;
  static const int purposeMax = 60;

  /// The ledger types of the moves (shown as moves, neither in nor out).
  static const Set<String> moveTypes = {'pocket_in', 'pocket_out'};

  /// A pocket's id, tied to its owner (the rules check the prefix) and made
  /// from the request key of its creation: a retried create finds the pocket
  /// instead of making a second one.
  static String newId(String uid, String requestKey) => 'pkt_${uid}_${requestKey.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}';

  /// [raw] as saved: trimmed, inner spaces as one; null when empty or longer than [nameMax].
  static String? cleanName(String raw) {
    final String s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    return s.isEmpty || s.length > nameMax ? null : s;
  }

  /// An optional purpose as saved, or null.
  static String? cleanPurpose(String? raw) {
    final String s = (raw ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    return s.isEmpty ? null : (s.length > purposeMax ? s.substring(0, purposeMax) : s);
  }

  /// The name of the pocket a request was paid from (its `fundingSource`):
  /// '' when it has none, null when the wallet or a gateway paid.
  static String? paidFrom(Map<String, dynamic> record) {
    final Object? s = record['fundingSource'];
    if (s is! Map || s['type'] != 'pocket') return null;
    return (s['pocketName'] ?? '').toString().trim();
  }

  /// What a request paid from the pocket records (spec section 6).
  static Map<String, dynamic> fundingSource(String pocketId, String pocketName) =>
      {'type': 'pocket', 'pocketId': pocketId, 'pocketName': pocketName, 'accountId': FinanceLedger.pocketAccountId(pocketId)};

  /// The posting's description, kept in English as the admin's ledger shows
  /// it (the app shows the pocket's name in the customer's language).
  static String description(PocketDirection d, String name) => d == PocketDirection.toPocket ? 'Transfer to pocket: $name' : 'Transfer from pocket: $name';

  /// The writes of a new pocket, together (spec section 4): its name and its
  /// empty account in [currency]. [regionId] is the customer's Finance region.
  static List<FinanceWrite> create({
    required String uid,
    required String regionId,
    required String pocketId,
    required String name,
    String? purpose,
    required String currency,
  }) =>
      [
        FinanceWrite('$collection/$pocketId', 'create', {
          'id': pocketId,
          'userId': uid,
          'regionId': regionId,
          'name': name,
          'purpose': purpose,
          'status': 'active',
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
        FinanceWrite('financial_accounts/${FinanceLedger.pocketAccountId(pocketId)}', 'create', {
          'id': FinanceLedger.pocketAccountId(pocketId),
          'kind': 'pocket',
          'userId': uid,
          'currency': currency,
          'balance': 0,
          'normalSide': 'credit',
          'status': 'active',
          'lastTxId': null,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      ];

  /// What is wrong with moving [amount] (minor units) [d], or null: the
  /// switch (moving in only: money can always come back), the limits, then
  /// what the side it leaves holds (null: not known yet). Returns the
  /// translation key and the limit it names.
  static ({String key, int? limit})? moveProblem({
    required PocketDirection d,
    required PocketsConfig config,
    required String currency,
    required int? amount,
    int? walletBalance,
    int? pocketBalance,
  }) {
    if (d == PocketDirection.toPocket && !config.enabled) return (key: 'This service is not available right now.', limit: null);
    if (amount == null || amount <= 0) return (key: 'Enter a valid amount.', limit: null);
    final int? min = config.limits.min[currency];
    if (min != null && amount < min) return (key: 'The smallest amount is', limit: min);
    final int? max = config.limits.max[currency];
    if (max != null && amount > max) return (key: 'The largest amount is', limit: max);
    if (d == PocketDirection.toPocket && walletBalance != null && walletBalance < amount) {
      return (key: 'Not enough money in your Finance wallet', limit: null);
    }
    if (d == PocketDirection.toWallet && pocketBalance != null && pocketBalance < amount) return (key: 'Not enough money in this pocket', limit: null);
    return null;
  }

  /// Whether [account] (`financial_accounts/pocket_{id}`) and [name]
  /// (`wallet_pockets/{id}`) are an active pocket of [uid] in [currency].
  static bool usable(String uid, String currency, Map<String, dynamic>? account, Map<String, dynamic>? name) =>
      account != null &&
      account['kind'] == 'pocket' &&
      account['userId'] == uid &&
      account['status'] == 'active' &&
      account['currency'] == currency &&
      name != null &&
      name['userId'] == uid &&
      name['status'] == 'active';

  /// The checks on the data read in a move's transaction: the refusal
  /// reason, or null. [wallet] is the customer's wallet (null: none yet).
  static String? moveRefusal({
    required PocketDirection d,
    required int amount,
    required String uid,
    required String currency,
    required Map<String, dynamic>? wallet,
    required Map<String, dynamic>? account,
    required Map<String, dynamic>? name,
  }) {
    if (!usable(uid, currency, account, name)) return 'pocket_unavailable';
    // A wallet that exists but is not active (frozen, closed) takes no money in and gives none out.
    if (wallet != null && wallet['status'] != 'active') return 'finance_wallet_inactive';
    if (d == PocketDirection.toPocket) return wallet == null || _int(wallet['balance']) < amount ? 'finance_wallet_insufficient' : null;
    return _int(account!['balance']) < amount ? 'pocket_insufficient' : null;
  }

  /// The posting of [amount] between the wallet [walletId] and the pocket
  /// [pocketId], in [regionId] (the pocket's region). A wallet that does not
  /// exist yet ([walletExists] false) is created by a move out.
  static FinancePosting _posting({
    required String uid,
    required String regionId,
    required String pocketId,
    required String pocketName,
    required PocketDirection d,
    required String currency,
    required int amount,
    required String walletId,
    required bool walletExists,
    String? txId,
    String? reference,
  }) {
    final String pocket = FinanceLedger.pocketAccountId(pocketId);
    final bool toPocket = d == PocketDirection.toPocket;
    final posting = FinanceLedger.plan(
      type: d.ledgerType,
      currency: currency,
      from: toPocket ? walletId : pocket,
      to: toPocket ? pocket : walletId,
      amount: amount,
      newAccounts: !toPocket && !walletExists ? {walletId: FinanceLedger.walletFields(uid, currency)} : const {},
      userIds: [uid],
      sourceKind: collection,
      sourceId: pocketId,
      createdBy: uid,
      description: description(d, pocketName),
      txId: txId,
      reference: reference,
    );
    return FinancePosting(posting.txId, posting.reference, [
      for (final w in posting.writes)
        w.path == 'ledger_transactions/${posting.txId}' ? FinanceWrite(w.path, w.op, {...w.data, 'regionId': regionId}) : w,
    ]);
  }

  /// Every write of a move (spec section 5): the posting and the two
  /// accounts' balances, in one transaction.
  static FinancePosting move({
    required String uid,
    required String regionId,
    required String pocketId,
    required String pocketName,
    required PocketDirection d,
    required String currency,
    required int amount,
    required String walletId,
    bool walletExists = true,
    String? txId,
    String? reference,
  }) =>
      _posting(
        uid: uid,
        regionId: regionId,
        pocketId: pocketId,
        pocketName: pocketName,
        d: d,
        currency: currency,
        amount: amount,
        walletId: walletId,
        walletExists: walletExists,
        txId: txId,
        reference: reference,
      );

  /// The writes closing a pocket (spec section 7). What it holds
  /// ([balance]) goes back to the wallet by a `pocket_out` whose write of the
  /// pocket's account also closes it (an account is written once per batch);
  /// an empty pocket just closes. Then its name document closes. Returns the
  /// posting's id and reference (null for an empty pocket) and the writes.
  static ({String? txId, String? reference, List<FinanceWrite> writes}) close({
    required String uid,
    required String regionId,
    required String pocketId,
    required String pocketName,
    required String currency,
    required int balance,
    required String walletId,
    bool walletExists = true,
    String? txId,
    String? reference,
  }) {
    final String accountPath = 'financial_accounts/${FinanceLedger.pocketAccountId(pocketId)}';
    final FinanceWrite name = FinanceWrite('$collection/$pocketId', 'update', {'status': 'closed', 'updatedAt': FieldValue.serverTimestamp()});
    if (balance <= 0) {
      return (txId: null, reference: null, writes: [FinanceWrite(accountPath, 'update', {'status': 'closed', 'updatedAt': FieldValue.serverTimestamp()}), name]);
    }
    final posting = _posting(
      uid: uid,
      regionId: regionId,
      pocketId: pocketId,
      pocketName: pocketName,
      d: PocketDirection.toWallet,
      currency: currency,
      amount: balance,
      walletId: walletId,
      walletExists: walletExists,
      txId: txId,
      reference: reference,
    );
    return (
      txId: posting.txId,
      reference: posting.reference,
      writes: [
        for (final w in posting.writes) w.path == accountPath ? FinanceWrite(w.path, w.op, {...w.data, 'status': 'closed'}) : w,
        name,
      ],
    );
  }

  /// Why the pocket ([account] and [name]) cannot pay [total] in [currency]
  /// for [uid], or null.
  static String? payRefusal({required String uid, required String currency, required int total, required Map<String, dynamic>? account, required Map<String, dynamic>? name}) {
    if (!usable(uid, currency, account, name)) return 'pocket_unavailable';
    return _int(account!['balance']) < total ? 'pocket_insufficient' : null;
  }
}
