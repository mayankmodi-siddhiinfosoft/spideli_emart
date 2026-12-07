import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/utils/transaction_guard.dart';

/// How a money movement is funded: the user's Spideli Finance wallet, a
/// payment a gateway has just taken (Stripe, PayPal, Flutterwave, Orange
/// Money…: the app's own gateways, `settings/*`, per region), or the
/// customer's main Spideli wallet (`users/{uid}.wallet_amount`, F6).
class FinanceFunding {
  /// `wallet`, `main_wallet`, or the gateway key (`stripe`, `paypal`, `flutterwave`…).
  final String method;

  /// The gateway's transaction id (gateway funding only).
  final String? reference;

  const FinanceFunding.wallet()
      : method = 'wallet',
        reference = null;

  const FinanceFunding.gateway(this.method, this.reference);

  /// F6: money moved between the main wallet and the Finance wallet.
  const FinanceFunding.mainWallet()
      : method = 'main_wallet',
        reference = null;

  /// F17: one of the customer's wallet pockets pays
  /// (`financial_accounts/pocket_{pocketId}`), posted like the wallet
  /// (`funding: wallet`); the request records which pocket (`fundingSource`).
  const FinanceFunding.pocket(String pocketId)
      : method = 'pocket',
        reference = pocketId;

  bool get isWallet => method == 'wallet';

  bool get isMainWallet => method == 'main_wallet';

  bool get isPocket => method == 'pocket';

  /// The customer's own Finance money pays: the wallet or one of its
  /// pockets (no gateway, no deposit first).
  bool get isWalletMoney => isWallet || isPocket;

  /// The pocket that pays (F17), or null.
  String? get pocketId => isPocket ? reference : null;

  /// A payment a gateway has just taken (it has a receipt).
  bool get isGateway => !isWallet && !isMainWallet && !isPocket;

  /// The posting's `funding` field: `wallet` (a pocket too), `main_wallet` or `gateway`.
  String get kind => isWalletMoney ? 'wallet' : (isMainWallet ? 'main_wallet' : 'gateway');

  /// The `payment_receipts` id of a gateway payment: one posting per payment.
  String? get receiptId => !isGateway || (reference ?? '').isEmpty ? null : '${method}_$reference'.replaceAll('/', '_');

  /// The funding as the pay sheet tells them apart (a pocket by its id).
  Map<String, dynamic> toMap() => {'method': method, if (reference != null) 'reference': reference};

  /// What a request key tells apart (FinanceRequestKeys): each gateway
  /// payment is its own request, but the customer's own money is one source
  /// (F17): a retry after a lost answer from another pocket, or from the
  /// wallet, finds the request the first try made instead of paying again.
  String get intentKey => isWalletMoney ? 'wallet:' : '$method:${reference ?? ''}';

  /// [intentKey] as the `{method, number}` map FinanceRequestKeys.send takes.
  Map<String, dynamic> get intentMap => isWalletMoney ? const {'method': 'wallet', 'number': ''} : {'method': method, 'number': reference ?? ''};

  /// The funding as a request records it: a pocket pays as the wallet (its
  /// `fundingSource` names the pocket; the rules accept no other method).
  Map<String, dynamic> get recordMap => isPocket ? const {'method': 'wallet'} : toMap();

  @override
  String toString() => isWallet ? 'wallet' : '$method:$reference';
}

/// One write of a batch, as data (testable without Firestore).
class FinanceWrite {
  final String path;

  /// `create` (set of a new document), `update` (fields of an existing one),
  /// `merge` (set with merge) or `delete`.
  final String op;
  final Map<String, dynamic> data;

  const FinanceWrite(this.path, this.op, this.data);

  @override
  String toString() => '$op $path $data';
}

/// The result of a posting: its transaction id, reference and writes.
class FinancePosting {
  final String txId;
  final String reference;
  final List<FinanceWrite> writes;

  const FinancePosting(this.txId, this.reference, this.writes);
}

/// The money of Spideli Finance (.claude/FINANCE-DIRECT-FIRESTORE.md section 2):
/// accounts in `financial_accounts` and double-entry postings in
/// `ledger_transactions`. Every balance change is a posting of 2 lines
/// (debit -> credit) or 3 (plus a fee credited to the platform account),
/// written in ONE batch with the balance of each account it touches; the
/// security rules check that the lines balance and match the accounts.
abstract final class FinanceLedger {
  static String walletId(String uid, String currency) => 'wallet_${uid}_$currency';
  static String platformId(String currency) => 'platform_$currency';
  static String goalAccountId(String goalId) => 'goal_$goalId';
  static String tontineAccountId(String tontineId) => 'tontine_$tontineId';
  static String loanAccountId(String loanId) => 'loan_$loanId';

