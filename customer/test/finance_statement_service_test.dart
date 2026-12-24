// F22 (client point 74, 22 Dec 2026) against a database: buying a month of
// older history for the statement and the history lists. One month is one
// guarded purchase from the Finance wallet to platform_{CUR}, with its
// statement_unlocks/{uid}_{CUR}_{YYYY-MM} record, never paid twice.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/finance_direct.dart';
import 'package:customer/service/finance_group_service.dart' show FinanceRequestKeys;
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_statement_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_statement_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [real], whose next transaction reaches the server but whose answer is
/// lost while [loseAnswer].
class _LossyDb extends Fake implements FirebaseFirestore {
  _LossyDb(this.real);

  final FakeFirebaseFirestore real;
  bool loseAnswer = false;
  int transactions = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    transactions++;
    final T r = await real.runTransaction(transactionHandler);
    await pumpEventQueue();
    if (loseAnswer) {
      loseAnswer = false;
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    return r;
  }
}

/// [real], whose `statement_unlocks` list is refused with [code], as the live
/// rules refuse it until `match /statement_unlocks` is published.
class _DeniedUnlocksDb extends Fake implements FirebaseFirestore {
  _DeniedUnlocksDb(this.real, this.code);

  final FakeFirebaseFirestore real;
  final String code;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => path == 'statement_unlocks' ? _DeniedCollection(code) : real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);
}

// ignore: subtype_of_sealed_class
class _DeniedCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  _DeniedCollection(this.code);

  final String code;

  @override
  dynamic noSuchMethod(Invocation i) => i.memberName == #where ? _DeniedQuery(code) : super.noSuchMethod(i);
}

// ignore: subtype_of_sealed_class
class _DeniedQuery extends Fake implements Query<Map<String, dynamic>> {
  _DeniedQuery(this.code);

  final String code;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async => throw FirebaseException(plugin: 'cloud_firestore', code: code);
}

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

