// F23 (APP-SPEC-F23-TONTINE-PENALTY-ADMINS) against a database: paying a
// penalty, creating a tontine with one, changing the administrators.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [real], whose transactions reach the server but whose answer is lost while
/// [loseAnswer] (and nothing can be read back while [offline]).
class _LossyDb extends Fake implements FirebaseFirestore {
  _LossyDb(this.real);

  final FakeFirebaseFirestore real;
  bool loseAnswer = false;
  bool goOffline = false;
  bool offline = false;
  int transactions = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => offline ? _OfflineDoc() : real.doc(path);

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    transactions++;
    final T r = await real.runTransaction(transactionHandler);
    await pumpEventQueue();
    if (loseAnswer) {
      loseAnswer = false;
      offline = goOffline;
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    return r;
  }
}

// ignore: subtype_of_sealed_class
class _OfflineDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) =>
      Future.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
}

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

void main() {
  final settings = {
    'currencies': ['XAF', 'EUR'],
    'frequencies': ['monthly'],
    'paymentMethods': ['wallet'],
    'payoutOrderMethods': ['fixed'],
    'minMembers': 2,
    'maxMembers': 10,
    'penalty': {
      'enabled': true,
      'graceDays': 3,
      'max': {'XAF': 2000},
    },
  };

  // C owes B 500 for cycle 3 of a tontine A created.
  Map<String, dynamic> penaltyDoc([Map<String, dynamic> extra = const {}]) => {
        'id': 't1_3_c',
        'tontineId': 't1',
        'tontineName': 'Family',
        'cycleId': 't1_3',
        'cycleNumber': 3,
        'userId': 'c',
        'beneficiaryUserId': 'b',
        'regionId': 'yde',
        'currency': 'XAF',
        'amount': 500,
        'status': 'owed',
        'dueDate': Timestamp.fromDate(DateTime(2026, 11, 20)),
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 22)),
        ...extra,
      };

  group('paying', () {
    late FakeFirebaseFirestore real;
    late _LossyDb db;
    Future<Map<String, dynamic>> read(String path) async => (await real.doc(path).get()).data() ?? const {};
    Future<List<Map<String, dynamic>>> ledger() async => [for (final d in (await real.collection('ledger_transactions').get()).docs) d.data()];

    setUp(() async {
      real = FakeFirebaseFirestore();
      db = _LossyDb(real);
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'c';
      FinanceGroupService.debugDb = db;
      FinanceGroupService.debugUid = 'c';
      FinancePeople.debugDb = db;
      FinancePeople.reset();
      await real.doc('tontine_penalties/t1_3_c').set(penaltyDoc());
      await real.doc('financial_accounts/wallet_c_XAF').set({'id': 'wallet_c_XAF', 'userId': 'c', 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 1200});
      await real.doc('financial_accounts/wallet_b_XAF').set({'id': 'wallet_b_XAF', 'userId': 'b', 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 100});
      await real.doc('financial_accounts/tontine_t1').set({'id': 'tontine_t1', 'kind': 'tontine_pot', 'refId': 't1', 'currency': 'XAF', 'status': 'active', 'balance': 10000});
      await real.doc('tontine_cycles/t1_3').set({'id': 't1_3', 'status': 'paid', 'collectedAmount': 15000, 'expectedAmount': 15000});
      await real.doc('tontines/t1').set({'id': 't1', 'status': 'completed'});
    });

    tearDown(() {
      FinanceRequestKeys.done(FinanceRequestKeys.intentOf('tontine.penalty', 'c/t1_3_c', 0, const {'method': 'wallet'}));
      FinanceGroupService.debugDb = null;
      FinanceGroupService.debugUid = null;
      FinancePeople.debugDb = null;
      FinancePeople.reset();
    });

    test('C -500, B +500, one posting, the penalty paid; the pot and the cycle unchanged (the tontine is finished)', () async {
      final r = await FinanceGroupService.payPenalty('t1_3_c');
      await pumpEventQueue();
      expect(r['status'], 'succeeded');
      expect((await read('financial_accounts/wallet_c_XAF'))['balance'], 700);
      expect((await read('financial_accounts/wallet_b_XAF'))['balance'], 600);
      final txs = await ledger();
      expect(txs, hasLength(1));
      expect((txs.single['type'], txs.single['reference'], txs.single['createdBy']), ('tontine_penalty', r['reference'], 'user:c'));
      final p = await read('tontine_penalties/t1_3_c');
      expect((p['status'], p['txId'], p['reference']), ('paid', txs.single['id'], r['reference']));
      expect(p['paidAt'], isNotNull);
      expect(p['amount'], 500, reason: 'nothing else of it changes');
      expect((await read('financial_accounts/tontine_t1'))['balance'], 10000);
      expect((await read('tontine_cycles/t1_3'))['collectedAmount'], 15000);
      expect((await read('tontines/t1'))['status'], 'completed');
    });

    test('the beneficiary\'s wallet is opened when missing', () async {
      await real.doc('financial_accounts/wallet_b_XAF').delete();
      await FinanceGroupService.payPenalty('t1_3_c');
      await pumpEventQueue();
      final w = await read('financial_accounts/wallet_b_XAF');
      expect((w['userId'], w['kind'], w['currency'], w['balance'], w['status']), ('b', 'wallet', 'XAF', 500, 'active'));
    });

    test('refused: not mine, already paid, cancelled, not enough, an inactive wallet; nothing is written', () async {
      Future<void> refused(String reason, {Map<String, dynamic>? penalty, Map<String, dynamic>? wallet, String uid = 'c'}) async {
        await real.doc('tontine_penalties/t1_3_c').set(penaltyDoc(penalty ?? const {}));
        if (wallet != null) await real.doc('financial_accounts/wallet_c_XAF').update(wallet);
        FinanceGroupService.debugUid = uid;
        await expectLater(FinanceGroupService.payPenalty('t1_3_c'), _reason(reason));
        FinanceGroupService.debugUid = 'c';
        await pumpEventQueue();
        expect(await ledger(), isEmpty, reason: reason);
        expect((await read('financial_accounts/wallet_b_XAF'))['balance'], 100, reason: reason);
      }

      await refused('permission_denied', uid: 'b');
      await refused('penalty_paid', penalty: {'status': 'paid', 'txId': 'tx_other'});
      await refused('penalty_cancelled', penalty: {'status': 'waived', 'waivedReason': 'x'});
      await refused('finance_wallet_insufficient', wallet: {'balance': 499});
      await refused('finance_wallet_inactive', wallet: {'balance': 5000, 'status': 'frozen'});
    });

    test('paying again after it went through: already paid', () async {
      await FinanceGroupService.payPenalty('t1_3_c');
      await pumpEventQueue();
      await expectLater(FinanceGroupService.payPenalty('t1_3_c'), _reason('penalty_paid'));
      expect((await read('financial_accounts/wallet_c_XAF'))['balance'], 700);
      expect(await ledger(), hasLength(1));
    });

    test('a lost answer is read back: paid once', () async {
      db.loseAnswer = true;
      final r = await FinanceGroupService.payPenalty('t1_3_c');
      expect(r['status'], 'succeeded');
      expect((await read('financial_accounts/wallet_c_XAF'))['balance'], 700);
      expect(await ledger(), hasLength(1));
    });

    test('a lost connection, then Try again: the first payment is found, never a second one', () async {
      db.loseAnswer = true;
      db.goOffline = true;
      // F27: no answer is not a failure, and the payment stays pending.
      await expectLater(FinanceGroupService.payPenalty('t1_3_c'), throwsA(isA<UnconfirmedException>()));
      expect(TransactionGuard.pending, hasLength(1));
      db.offline = false;
      final r = await FinanceGroupService.payPenalty('t1_3_c');
      await pumpEventQueue();
      expect(r['status'], 'succeeded');
      expect(r['reference'], (await ledger()).single['reference']);
      expect(db.transactions, 1);
      expect((await read('financial_accounts/wallet_c_XAF'))['balance'], 700);
      expect((await read('financial_accounts/wallet_b_XAF'))['balance'], 600);
    });

    test('my penalties: mine only, of one tontine when asked', () async {
      await real.doc('tontine_penalties/t2_1_c').set(penaltyDoc({'id': 't2_1_c', 'tontineId': 't2', 'status': 'paid'}));
      await real.doc('tontine_penalties/t1_3_x').set(penaltyDoc({'id': 't1_3_x', 'userId': 'x'}));
      expect((await FinanceGroupService.myPenalties().first).map((p) => p.id), ['t1_3_c', 't2_1_c']);
      expect((await FinanceGroupService.myPenalties('t1').first).map((p) => p.id), ['t1_3_c']);
    });

    test('the terms shown before joining: the tontine\'s own, else the invitation\'s', () async {
      await real.doc('tontines/t1').set({'id': 't1', 'currency': 'XAF', 'penaltyAmount': 500, 'penaltyGraceDays': 2});
      expect((await FinanceGroupService.penaltyTerms({'tontineId': 't1', 'currency': 'XAF'}))?.amount, 500);
      final copied = await FinanceGroupService.penaltyTerms({'tontineId': 'hidden', 'currency': 'XAF', 'penaltyAmount': 300, 'penaltyGraceDays': 1});
      expect((copied?.amount, copied?.lateAfterDays), (300, 2));
      expect(await FinanceGroupService.penaltyTerms({'tontineId': 'hidden', 'currency': 'XAF'}), isNull);
    });
  });

  group('creating a tontine', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      FinanceRegion.uidSource = () => 'penaltycreator';
      FinanceGroupService.debugDb = db;
      FinanceGroupService.debugUid = 'penaltycreator';
      await db.doc('users/penaltycreator').set({'id': 'penaltycreator', 'regionIds': ['yaounde']});
      Constant.userModel = UserModel(id: 'penaltycreator', regionIds: ['yaounde']);
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await db.doc('regions/yaounde').set({'id': 'yaounde', 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await db.doc('finance_settings/yaounde_tontines').set({...settings, 'regionId': 'yaounde', 'module': 'tontines'});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose('yaounde');
    });

    tearDown(() {
      FinanceGroupService.debugDb = null;
      FinanceGroupService.debugUid = null;
      Constant.userModel = null;
    });

    Future<String> create({int penalty = 0, String name = 'Family'}) => FinanceGroupService.createTontine(
          name: name,
          description: '',
          rules: '',
          contributionAmount: 5000,
          currency: 'XAF',
          frequency: 'monthly',
          membersLimit: 3,
          payoutOrderMethod: 'fixed',
          startDate: DateTime(2026, 12, 20),
          penaltyAmount: penalty,
        );

    test('saves the penalty and the region\'s days of grace; above the largest is refused', () async {
      final id = await create(penalty: 500);
      final t = (await db.doc('tontines/$id').get()).data()!;
      expect((t['penaltyAmount'], t['penaltyGraceDays'], t['createdBy']), (500, 3, 'penaltycreator'));
      await expectLater(create(penalty: 2500, name: 'Too much'), _reason('penalty_above_max'));
      final none = (await db.doc('tontines/${await create(name: 'None')}').get()).data()!;
      expect((none['penaltyAmount'], none['penaltyGraceDays']), (0, 3));
    });

    test('refused when the region no longer offers it', () async {
      await db.doc('finance_settings/yaounde_tontines').update({'penalty': {'enabled': false, 'graceDays': 3}});
      await expectLater(create(penalty: 500, name: 'Switched off'), _reason('penalty_unavailable'));
      expect(await create(name: 'Switched off, none'), isNotEmpty);
    });
  });

  // A created it; B, C and D are members.
  Map<String, dynamic> doc({List<String> admins = const ['a'], String status = 'active', String type = 'group', String createdBy = 'a'}) => {
        'id': 't1',
        'name': 'Family',
        'currency': 'XAF',
        'contributionAmount': 5000,
        'frequency': 'monthly',
        'membersLimit': 5,
        'payoutOrderMethod': 'fixed',
        'status': status,
        'type': type,
        'adminIds': admins,
        'memberIds': ['a', 'b', 'c', 'd'],
        'currentCycle': 1,
        'createdBy': createdBy,
      };
  final members = [
    {'userId': 'a', 'status': 'active', 'role': 'admin'},
    {'userId': 'b', 'status': 'active', 'role': 'member'},
    {'userId': 'c', 'status': 'active', 'role': 'member'},
    {'userId': 'd', 'status': 'restricted', 'role': 'member'},
    {'userId': 'e', 'status': 'invited', 'role': 'member'},
  ];

  group('administrators', () {
    late FakeFirebaseFirestore db;
    Future<Map<String, dynamic>> read(String path) async => (await db.doc(path).get()).data() ?? const {};

    setUp(() async {
      db = FakeFirebaseFirestore();
      FinanceGroupService.debugDb = db;
      FinancePeople.debugDb = db;
      FinancePeople.reset();
      await db.doc('tontines/t1').set(doc());
      for (final m in members) {
        await db.doc('tontine_members/t1_${m['userId']}').set({...m, 'tontineId': 't1'});
      }
    });

    tearDown(() {
      FinanceGroupService.debugDb = null;
      FinanceGroupService.debugUid = null;
      FinancePeople.debugDb = null;
      FinancePeople.reset();
    });

    test('the creator makes a member an administrator and takes it back, the role with it', () async {
      FinanceGroupService.debugUid = 'a';
      await FinanceGroupService.setAdministrator('t1', 'c', true);
      expect((await read('tontines/t1'))['adminIds'], ['a', 'c']);
      expect((await read('tontine_members/t1_c'))['role'], 'admin');
      // Again: nothing more.
      await FinanceGroupService.setAdministrator('t1', 'c', true);
      expect((await read('tontines/t1'))['adminIds'], ['a', 'c']);
      await FinanceGroupService.setAdministrator('t1', 'c', false);
      expect((await read('tontines/t1'))['adminIds'], ['a']);
      expect((await read('tontine_members/t1_c'))['role'], 'member');
      await expectLater(FinanceGroupService.setAdministrator('t1', 'a', false), _reason('tontine_creator_admin'));
      expect((await read('tontines/t1'))['adminIds'], ['a']);
    });

    test('a designated administrator cannot change the administrators', () async {
      FinanceGroupService.debugUid = 'a';
      await FinanceGroupService.setAdministrator('t1', 'c', true);
      FinanceGroupService.debugUid = 'c';
      await expectLater(FinanceGroupService.setAdministrator('t1', 'b', true), _reason('tontine_creator_only'));
      await expectLater(FinanceGroupService.setAdministrator('t1', 'c', false), _reason('tontine_creator_only'));
      expect((await read('tontines/t1'))['adminIds'], ['a', 'c']);
    });

    test('an administrator the creator removes from the tontine leaves adminIds too', () async {
      FinanceGroupService.debugUid = 'a';
      await FinanceGroupService.setAdministrator('t1', 'c', true);
      await FinanceGroupService.removeMember('t1', 'c');
      final after = await read('tontines/t1');
      expect(after['adminIds'], ['a']);
      expect(after['memberIds'], ['a', 'b', 'd']);
      final m = await read('tontine_members/t1_c');
      expect((m['status'], m['role']), ('removed', 'member'));
      FinanceGroupService.debugUid = 'b';
      await expectLater(FinanceGroupService.removeMember('t1', 'd'), _reason('permission_denied'));
    });

    test('an administrator who is an employee never confirms their own salary', () async {
      await db.doc('tontines/t1').set(doc(admins: ['a', 'b'], type: 'professional'));
      FinanceGroupService.debugUid = 'b';
      await expectLater(FinanceGroupService.confirmSalary(tontineId: 't1', employeeUid: 'b'), _reason('permission_denied'));
    });
  });
}