  /// F17: a wallet pocket's own account (`wallet_pockets/{pocketId}` holds its name).
  static String pocketAccountId(String pocketId) => 'pocket_$pocketId';

  static final Random _random = Random.secure();
  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String _code(int n) => List.generate(n, (_) => _alphabet[_random.nextInt(_alphabet.length)]).join();

  /// A ledger transaction id: unique, sortable by time.
  static String newTxId([DateTime? now]) => 'tx_${(now ?? DateTime.now()).millisecondsSinceEpoch}_${_code(8)}';

  /// A reference shown to users and support: `SPF-261014-7K2Q9A`.
  static String newReference([DateTime? now]) {
    final d = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'SPF-${two(d.year % 100)}${two(d.month)}${two(d.day)}-${_code(6)}';
  }

  /// The fields of a new account (balance and ledger fields are added by the
  /// posting that creates it).
  static Map<String, dynamic> walletFields(String uid, String currency) => {'kind': 'wallet', 'userId': uid, 'currency': currency};

  static Map<String, dynamic> poolFields(String kind, String refId, String currency, {List<String> memberIds = const []}) =>
      {'kind': kind, 'refId': refId, 'currency': currency, if (memberIds.isNotEmpty) 'memberIds': memberIds};

  /// The writes of a posting of [amount] from [from] to [to], plus [fee]
  /// to the platform account (never on a gateway-funded posting: the
  /// gateway took the fee with the payment). Accounts listed in
  /// [newAccounts] (id -> fields) are created by this posting, which must
  /// then credit them.
  static FinancePosting plan({
    required String type,
    required String currency,
    required String from,
    required String to,
    required int amount,
    int fee = 0,
    Map<String, Map<String, dynamic>> newAccounts = const {},
    required List<String> userIds,
    required String sourceKind,
    required String sourceId,
    required String createdBy,
    FinanceFunding funding = const FinanceFunding.wallet(),
    String description = '',
    String? txId,
    String? reference,
  }) {
    assert(amount > 0, 'a posting moves a positive amount');
    assert(from != to, 'a posting moves money between two accounts');
    final String id = txId ?? newTxId();
    final String ref = reference ?? newReference();
    final String platform = platformId(currency);
    final bool feeLine = fee > 0 && from != platform && to != platform;
    final int debit = amount + (feeLine ? fee : 0);
    final lines = <Map<String, dynamic>>[
      {'accountId': from, 'direction': 'debit', 'amount': debit},
      {'accountId': to, 'direction': 'credit', 'amount': amount},
      if (feeLine) {'accountId': platform, 'direction': 'credit', 'amount': fee},
    ];
    final writes = <FinanceWrite>[
      FinanceWrite('ledger_transactions/$id', 'create', {
        'id': id,
        'type': type,
        'status': 'posted',
        'reference': ref,
        'currency': currency,
        'lines': lines,
        'userIds': userIds.toSet().toList(),
        'accountIds': [for (final l in lines) l['accountId']],
        'source': {'kind': sourceKind, 'id': sourceId},
        'funding': funding.kind,
        if (funding.isGateway) 'gateway': funding.toMap(),
        'description': description,
        'createdBy': createdBy,
        'createdAt': FieldValue.serverTimestamp(),
      }),
    ];
    for (final l in lines) {
      final String account = l['accountId'] as String;
      final int delta = l['direction'] == 'debit' ? -(l['amount'] as int) : l['amount'] as int;
      final Map<String, dynamic>? create = newAccounts[account];
      if (create != null) {
        assert(delta > 0, 'a new account starts with a credit');
        writes.add(FinanceWrite('financial_accounts/$account', 'create', {
          ...create,
          'id': account,
          'currency': currency,
          'balance': delta,
          'normalSide': 'credit',
          'status': 'active',
          'lastTxId': id,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }));
      } else {
        writes.add(FinanceWrite('financial_accounts/$account', 'update', {
          'balance': FieldValue.increment(delta),
          'lastTxId': id,
          'updatedAt': FieldValue.serverTimestamp(),
        }));
      }
    }
    final String? receipt = funding.receiptId;
    if (receipt != null) {
      writes.add(FinanceWrite('payment_receipts/$receipt', 'create', {
        'method': funding.method,
        'reference': funding.reference,
        'txId': id,
        // What the gateway charged: the amount and any fee.
        'amount': amount + fee,
        'currency': currency,
        'userId': createdBy,
        'verified': false,
        'createdAt': FieldValue.serverTimestamp(),
      }));
    }
    return FinancePosting(id, ref, writes);
  }

  /// How long a Finance step may wait for the server (spec F27).
  static const Duration limit = TransactionGuard.firestoreLimit;

  /// How long one read before a step may take: on a connection that lets
  /// nothing through, a read without a limit never ends.
  static const Duration readLimit = Duration(seconds: 10);

