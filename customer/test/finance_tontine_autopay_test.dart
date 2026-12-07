// F29 (APP-SPEC-F29-TONTINE-AUTOPAY): the automatic payment of a tontine
// contribution. The admin's daily job pays; the app records the authorization.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/screen_ui/finance/tontine_autopay.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_pocket_rules.dart';
import 'package:customer/utils/finance_push_tap.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [real], with [meanwhile] run once just before a transaction starts (the
/// daily job, between the app's first reads and its transaction).
class _RacingDb extends Fake implements FirebaseFirestore {
  _RacingDb(this.real);

  final FakeFirebaseFirestore real;
  Future<void> Function()? meanwhile;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    final step = meanwhile;
    meanwhile = null;
    if (step != null) await step();
    return real.runTransaction(transactionHandler);
  }
}

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

DateTime? _toDate(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(FakeFirebaseFirestore.new);

  Map<String, dynamic> tontineDoc([Map<String, dynamic> extra = const {}]) => {
        'id': 't1',
        'name': 'Family',
        'currency': 'XAF',
        'contributionAmount': 5000,
        'frequency': 'monthly',
        'membersLimit': 3,
        'status': 'active',
        'currentCycle': 1,
        'adminIds': ['a'],
        'memberIds': ['a', 'c'],
        'createdBy': 'a',
        'regionId': 'yde',
        ...extra,
      };
  Tontine tontine([Map<String, dynamic> extra = const {}]) => Tontine.fromMap(tontineDoc(extra), _toDate);
  Map<String, dynamic> cycle(int n, String status, DateTime due, [Map<String, dynamic> extra = const {}]) => {
        'id': 't1_$n',
        'tontineId': 't1',
        'number': n,
        'dueDate': Timestamp.fromDate(due),
        'beneficiaryUserId': 'a',
        'expectedAmount': 10000,
        'collectedAmount': 0,
        'currency': 'XAF',
        'status': status,
        ...extra,
      };
  TontineAutopay record([Map<String, dynamic> extra = const {}]) => TontineAutopay.fromMap({
        'id': 't1_c',
        'tontineId': 't1',
        'tontineName': 'Family',
        'enabled': true,
        'daysBefore': 2,
        'amount': 5000,
        'currency': 'XAF',
        'source': {'type': 'wallet'},
        'consentAt': Timestamp.fromDate(DateTime(2026, 12, 1)),
        ...extra,
      }, _toDate);

  group('the region\'s settings', () {
    TontineAutopayConfig of(dynamic raw) => TontineAutopayConfig.parse(raw);

    test('read tolerantly', () {
      expect((of(null).enabled, of(null).maxDaysBefore), (false, 7));
      expect((of({'enabled': true}).enabled, of({'enabled': true}).maxDaysBefore), (true, 7));
      expect((of({'enabled': 'true', 'maxDaysBefore': '3'}).enabled, of({'enabled': 'true', 'maxDaysBefore': '3'}).maxDaysBefore), (true, 3));
      expect(of({'enabled': true, 'maxDaysBefore': 0}).maxDaysBefore, 0);
      expect(of({'enabled': true, 'maxDaysBefore': 90}).maxDaysBefore, 30);
      expect(of({'enabled': true, 'maxDaysBefore': 'x'}).maxDaysBefore, 7);
      expect(of({'enabled': 'no'}).enabled, isFalse);
      expect(of({'enabled': true, 'maxDaysBefore': -1}).enabled, isFalse, reason: 'the rules let no day be chosen');
    });

    test('of a region\'s tontine settings', () {
      Map<String, dynamic> raw(Map<String, dynamic> extra) =>
          {'currencies': ['XAF'], 'frequencies': ['monthly'], 'paymentMethods': ['wallet'], 'minMembers': 2, 'maxMembers': 5, ...extra};
      expect(TontineConfig.parse(raw({}))!.autopay.enabled, isFalse);
      expect(TontineConfig.parse(raw({'autopay': {'enabled': true, 'maxDaysBefore': 5}}))!.autopay.maxDaysBefore, 5);
    });
  });

  group('the dates', () {
    final now = DateTime(2026, 12, 2, 10);

    test('the day before the due date, across a month; one reached is tried from the next run', () {
      expect(TontineAutopayRules.nextPayment(DateTime(2027, 1, 2), 5, now), (day: DateTime(2026, 12, 28), reached: false));
      expect(TontineAutopayRules.nextPayment(DateTime(2026, 12, 5), 3, now), (day: DateTime(2026, 12, 3), reached: true));
      expect(TontineAutopayRules.nextPayment(DateTime(2026, 11, 20), 0, now), (day: DateTime(2026, 12, 3), reached: true));
      expect(TontineAutopayRules.nextPayment(DateTime(2026, 12, 2), 0, DateTime(2026, 12, 2, 5)), (day: DateTime(2026, 12, 2), reached: true), reason: 'before 06:00');
    });

    test('the due date: the cycle not paid, else the next one', () {
      final cycles = [cycle(2, 'upcoming', DateTime(2027, 1, 10)), cycle(1, 'collecting', DateTime(2026, 12, 10))];
      DateTime? due(Set<String> settled, {List<Map<String, dynamic>>? of, Map<String, dynamic> t = const {}}) =>
          TontineAutopayRules.nextDue(tontine(t), of ?? cycles, settled, _toDate, now);
      expect(due({}), DateTime(2026, 12, 10));
      expect(due({'t1_1'}), DateTime(2027, 1, 10));
      expect(due({}, of: [cycle(1, 'collecting', DateTime(2026, 11, 1), {'penaltyCheckedAt': Timestamp.now()}), cycles.first]), DateTime(2027, 1, 10),
          reason: 'its penalties are decided');
      expect(due({}, of: [cycle(1, 'payout_pending', DateTime(2026, 12, 1)), cycles.first]), DateTime(2027, 1, 10));
      expect(due({}, of: [cycle(2, 'paid', DateTime(2026, 12, 1))]), isNull);
      expect(due({}, t: {'status': 'suspended'}), isNull);
      // The job gives up 2 days + the days of grace after the due date.
      final late = [cycle(1, 'collecting', DateTime(2026, 11, 29)), cycles.first];
      expect(due({}, of: late), DateTime(2027, 1, 10));
      expect(due({}, of: late, t: {'penaltyGraceDays': 3}), DateTime(2026, 11, 29));
      final openedLate = [cycle(1, 'paid', DateTime(2026, 10, 20), {'paidAt': Timestamp.fromDate(DateTime(2026, 12, 1))}), cycle(2, 'collecting', DateTime(2026, 11, 20))];
      expect(due({}, of: openedLate), DateTime(2026, 11, 20), reason: 'it counts from its opening');
      expect(TontineAutopayRules.givenUp(tontine(), DateTime(2026, 11, 20), DateTime(2026, 11, 25), now), isTrue);
      expect(due({}, t: {'status': 'forming', 'startDate': Timestamp.fromDate(DateTime(2026, 12, 20))}), DateTime(2026, 12, 20));
      expect(due({}, t: {'status': 'forming', 'startDate': Timestamp.fromDate(DateTime(2026, 11, 20))}), isNull);
    });
  });

  group('the checks', () {
    String? blocker({Map<String, dynamic> t = const {}, Map<String, dynamic>? member = const {'status': 'active'}, bool on = true, int days = 2, int amount = 5000, String currency = 'XAF', String uid = 'c'}) =>
        TontineAutopayRules.blocker(
            t: tontine(t), uid: uid, member: member, config: TontineAutopayConfig(enabled: on), daysBefore: days, amount: amount, currency: currency);

    test('an active member, the contribution, the region\'s days', () {
      expect(blocker(), isNull);
      expect(blocker(t: {'status': 'forming'}), isNull);
      expect(blocker(uid: 'x'), 'permission_denied');
      expect(blocker(member: {'status': 'restricted'}), 'permission_denied');
      expect(blocker(member: null), 'permission_denied');
      expect(blocker(t: {'status': 'completed'}), 'invalid_state');
      expect(blocker(on: false), 'autopay_unavailable');
      expect(blocker(days: 8), 'autopay_days');
      expect(blocker(days: -1), 'autopay_days');
      expect(blocker(amount: 4000), 'autopay_changed');
      expect(blocker(currency: 'EUR'), 'autopay_changed');
    });

    test('when it has lost its reason', () {
      bool ended({Map<String, dynamic>? t = const {}, bool readable = true, Map<String, dynamic>? member = const {'status': 'active'}, String uid = 'c'}) =>
          TontineAutopayRules.ended(tontine: t == null ? null : tontine(t), readable: readable, member: member, uid: uid);
      expect(ended(), isFalse);
      expect(ended(t: {'status': 'completed'}), isTrue);
      expect(ended(t: {'status': 'suspended'}), isFalse);
      expect(ended(t: null), isTrue, reason: 'deleted');
      expect(ended(member: {'status': 'removed'}), isTrue);
      expect(ended(uid: 'x', member: null), isTrue);
      expect(ended(uid: 'x', member: {'status': 'restricted'}), isFalse, reason: 'the job pays for a restricted member');
      expect(ended(t: null, readable: false), isFalse);
      expect(ended(t: null, readable: false, member: {'status': 'removed'}), isTrue);
    });

    test('a new consent is asked when the contribution changed', () {
      expect(record().needsNewConsent(tontine(), collectingId: 't1_1'), isFalse);
      expect(record().needsNewConsent(tontine({'contributionAmount': 6000}), collectingId: 't1_1'), isTrue);
      final refused = {'lastResult': 'failed', 'lastReason': 'amount_changed', 'lastAttemptAt': Timestamp.fromDate(DateTime(2026, 12, 2))};
      expect(record(refused).needsNewConsent(tontine(), collectingId: 't1_1'), isTrue);
      expect(record({...refused, 'consentAt': Timestamp.fromDate(DateTime(2026, 12, 3))}).needsNewConsent(tontine(), collectingId: 't1_1'), isFalse, reason: 'authorized since');
      expect(record({'lastResult': 'failed', 'lastReason': 'insufficient_funds'}).needsNewConsent(tontine(), collectingId: 't1_1'), isFalse);
    });

    test('a failure counts until a new consent, its cycle paid, or another cycle', () {
      TontineAutopay failed([Map<String, dynamic> extra = const {}]) => record({
            'lastResult': 'failed',
            'lastReason': 'insufficient_funds',
            'lastCycleId': 't1_1',
            'lastAttemptAt': Timestamp.fromDate(DateTime(2026, 12, 2)),
            ...extra,
          });
      expect(failed().failing(collectingId: 't1_1'), isTrue);
      expect(failed({'lastAttemptAt': null}).failing(collectingId: 't1_1'), isTrue);
      expect(failed({'lastAttemptAt': Timestamp.fromDate(DateTime(2026, 12, 1))}).failing(collectingId: 't1_1'), isTrue, reason: 'not before the consent');
      expect(failed({'consentAt': Timestamp.fromDate(DateTime(2026, 12, 3))}).failing(collectingId: 't1_1'), isFalse);
      expect(failed().failing(collectingId: 't1_1', settled: {'t1_1'}), isFalse, reason: 'paid by hand');
      expect(failed().failing(collectingId: 't1_2'), isFalse);
      expect(failed().failing(collectingId: null), isFalse);
      expect(failed({'lastCycleId': null}).failing(collectingId: 't1_2'), isTrue, reason: 'its cycle is not known');
      expect(failed({'lastResult': 'paid'}).failing(collectingId: 't1_1'), isFalse);
      expect(failed({'lastReason': 'amount_changed'}).needsNewConsent(tontine(), collectingId: 't1_2'), isFalse);
    });

    test('every reason reads as a sentence', () {
      expect(TontineAutopayRules.reason('insufficient_funds'), contains('not enough money'));
      expect(TontineAutopayRules.reason('account_missing'), contains('not found'));
      expect(TontineAutopayRules.reason('account_not_active'), contains('not active'));
      expect(TontineAutopayRules.reason('amount_changed'), contains('changed'));
      for (final code in ['something_new', '', null]) {
        expect(TontineAutopayRules.reason(code), contains('pay it yourself'));
      }
    });

    test('a history line: marked, described, or known from the contribution', () {
      Map<String, dynamic> tx([Map<String, dynamic> extra = const {}]) =>
          {'type': 'tontine_contribution', 'description': 'Family', 'source': {'kind': 'tontine_contributions', 'id': 't1_1_c'}, ...extra};
      expect(TontineAutopayRules.contributionIdOf(tx()), 't1_1_c');
      expect(TontineAutopayRules.automaticName(tx()), isNull);
      expect(TontineAutopayRules.automaticName(tx(), known: true), 'Family');
      expect(TontineAutopayRules.automaticName(tx({'autopay': true})), 'Family');
      expect(TontineAutopayRules.automaticName(tx({'description': 'Automatic contribution: Family'})), 'Family');
      expect(TontineAutopayRules.automaticName({'type': 'deposit', 'description': 'Automatic contribution: x'}, known: true), isNull);
    });

    test('its notifications open the tontine', () {
      for (final type in ['tontine_autopay_paid', 'tontine_autopay_failed', 'tontine_payout_pending_approval']) {
        expect(FinancePushTap.targetOf({'type': type, 'tontineId': 't1'}), (kind: FinanceTapKind.tontine, id: 't1'), reason: type);
      }
    });
  });

  group('against a database', () {
    late FakeFirebaseFirestore real;
    late _RacingDb db;
    Future<Map<String, dynamic>> read(String path) async => (await real.doc(path).get()).data() ?? const {};
    Future<int> count(String collection) async => (await real.collection(collection).get()).docs.length;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      real = FakeFirebaseFirestore();
      db = _RacingDb(real);
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'c';
      FinanceService.debugUid = 'c';
      FinanceGroupService.debugDb = db;
      FinanceGroupService.debugUid = 'c';
      FinancePaymentService.debugDb = db;
      FinancePocketService.debugDb = db;
      FinancePeople.debugDb = db;
      FinancePeople.reset();
      FinanceTontineAutopay.reset();
      await real.doc('tontines/t1').set(tontineDoc());
      await real.doc('users/c').set({'id': 'c', 'kycLevel': 'basic'});
      await real.doc('tontine_members/t1_c').set({'id': 't1_c', 'tontineId': 't1', 'userId': 'c', 'status': 'active'});
      await real.doc('tontine_cycles/t1_1').set(cycle(1, 'collecting', DateTime(2026, 12, 10)));
      await real.doc('finance_settings/yde_tontines').set({'autopay': {'enabled': true, 'maxDaysBefore': 5}});
      await real.doc('financial_accounts/wallet_c_XAF').set({'id': 'wallet_c_XAF', 'userId': 'c', 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 20000});
      await real.doc('financial_accounts/tontine_t1').set({'id': 'tontine_t1', 'kind': 'tontine_pot', 'refId': 't1', 'currency': 'XAF', 'status': 'active', 'balance': 0});
      await real.doc('financial_accounts/pocket_p1').set({'id': 'pocket_p1', 'userId': 'c', 'kind': 'pocket', 'currency': 'XAF', 'status': 'active', 'balance': 8000});
      await real.doc('wallet_pockets/p1').set({'id': 'p1', 'userId': 'c', 'name': 'Rent', 'status': 'active', 'regionId': 'yde'});
    });

    tearDown(() {
      FinanceService.debugUid = null;
      FinanceGroupService.debugDb = null;
      FinanceGroupService.debugUid = null;
      FinancePaymentService.debugDb = null;
      FinancePocketService.debugDb = null;
      FinancePeople.debugDb = null;
    });

    Future<void> authorize({int days = 2, int amount = 5000, String? pocketId, String text = 'I authorize'}) =>
        FinanceTontineAutopay.authorize(tontineId: 't1', daysBefore: days, amount: amount, currency: 'XAF', pocketId: pocketId, consentText: text);

    const keys = {'id', 'tontineId', 'tontineName', 'userId', 'regionId', 'enabled', 'daysBefore', 'amount', 'currency', 'source', 'consentText', 'consentAt', 'createdAt', 'updatedAt'};

    test('the first authorization: exactly the fields of the spec', () async {
      await authorize();
      final d = await read('tontine_autopay/t1_c');
      expect(d.keys.toSet(), keys);
      expect((d['id'], d['tontineId'], d['tontineName'], d['userId'], d['regionId']), ('t1_c', 't1', 'Family', 'c', 'yde'));
      expect((d['enabled'], d['daysBefore'], d['amount'], d['currency']), (true, 2, 5000, 'XAF'));
      expect(d['source'], {'type': 'wallet'});
      expect(d['consentText'], 'I authorize');
      expect(d['consentAt'], isA<Timestamp>());
      expect(d['createdAt'], isA<Timestamp>());
    });

    test('from a pocket; one that is closed is refused', () async {
      await authorize(pocketId: 'p1');
      expect((await read('tontine_autopay/t1_c'))['source'], {'type': 'pocket', 'pocketId': 'p1', 'accountId': 'pocket_p1', 'pocketName': 'Rent'});
      await real.doc('financial_accounts/pocket_p1').update({'status': 'closed'});
      await expectLater(authorize(pocketId: 'p1', days: 3), _reason('pocket_unavailable'));
      expect((await read('tontine_autopay/t1_c'))['daysBefore'], 2);
    });

    test('a change keeps createdAt and what the job wrote; after a stop too', () async {
      await real.doc('tontine_autopay/t1_c').set({
        'id': 't1_c',
        'tontineId': 't1',
        'userId': 'c',
        'enabled': false,
        'consentText': 'old',
        'createdAt': 'then',
        'lastResult': 'failed',
        'lastReason': 'amount_changed',
        'lastTxId': 'tx1',
      });
      await authorize(days: 4, text: 'new');
      final d = await read('tontine_autopay/t1_c');
      expect((d['enabled'], d['daysBefore'], d['consentText'], d['createdAt']), (true, 4, 'new', 'then'));
      expect((d['lastResult'], d['lastReason'], d['lastTxId']), ('failed', 'amount_changed', 'tx1'));
      final w = TontineAutopayRules.authorize(
          exists: true, t: tontine(), uid: 'c', regionId: 'yde', daysBefore: 1, amount: 5000, currency: 'XAF', source: TontineAutopayRules.source(), consentText: 'x');
      expect(w.single.op, 'update');
      expect(w.single.data.keys.toSet(), keys.difference({'id', 'tontineId', 'userId', 'createdAt'}));
    });

    test('refused: not offered, too early, another amount, not an active member, restricted', () async {
      await expectLater(authorize(days: 6), _reason('autopay_days'));
      await expectLater(authorize(amount: 1), _reason('autopay_changed'));
      await real.doc('finance_settings/yde_tontines').set({'autopay': {'enabled': false}});
      await expectLater(authorize(), _reason('autopay_unavailable'));
      await real.doc('finance_settings/yde_tontines').set({'autopay': {'enabled': true}});
      await real.doc('tontine_members/t1_c').update({'status': 'restricted'});
      await expectLater(authorize(), _reason('permission_denied'));
      expect(await count('tontine_autopay'), 0);
      expect(TontineAutopayRules.refusal('autopay_days'), isNotNull);
    });

    test('what proves a consent', () {
      GuardCheck proof(Map<String, dynamic>? before, {String? pocketId = 'p2', String text = 'same', int days = 2}) =>
          FinanceTontineAutopay.proof('x/y', before, daysBefore: days, amount: 5000, pocketId: pocketId, consentText: text);
      final stored = {'enabled': true, 'consentText': 'same', 'daysBefore': 2, 'amount': 5000, 'source': {'type': 'pocket', 'pocketId': 'p1'}};
      expect(proof(null).field, isNull);
      // Two pockets of the same name.
      expect(proof(stored).passes(stored), isFalse);
      expect(proof(stored).passes({...stored, 'source': {'type': 'pocket', 'pocketId': 'p2'}}), isTrue);
      expect(proof(stored, pocketId: null).passes(stored), isFalse);
      expect(proof(stored, pocketId: null).passes({...stored, 'source': {'type': 'wallet'}}), isTrue);
      expect(proof(stored, pocketId: 'p1', text: 'new').passes(stored), isFalse);
      expect(proof(stored, pocketId: 'p1', days: 3).passes(stored), isFalse);
      expect(proof(stored, pocketId: 'p1').passes(stored), isTrue, reason: 'every term is the one in force');
      final off = {...stored, 'enabled': false};
      expect(proof(off, pocketId: 'p1').passes(off), isFalse);
    });

    test('a verified identity is needed; an approved application is one', () async {
      await real.doc('users/c').set({'id': 'c', 'kycLevel': 'none'});
      await expectLater(authorize(), _reason('autopay_unverified'));
      expect(TontineAutopayRules.refusal('autopay_unverified'), contains('Verify your identity'));
      await real.doc('kyc_applications/k1').set({'userId': 'c', 'status': 'approved', 'createdAt': Timestamp.now()});
      await authorize();
      expect(await count('tontine_autopay'), 1);
    });

    test('stop: enabled and updatedAt only, the document is kept', () async {
      await authorize();
      await FinanceTontineAutopay.stop('t1');
      final d = await read('tontine_autopay/t1_c');
      expect(d['enabled'], isFalse);
      expect(d['consentText'], 'I authorize');
      expect(TontineAutopayRules.stop('t1_c').data.keys.toSet(), {'enabled', 'updatedAt'});
      await FinanceTontineAutopay.stop('t1');
      expect(await count('tontine_autopay'), 1);
    });

    test('offline, nothing is sent', () async {
      final probe = NetworkMonitor.probe;
      NetworkMonitor.probe = () async => false;
      addTearDown(() => NetworkMonitor.probe = probe);
      await expectLater(authorize(), throwsA(isA<OfflineException>()));
      expect(await count('tontine_autopay'), 0);
    });

    group('paying by hand', () {
      Future<Map<String, dynamic>> pay() => FinanceGroupService.contributeToTontine('t1', 't1_1', const FinanceFunding.wallet());
      Future<void> job(String status) => real.doc('tontine_contributions/t1_1_c').set(
          {'id': 't1_1_c', 'userId': 'c', 'cycleId': 't1_1', 'status': status, 'reference': 'SPF-JOB', 'txId': 'tx_job', 'autopay': true});

      tearDown(() => FinanceRequestKeys.done('tontine.contribute:c/t1_1'));

      test('unchanged without the job', () async {
        expect((await pay())['status'], 'succeeded');
        expect((await read('financial_accounts/wallet_c_XAF'))['balance'], 15000);
        final d = await read('tontine_contributions/t1_1_c');
        expect((d['status'], d.containsKey('autopay')), ('paid', false));
        expect((await read('tontine_cycles/t1_1'))['collectedAmount'], 5000);
        expect(await count('tontine_payouts'), 0);
      });

      test('paid by the job first: its result, nothing posted', () async {
        await job('paid');
        expect((await pay())['reference'], 'SPF-JOB');
        expect(await count('ledger_transactions'), 0);
        expect((await read('financial_accounts/wallet_c_XAF'))['balance'], 20000);
      });

      test('paid by the job between the first reads and the transaction: still nothing posted', () async {
        db.meanwhile = () => job('paid');
        expect((await pay())['reference'], 'SPF-JOB');
        expect(await count('ledger_transactions'), 0);
        expect((await read('tontine_contributions/t1_1_c'))['autopay'], isTrue, reason: 'not replaced');
        expect((await read('tontine_cycles/t1_1'))['collectedAmount'], 0);
      });

      test('one being confirmed is refused with the reason', () async {
        db.meanwhile = () => job('pending');
        await expectLater(pay(), throwsA(isA<FinanceException>().having((e) => e.details['message'], 'message', TontineAutopayRules.pendingContribution)));
        await expectLater(pay(), _reason('invalid_state'));
        expect(await count('ledger_transactions'), 0);
      });

      test('a pending record without a payment is only still to pay', () async {
        await real.doc('tontine_contributions/t1_1_c').set({'id': 't1_1_c', 'userId': 'c', 'cycleId': 't1_1', 'status': 'pending'});
        expect((await pay())['status'], 'succeeded');
        expect((await read('tontine_contributions/t1_1_c'))['status'], 'paid');
        expect(TontineWrites.contributionStarted({'status': 'processing'}), isTrue);
        expect(TontineWrites.contributionStarted({'status': 'pending', 'paymentId': 'p'}), isTrue);
        expect(TontineWrites.contributionStarted({'status': 'failed', 'reference': 'r'}), isFalse);
      });

      test('the last one makes the payout; one already there is left as it is', () async {
        await real.doc('tontine_cycles/t1_1').update({'collectedAmount': 5000});
        await pay();
        expect((await read('tontine_payouts/t1_1'))['status'], 'pending_approval');
        expect((await read('tontine_cycles/t1_1'))['status'], 'payout_pending');
      });

      test('a payout the job made is never created again', () async {
        await real.doc('tontine_cycles/t1_1').update({'collectedAmount': 5000});
        await real.doc('tontine_payouts/t1_1').set({'id': 't1_1', 'status': 'paid', 'createdBy': 'job'});
        await pay();
        expect(await read('tontine_payouts/t1_1'), {'id': 't1_1', 'status': 'paid', 'createdBy': 'job'});
        expect((await read('tontine_contributions/t1_1_c'))['status'], 'paid');
      });
    });

    group('no longer in the tontine', () {
      setUp(() => authorize());

      test('a member removed, or a tontine that ended: stopped quietly, once', () async {
        await FinanceTontineAutopay.tidy();
        expect((await read('tontine_autopay/t1_c'))['enabled'], isTrue);
        FinanceTontineAutopay.reset();
        await real.doc('tontines/t1').update({'status': 'completed'});
        await FinanceTontineAutopay.tidy();
        expect((await read('tontine_autopay/t1_c'))['enabled'], isFalse);
        await real.doc('tontine_autopay/t1_c').update({'enabled': true});
        await FinanceTontineAutopay.tidy();
        expect((await read('tontine_autopay/t1_c'))['enabled'], isTrue, reason: 'once per session');
      });

      test('a screen says so: stopped only if the server agrees', () async {
        final r = record();
        await FinanceTontineAutopay.stopIfEnded(r);
        expect((await read('tontine_autopay/t1_c'))['enabled'], isTrue);
        FinanceTontineAutopay.reset();
        await real.doc('tontines/t1').update({'status': 'completed'});
        await FinanceTontineAutopay.stopIfEnded(r);
        expect((await read('tontine_autopay/t1_c'))['enabled'], isFalse);
      });

      test('removed by an administrator', () async {
        await real.doc('tontines/t1').update({'memberIds': ['a']});
        await real.doc('tontine_members/t1_c').update({'status': 'removed'});
        await FinanceTontineAutopay.tidy();
        expect((await read('tontine_autopay/t1_c'))['enabled'], isFalse);
      });
    });

    group('closing a pocket', () {
      const rent = WalletPocket(id: 'p1', name: 'Rent', regionId: 'yde', status: 'active', currency: 'XAF', balance: 8000, accountStatus: 'active');

      test('the automatic payment it makes stops in the same transaction', () async {
        await authorize(pocketId: 'p1');
        expect((await FinanceTontineAutopay.paidFromPocket('p1')).map((a) => a.tontineName), ['Family']);
        await FinancePocketService.close(rent);
        expect((await read('wallet_pockets/p1'))['status'], 'closed');
        expect((await read('tontine_autopay/t1_c'))['enabled'], isFalse);
        expect((await read('financial_accounts/wallet_c_XAF'))['balance'], 28000);
        expect(await FinanceTontineAutopay.paidFromPocket('p1'), isEmpty);
      });

      test('one paid from the wallet goes on', () async {
        await authorize();
        await FinancePocketService.close(rent);
        expect((await read('tontine_autopay/t1_c'))['enabled'], isTrue);
      });
    });

    test('which contributions are automatic, read once', () async {
      await real.doc('tontine_contributions/t1_1_c').set({'userId': 'c', 'autopay': true});
      await real.doc('tontine_contributions/t1_2_c').set({'userId': 'c'});
      expect(await FinanceTontineAutopay.automatic(['t1_1_c', 't1_2_c', '']), {'t1_1_c'});
      await real.doc('tontine_contributions/t1_1_c').delete();
      expect(await FinanceTontineAutopay.automatic(['t1_1_c']), {'t1_1_c'});
    });

    test('the next due date, as the database has it', () async {
      final now = DateTime(2026, 12, 2);
      expect((await FinanceTontineAutopay.nextDue(tontine(), now: now))?.day, 10);
      await real.doc('tontine_contributions/t1_1_c').set({'userId': 'c', 'status': 'paid'});
      await real.doc('tontine_cycles/t1_2').set(cycle(2, 'upcoming', DateTime(2027, 1, 11)));
      expect((await FinanceTontineAutopay.nextDue(tontine(), now: now))?.day, 11);
    });

    test('proposed to an active member, while a payment is to come and it is not on', () async {
      FireStoreUtils.fireStore = db;
      await real.doc('finance_settings/yde_tontines').set({
        'currencies': ['XAF'],
        'frequencies': ['monthly'],
        'paymentMethods': ['wallet'],
        'minMembers': 2,
        'maxMembers': 5,
        'autopay': {'enabled': true},
      });
      await real.doc('tontine_cycles/t1_1').update({'dueDate': Timestamp.fromDate(DateTime.now().add(const Duration(days: 9)))});
      Future<String?> proposed() async => (await FinanceTontineAutopay.toPropose('t1'))?.id;
      expect(await proposed(), 't1');
      await real.doc('tontine_members/t1_c').update({'status': 'restricted'});
      expect(await proposed(), isNull);
      await real.doc('tontine_members/t1_c').update({'status': 'active'});
      await real.doc('tontine_contributions/t1_1_c').set({'userId': 'c', 'status': 'paid'});
      expect(await proposed(), isNull, reason: 'the last cycle is paid');
      await real.doc('tontine_contributions/t1_1_c').delete();
      await authorize();
      expect(await proposed(), isNull);
    });
  });

  group('the screens', () {
    TontineAutopayOptions options({DateTime? due, int max = 7}) => TontineAutopayOptions(
          config: TontineAutopayConfig(enabled: true, maxDaysBefore: max),
          accounts: const [
            TontineAutopayAccount(balance: 1200),
            TontineAutopayAccount(pocketId: 'p1', name: 'School fees of the children and the house', balance: 900000),
          ],
          due: due ?? DateTime(2026, 12, 10),
        );

    Widget host(Widget home, {Locale locale = const Locale('en', 'US'), double scale = 1}) => GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'ar_AR': arAR},
          locale: locale,
          builder: EasyLoading.init(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: Directionality(textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr, child: child!),
            ),
          ),
          home: home,
        );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    void small(WidgetTester tester) {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      TransactionGuard.reset();
      EasyLoading.instance.animationDuration = Duration.zero;
    });

    testWidgets('the form: the consent in full, the box, the identity check, then what was shown is sent', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      final sent = <TontineAutopayChoice>[];
      int asked = 0;
      bool identity = false;
      await tester.pumpWidget(host(TontineAutopayScreen(
        tontine: tontine(),
        load: () async => options(),
        now: DateTime(2026, 12, 2, 10),
        confirmIdentity: () async {
          asked++;
          return identity;
        },
        submit: (c) async => sent.add(c),
      )));
      await settle(tester);
      String consent() => tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').firstWhere((s) => s.contains('until I stop it'));
      expect(consent(), contains('1 day(s) before each due date'));
      expect(consent(), contains('Family'));
      expect(consent(), contains('Spideli Finance wallet'));
      expect(find.textContaining('09 Dec 2026'), findsOneWidget);
      expect(find.textContaining('not enough money in this account now'), findsOneWidget);

      final button = find.text('Authorize the automatic payment');
      await tester.tap(button);
      await settle(tester);
      expect(asked, 0, reason: 'not accepted yet');
      expect(sent, isEmpty);

      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(find.textContaining('School fees').first);
      await tester.pump();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse, reason: 'another account is another sentence');
      expect(consent(), contains('School fees'));
      expect(find.textContaining('not enough money in this account now'), findsNothing);

      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(button);
      await settle(tester);
      expect(asked, 1);
      expect(sent, isEmpty, reason: 'the identity was not confirmed');

      identity = true;
      final String shown = consent();
      await tester.runAsync(() async {
        await tester.tap(button);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await settle(tester);
      expect(sent.single, (daysBefore: 1, amount: 5000, currency: 'XAF', pocketId: 'p1', consentText: shown));
      await tester.pump(const Duration(seconds: 6));
    });

    for (final (Locale locale, double scale) in const [(Locale('en', 'US'), 1.5), (Locale('ar', 'AR'), 1.5), (Locale('ar', 'AR'), 1.0)]) {
      testWidgets('the form fits a small phone: $locale, text $scale', (tester) async {
        small(tester);
        await tester.pumpWidget(host(
            TontineAutopayScreen(tontine: tontine({'name': 'The family tontine of the neighbourhood of Bastos'}), load: () async => options(due: DateTime(2026, 11, 20)), now: DateTime(2026, 12, 2, 10)),
            locale: locale,
            scale: scale));
        await settle(tester);
        for (int i = 0; i < 12; i++) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('what is shown on the tontine fits a small phone: $locale, text $scale', (tester) async {
        small(tester);
        final states = [
          null,
          record({'lastResult': 'paid', 'lastPaidAt': Timestamp.fromDate(DateTime(2026, 12, 1))}),
          record({
            'source': {'type': 'pocket', 'pocketId': 'p1', 'pocketName': 'School fees of the children and the house'},
            'lastResult': 'failed',
            'lastReason': 'insufficient_funds',
            'lastAttemptAt': Timestamp.fromDate(DateTime(2026, 12, 1)),
          }),
          record({'amount': 100}),
        ];
        await tester.pumpWidget(host(
            Scaffold(
              body: ListView(children: [
                for (final r in states)
                  TontineAutopayCard(
                      tontine: tontine(), record: r, config: const TontineAutopayConfig(enabled: true), due: DateTime(2026, 11, 20), now: DateTime(2026, 12, 2, 10), onSetUp: () {}, onStop: () {}),
              ]),
            ),
            locale: locale,
            scale: scale));
        await settle(tester);
        for (int i = 0; i < 14; i++) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('on: the account, the next date, the last result, Change and Stop', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      Widget card(TontineAutopay r, {bool offered = true}) => Scaffold(
            body: SingleChildScrollView(
              child: TontineAutopayCard(
                  tontine: tontine(), record: r, config: TontineAutopayConfig(enabled: offered), due: DateTime(2026, 12, 10), now: DateTime(2026, 12, 2, 10), onSetUp: () {}, onStop: () {}),
            ),
          );
      await tester.pumpWidget(host(card(record({'lastResult': 'failed', 'lastReason': 'insufficient_funds'}))));
      await settle(tester);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Spideli Finance wallet'), findsOneWidget);
      expect(find.textContaining('08 Dec 2026'), findsOneWidget);
      expect(find.text('Not paid'), findsOneWidget);
      expect(find.textContaining('There was not enough money'), findsOneWidget);
      expect(find.text('Change the automatic payment'), findsOneWidget);
      expect(find.text('Stop the automatic payment'), findsOneWidget);

      await tester.pumpWidget(host(card(record({'amount': 4000}))));
      await settle(tester);
      expect(find.text('Authorize the new amount'), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.textContaining('08 Dec 2026'), findsNothing);

      await tester.pumpWidget(host(card(record({'lastResult': 'failed', 'lastReason': 'insufficient_funds', 'lastCycleId': 't1_0'}))));
      await settle(tester);
      expect(find.text('Not paid'), findsNothing, reason: 'another cycle');

      const verify = 'Verify your identity to save, pay and withdraw.';
      for (final (bool? verified, TontineAutopay? r) in [(false, record()), (null, record()), (false, null), (null, null)]) {
        int taps = 0;
        await tester.pumpWidget(host(Scaffold(
          body: SingleChildScrollView(
            child: TontineAutopayCard(
                tontine: tontine(), record: r, config: const TontineAutopayConfig(enabled: true), due: null, verified: verified, onSetUp: () => taps++, onStop: () {}),
          ),
        )));
        await settle(tester);
        expect(find.text(verify), verified == false ? findsOneWidget : findsNothing, reason: 'nothing while it is not known');
        await tester.tap(find.text(r == null ? 'Set up the automatic payment' : 'Change the automatic payment'), warnIfMissed: false);
        await settle(tester);
        expect(taps, 0);
      }

      await tester.pumpWidget(host(card(record(), offered: false)));
      await settle(tester);
      expect(find.textContaining('is not offered in this region now'), findsOneWidget);
      expect(find.text('Change the automatic payment'), findsNothing);
      expect(find.text('Stop the automatic payment'), findsOneWidget);
    });

    testWidgets('proposed once; declined, never again for that tontine', (tester) async {
      addTearDown(Get.reset);
      FinanceService.debugUid = 'c';
      addTearDown(() => FinanceService.debugUid = null);
      await Preferences.initPref();
      TontineAutopayOffer.reset();
      await tester.pumpWidget(host(const Scaffold()));
      await settle(tester);
      int reads = 0;
      Future<void> offer() => TontineAutopayOffer.show('t1', route: Get.currentRoute, read: () async {
            reads++;
            return tontine();
          }, verified: () async => true);
      final first = offer();
      await settle(tester);
      expect(find.text('Pay automatically from now on?'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await settle(tester);
      await first;
      // Another session.
      TontineAutopayOffer.reset();
      await offer();
      await settle(tester);
      expect(reads, 1);
      expect(find.text('Pay automatically from now on?'), findsNothing);
    });
  });
}