const String _me = 'u1';
const String _region = 'yaounde';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFirebaseFirestore real;
  late _LossyDb db;

  Future<Map<String, dynamic>> read(String path) async {
    await pumpEventQueue();
    return (await real.doc(path).get()).data() ?? const {};
  }

  Future<List<Map<String, dynamic>>> all(String collection) async {
    await pumpEventQueue();
    return [for (final d in (await real.collection(collection).get()).docs) d.data()];
  }

  /// The statement fees posted (the customer's other postings left out).
  Future<List<Map<String, dynamic>>> fees() async => [for (final t in await all('ledger_transactions')) if (t['type'] == 'statement_fee') t];

  /// The admin's wallet settings with [statements] (null: none).
  Future<void> settings(Map<String, dynamic>? statements, {Map<String, dynamic> extra = const {}}) => real.doc('finance_settings/${_region}_wallet').set({
        'regionId': _region,
        'module': 'wallet',
        'currencies': ['XAF'],
        'statements': ?statements,
        ...extra,
      });

  const on = {
    'enabled': true,
    'freeDays': 1,
    'pricePerMonth': {'XAF': 500},
  };

  const aug = StatementMonth('XAF', '2026-08', 500);
  const sep = StatementMonth('XAF', '2026-09', 500);
  const oct = StatementMonth('XAF', '2026-10', 500);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    real = FakeFirebaseFirestore();
    db = _LossyDb(real);
    FireStoreUtils.fireStore = real;
    FinanceRegion.uidSource = () => _me;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => _me;
    FinanceService.debugUid = _me;
    FinanceService.debugDb = db;
    FinancePaymentService.debugDb = db;
    FinanceDirect.debugDb = db;
    FinanceStatementService.debugDb = db;
    await real.doc('users/$_me').set({'id': _me, 'firstName': 'Awa', 'regionIds': [_region]});
    Constant.userModel = UserModel(id: _me, regionIds: [_region]);
    await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
    await real.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
    await RegionService.ensureLoaded(force: true);
    await FinanceRegion.choose(_region);
    await settings(on);
    await real.doc('financial_accounts/platform_XAF').set({'id': 'platform_XAF', 'kind': 'platform', 'currency': 'XAF', 'status': 'active', 'balance': 0});
    await real.doc('financial_accounts/wallet_${_me}_XAF').set({'id': 'wallet_${_me}_XAF', 'userId': _me, 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 5000});
    // F74: a month is bought only when it holds one of the customer's postings.
    for (final (i, m) in [aug, sep, oct].indexed) {
      final String id = 'tx_${1786000000000 + i}_seed';
      await real.doc('ledger_transactions/$id').set({
        'id': id, 'type': 'deposit', 'status': 'posted', 'currency': 'XAF', 'userIds': [_me],
        'createdAt': Timestamp.fromDate(DateTime(m.start.year, m.start.month, 10)),
      });
    }
  });

  tearDown(() {
    // A key left open would be reused by the next test's purchase of the same month.
    for (final m in [aug, sep, oct]) {
      FinanceRequestKeys.done(FinanceRequestKeys.intentOf('statement.unlock', '$_me:${m.currency}:${m.month}', m.price, const {}));
    }
    FinanceService.debugUid = null;
    FinanceService.debugDb = null;
    FinancePaymentService.debugDb = null;
    FinanceDirect.debugDb = null;
    FinanceStatementService.debugDb = null;
    TransactionGuard.reset();
    Constant.userModel = null;
  });

  test('the settings: on with the admin\'s shape, the months bought read back', () async {
    final a = await FinanceStatementService.access(now: DateTime(2026, 12, 14, 10));
    expect((a.config.paywall, a.config.freeDays, a.config.priceOf('XAF')), (true, 1, 500));
    expect(a.unlocked, isEmpty);
    await real.doc('statement_unlocks/${_me}_XAF_2026-09').set({'userId': _me, 'currency': 'XAF', 'month': '2026-09'});
    await real.doc('statement_unlocks/u2_XAF_2026-10').set({'userId': 'u2', 'currency': 'XAF', 'month': '2026-10'});
    expect((await FinanceStatementService.access()).unlocked, {'XAF_2026-09'}, reason: 'only the customer\'s own');
    await settings(null);
    expect((await FinanceStatementService.access()).config.paywall, isFalse, reason: 'no statements map: free, as before');
  });

  test('the months bought cannot be read (rules not published yet): nothing hidden, free as before; another failure still refuses', () async {
    FinanceStatementService.debugDb = _DeniedUnlocksDb(real, 'permission-denied');
    final a = await FinanceStatementService.access(now: DateTime(2026, 12, 14, 10));
    expect(a.config.paywall, isFalse, reason: 'nothing can be bought, so nothing is hidden');
    expect(a.visibleAt(DateTime(2026, 8, 5), 'XAF'), isTrue);
    expect(a.lockedMonths([
      {'currency': 'XAF', 'createdAt': Timestamp.fromDate(DateTime(2026, 8, 5))},
    ]), isEmpty);
    FinanceStatementService.debugDb = _DeniedUnlocksDb(real, 'unavailable');
    await expectLater(FinanceStatementService.access(), throwsA(isA<FirebaseException>()), reason: 'offline: no statement, nothing charged');
  });

  test('one month: wallet -500, platform +500, one statement_fee posting and its unlock record', () async {
    final r = await FinanceStatementService.unlock(aug);
    expect(r['status'], 'succeeded');
    expect((await read('financial_accounts/wallet_${_me}_XAF'))['balance'], 4500);
    expect((await read('financial_accounts/platform_XAF'))['balance'], 500);
    final txs = await fees();
    expect(txs, hasLength(1));
    final t = txs.single;
    expect((t['type'], t['funding'], t['description'], t['regionId']), ('statement_fee', 'wallet', 'Account statement: 2026-08', _region));
    expect(t['source'], {'kind': 'statement_unlocks', 'id': '${_me}_XAF_2026-08'});
    expect(t['lines'], [
      {'accountId': 'wallet_${_me}_XAF', 'direction': 'debit', 'amount': 500},
      {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 500},
    ]);
    final u = await read('statement_unlocks/${_me}_XAF_2026-08');
    expect(u.keys.toSet(), {'id', 'userId', 'regionId', 'currency', 'month', 'amount', 'txId', 'reference', 'createdAt'});
    expect((u['userId'], u['regionId'], u['currency'], u['month'], u['amount'], u['txId'], u['reference']),
        (_me, _region, 'XAF', '2026-08', 500, t['id'], t['reference']));
    expect((await FinanceStatementService.access()).unlocked, {'XAF_2026-08'});
  });

  test('the same month again is never paid twice', () async {
    await FinanceStatementService.unlock(aug);
    final again = await FinanceStatementService.unlock(aug);
    expect(again['status'], 'succeeded');
    expect(await fees(), hasLength(1));
    expect((await read('financial_accounts/wallet_${_me}_XAF'))['balance'], 4500);
  });

  test('a lost answer is read back: bought, once', () async {
    db.loseAnswer = true;
    final r = await FinanceStatementService.unlock(aug);
    expect(r['status'], 'succeeded');
    expect((db.loseAnswer, db.transactions), (false, 1), reason: 'the answer of the one commit was lost, and nothing was sent again');
    expect(await fees(), hasLength(1));
    expect((await read('financial_accounts/wallet_${_me}_XAF'))['balance'], 4500);
    expect((await read('statement_unlocks/${_me}_XAF_2026-08'))['amount'], 500);
  });

  test('refused, nothing written: too little money, the wallet switched off, a restricted customer, the price changed', () async {
    Future<void> nothing(String why, [int balance = 5000]) async {
      expect(await fees(), isEmpty, reason: why);
      expect(await all('statement_unlocks'), isEmpty, reason: why);
      expect((await read('financial_accounts/wallet_${_me}_XAF'))['balance'], balance, reason: why);
    }

    await real.doc('financial_accounts/wallet_${_me}_XAF').update({'balance': 300});
    await expectLater(FinanceStatementService.unlock(aug), _reason('insufficient_funds'));
    await nothing('insufficient', 300);
    await real.doc('financial_accounts/wallet_${_me}_XAF').update({'balance': 5000});

    await settings(on, extra: {'enabled': false});
    await expectLater(FinanceStatementService.unlock(aug), _reason('service_off'));
    await nothing('wallet off (F36)');
    await settings(on);

    await real.doc('users/$_me').update({
      'financeRestriction': {'status': 'restricted', 'scopes': ['wallet']},
    });
    await expectLater(FinanceStatementService.unlock(aug), _reason('finance_restricted'));
    await nothing('restricted');
    await real.doc('users/$_me').update({'financeRestriction': FieldValue.delete()});

    await settings({
      ...on,
      'pricePerMonth': {'XAF': 600},
    });
    await expectLater(FinanceStatementService.unlock(aug), _reason('state_changed'));
    await nothing('price changed since the sheet');
  });

  test('switched off since the sheet: free, nothing paid', () async {
    await settings({...on, 'enabled': false});
    final r = await FinanceStatementService.unlock(aug);
    expect((r['status'], r['free']), ('succeeded', true));
    expect(await fees(), isEmpty);
    expect((await read('financial_accounts/wallet_${_me}_XAF'))['balance'], 5000);
  });

  test('several months one after the other: money for two of three, two bought, then insufficient_funds', () async {
    await real.doc('financial_accounts/wallet_${_me}_XAF').update({'balance': 1000});
    final r = await FinanceStatementService.unlockInTurn([aug, sep, oct]);
    expect(r.paid, [aug, sep]);
    expect(r.error, isA<FinanceException>().having((e) => e.reason, 'reason', 'insufficient_funds'));
    expect(await fees(), hasLength(2));
    expect({for (final u in await all('statement_unlocks')) u['month']}, {'2026-08', '2026-09'});
    expect((await read('financial_accounts/wallet_${_me}_XAF'))['balance'], 0);
  });
}