  /// Adds [writes] to the transaction [t]: they reach the server together
  /// or not at all, and are never queued offline (see [commit]).
  static void applyTx(Transaction t, Iterable<FinanceWrite> writes, {FirebaseFirestore? db}) {
    final store = db ?? FirebaseFirestore.instance;
    for (final w in writes) {
      final ref = store.doc(w.path);
      switch (w.op) {
        case 'create':
          t.set(ref, w.data);
        case 'update':
          t.update(ref, w.data);
        case 'delete':
          t.delete(ref);
        default:
          t.set(ref, w.data, SetOptions(merge: true));
      }
    }
  }

  /// Runs [body] as a transaction that ends within [limit], whatever the
  /// connection does (the SDK's own time limit does not bound the commit).
  static Future<T> transaction<T>(Future<T> Function(Transaction t) body, {FirebaseFirestore? db, int maxAttempts = 3}) {
    final store = db ?? FirebaseFirestore.instance;
    final clock = Stopwatch()..start();
    return store.runTransaction<T>((t) async {
      // An attempt that starts after the caller was told writes nothing.
      if (clock.elapsed >= limit) throw TimeoutException('finance transaction', limit);
      return body(t);
    }, timeout: limit, maxAttempts: maxAttempts).timeout(limit);
  }

  /// Commits [writes] all or nothing, ONLINE ONLY. A batch would be queued
  /// by Firestore when the device is offline and sent later, after the app
  /// had said the payment failed (money moved behind the customer's back);
  /// a transaction is never queued: it reaches the server within [limit]
  /// or fails. An attempt that may have reached the server is settled by the
  /// caller's retry, which reads the request back (never paid twice).
  static Future<void> commit(Iterable<FinanceWrite> writes, {FirebaseFirestore? db}) {
    final list = writes.toList();
    return transaction<void>((t) async => applyTx(t, list, db: db), db: db, maxAttempts: 1);
  }

  static void apply(WriteBatch batch, Iterable<FinanceWrite> writes, {FirebaseFirestore? db}) {
    final store = db ?? FirebaseFirestore.instance;
    for (final w in writes) {
      final ref = store.doc(w.path);
      switch (w.op) {
        case 'create':
          batch.set(ref, w.data);
        case 'update':
          batch.update(ref, w.data);
        case 'delete':
          batch.delete(ref);
        default:
          batch.set(ref, w.data, SetOptions(merge: true));
      }
    }
  }

  /// [writes] of one posting as the guard keeps them on the device (F27):
  /// the balances as increments, everything else as it is.
  static List<GuardWrite> guardWrites(List<FinanceWrite> writes) {
    final deltas = <String, int>{};
    for (final w in writes) {
      if (!w.path.startsWith('ledger_transactions/')) continue;
      for (final l in w.data['lines'] as List) {
        final String account = 'financial_accounts/${(l as Map)['accountId']}';
        deltas[account] = (deltas[account] ?? 0) + (l['direction'] == 'debit' ? -(l['amount'] as int) : l['amount'] as int);
      }
    }
    return [
      for (final w in writes)
        if (w.op == 'update' && w.path.startsWith('financial_accounts/'))
          GuardWrite.update(w.path, {...w.data}..remove('balance'), increments: {'balance': deltas[w.path]!})
        else if (w.op == 'update')
          GuardWrite.update(w.path, w.data)
        else
          GuardWrite.set(w.path, w.data),
    ];
  }

  /// The user's wallet in [currency]: an older active wallet of the user in
  /// that currency keeps its id; else `wallet_{uid}_{CUR}` (created by its
  /// first credit). [balance] is 0 for a wallet that does not exist yet.
  static Future<({String id, bool exists, int balance})> wallet(String uid, String currency, {FirebaseFirestore? db}) async {
    final store = db ?? FirebaseFirestore.instance;
    final String standard = walletId(uid, currency);
    final own = await store.collection('financial_accounts').where('userId', isEqualTo: uid).get().timeout(readLimit);
    QueryDocumentSnapshot<Map<String, dynamic>>? found;
    for (final d in own.docs) {
      final m = d.data();
      if (m['currency'] == currency && (m['kind'] ?? 'wallet') == 'wallet' && m['status'] == 'active') {
        if (d.id == standard || found == null) found = d;
      }
    }
    if (found == null) return (id: standard, exists: false, balance: 0);
    // A balance saved as text (a hand edit) still reads as a number.
    final Object? balance = found.data()['balance'];
    return (id: found.id, exists: true, balance: balance is num ? balance.toInt() : (num.tryParse('${balance ?? ''}')?.toInt() ?? 0));
  }

  /// Whether the account [id] exists.
  static Future<bool> exists(String id, {FirebaseFirestore? db}) async => (await (db ?? FirebaseFirestore.instance).doc('financial_accounts/$id').get().timeout(readLimit)).exists;
}
