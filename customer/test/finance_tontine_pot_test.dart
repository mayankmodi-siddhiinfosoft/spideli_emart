// F31 (APP-SPEC-F31-TONTINE-POT-DURATION-RESTART): the pot and the duration
// of a tontine, its plan, the payouts per beneficiary, and the restart.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime? _d(dynamic v) => v is DateTime ? v : (v is Timestamp ? v.toDate() : null);

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

Matcher _message(String message) => throwsA(isA<FinanceException>().having((e) => e.details['message'], 'message', message));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(FakeFirebaseFirestore.new);

  final settings = <String, dynamic>{
    'currencies': ['XAF'],
    'frequencies': ['monthly'],
    'paymentMethods': ['wallet'],
    'payoutOrderMethods': ['fixed', 'random'],
    'minMembers': 2,
    'maxMembers': 30,
    'minContribution': {'XAF': 1000},
    'commissionPercent': 5,
    'pot': {'enabled': true, 'maxCycles': 24},
    'restart': {'enabled': true},
  };

  // 5 members, a pot of 9,000 over 3 cycles: 3,000 each, cycles pay 1, 2, 2.
  Map<String, dynamic> tontineDoc([Map<String, dynamic> extra = const {}]) => {
        'id': 't1',
        'name': 'Family',
        'currency': 'XAF',
        'contributionAmount': 3000,
        'potAmount': 9000,
        'durationCycles': 3,
        'frequency': 'monthly',
        'membersLimit': 6,
        'payoutOrderMethod': 'fixed',
        'status': 'active',
        'currentCycle': 1,
        'adminIds': ['a'],
        'memberIds': ['a', 'b', 'c', 'd', 'e'],
        'createdBy': 'a',
        'regionId': 'yde',
        'commissionPercent': 5,
        'startDate': Timestamp.fromDate(DateTime(2026, 12, 10)),
        ...extra,
      };
  Tontine tontine([Map<String, dynamic> extra = const {}]) => Tontine.fromMap(tontineDoc(extra), _d);
  FinanceWrite one(List<FinanceWrite> ws, String path) => ws.singleWhere((w) => w.path == path);

  group('the plan', () {
    test('members paid in each cycle: the spec\'s tables', () {
      expect(TontinePlan.counts(18, 12), [1, 2, 1, 2, 1, 2, 1, 2, 1, 2, 1, 2]);
      expect(TontinePlan.counts(20, 12), [1, 2, 2, 1, 2, 2, 1, 2, 2, 1, 2, 2]);
      expect(TontinePlan.counts(5, 3), [1, 2, 2]);
      expect(TontinePlan.counts(7, 7), List.filled(7, 1));
      for (final (m, d) in [(18, 12), (20, 12), (5, 3), (7, 7), (30, 7)]) {
        expect(TontinePlan.counts(m, d).fold<int>(0, (a, n) => a + n), m, reason: 'everybody receives exactly once ($m/$d)');
      }
      expect(TontinePlan.counts(0, 3), isEmpty);
    });

    test('the fund after each cycle: never negative, ends at 0', () {
      // The client's example: 18 members, 12 months, 100,000 a month, a pot of 1,200,000.
      expect(TontinePlan.fundAfter(18, 12, 100000, 1200000), [for (int k = 0; k < 12; k++) k.isEven ? 600000 : 0]);
      expect(TontinePlan.fundAfter(5, 3, 3000, 9000), [6000, 3000, 0]);
      expect(TontinePlan.fundAfter(7, 7, 1000, 7000), List.filled(7, 0));
      final f = TontinePlan.fundAfter(20, 12, 5000, 60000);
      expect(f.every((x) => x >= 0), isTrue);
      expect(f.last, 0);
    });

    test('beneficiaries in payout order, and the cycle of each', () {
      final plan = TontinePlan.beneficiaries(['a', 'b', 'c', 'd', 'e'], 3);
      expect(plan, [
        ['a'],
        ['b', 'c'],
        ['d', 'e'],
      ]);
      expect(TontinePlan.cycleOf('c', plan), 2);
      expect(TontinePlan.cycleOf('z', plan), isNull);
    });

    test('the contribution is pot / duration, whole only; the nearest pots are proposed', () {
      expect(TontinePlan.contribution(9000, 3), 3000);
      expect(TontinePlan.contribution(10000, 3), isNull, reason: '3,333.33');
      expect(TontinePlan.nearestPots(10000, 3), [9999, 10002]);
      expect(TontinePlan.nearestPots(10000, 3, min: 3400), [10200], reason: 'both give at least the minimum');
      expect(TontinePlan.nearestPots(10000, 3, min: 3300), [9999, 10002]);
      expect(TontinePlan.nearestPots(9000, 3), isEmpty);
    });
  });

  group('the region\'s settings', () {
    test('read tolerantly; all off when missing', () {
      // As the security rules read them: nested, exactly true, maxCycles a number.
      final on = TontineConfig.parse({...settings, 'pot': {'enabled': true, 'maxCycles': 24.7}, 'restart': {'enabled': true}})!;
      expect((on.potEnabled, on.potMaxCycles, on.restartEnabled), (true, 24, true));
      final loose = TontineConfig.parse({...settings, 'pot': {'enabled': 'true'}, 'restart': {'enabled': 1}, 'pot.enabled': true})!;
      expect((loose.potEnabled, loose.restartEnabled), (false, false));
      expect(TontineConfig.parse({...settings, 'pot': {'enabled': true, 'maxCycles': 0}})!.potEnabled, isFalse, reason: 'the rules accept no duration');
      final off = TontineConfig.parse({...settings}..remove('pot')..remove('restart'))!;
      expect((off.potEnabled, off.potMaxCycles, off.restartEnabled), (false, null, false));
      final text = TontineConfig.parse({...settings, 'pot': {'enabled': true, 'maxCycles': '24'}})!;
      expect((text.potEnabled, text.potMaxCycles), (true, null), reason: 'not a number: no limit');
    });
  });

  group('creating', () {
    final cfg = TontineConfig.parse(settings)!;
    String? problem(int pot, int duration, [int limit = 10]) => TontinePlan.problem(pot: pot, duration: duration, membersLimit: limit, cfg: cfg, currency: 'XAF');

    test('refused: not whole, below the minimum, too long, fewer members than cycles but not whole rounds, more than 6 in a cycle', () {
      expect(problem(9000, 3), isNull);
      expect(problem(10000, 3), 'pot_not_whole');
      expect(problem(2000, 4), 'pot_below_minimum', reason: '500 < 1,000');
      expect(problem(25000, 25, 30), 'pot_too_long');
      // Client point 69: 2 members cannot share 3 cycles in whole rounds.
      expect(problem(9000, 3, 2), 'pot_cycles_not_multiple');
      expect(problem(9000, 3, 19), 'pot_too_many_per_cycle', reason: 'ceil(19 / 3) = 7');
      expect(problem(9000, 3, 18), isNull, reason: '6 a cycle at most');
      expect(problem(0, 3), 'pot_missing');
    });

    test('the tontine carries the pot and the duration; a restart its link and round; none without', () {
      List<FinanceWrite> create({int pot = 0, int duration = 0, String? previous, int round = 0}) => TontineWrites.create(
            tontineId: 'x',
            uid: 'a',
            displayName: 'Awa',
            email: '',
            name: 'Family',
            description: '',
            rules: '',
            contributionAmount: 3000,
            currency: 'XAF',
            frequency: 'monthly',
            membersLimit: 5,
            payoutOrderMethod: 'fixed',
            startDate: DateTime(2027, 1, 1),
            potAmount: pot,
            durationCycles: duration,
            previousTontineId: previous,
            round: round,
          );
      final t = one(create(pot: 9000, duration: 3, previous: 'old', round: 2), 'tontines/x').data;
      expect((t['potAmount'], t['durationCycles'], t['contributionAmount'], t['previousTontineId'], t['round']), (9000, 3, 3000, 'old', 2));
      final older = one(create(), 'tontines/x').data;
      for (final k in ['potAmount', 'durationCycles', 'previousTontineId', 'round']) {
        expect(older.containsKey(k), isFalse, reason: k);
      }
    });

    test('invitations carry the pot, the duration and a restart\'s link', () {
      final w = TontineWrites.invite(
          t: tontine({'status': 'forming', 'previousTontineId': 'old', 'round': 2}), inviterUid: 'a', inviterName: 'Awa', inviteeUid: 'f', inviteeName: 'Fa', inviteeEmail: '').single;
      expect((w.data['potAmount'], w.data['durationCycles'], w.data['contributionAmount'], w.data['previousTontineId'], w.data['round']), (9000, 3, 3000, 'old', 2));
      final older = TontineWrites.invite(t: tontine({'status': 'forming', 'potAmount': null, 'durationCycles': null}), inviterUid: 'a', inviterName: 'Awa', inviteeUid: 'f', inviteeName: 'Fa', inviteeEmail: '').single;
      expect(older.data.keys.toSet().intersection({'potAmount', 'durationCycles', 'previousTontineId', 'round'}), isEmpty);
    });
  });

  group('starting', () {
    test('one cycle per cycle of the duration, with its beneficiaries', () {
      final ws = TontineWrites.start(t: tontine({'status': 'forming', 'currentCycle': 0}), order: const ['c', 'a', 'b', 'e', 'd'], now: DateTime(2026, 12, 1));
      final cycles = ws.where((w) => w.path.startsWith('tontine_cycles/')).toList();
      expect(cycles.map((w) => w.path), ['tontine_cycles/t1_1', 'tontine_cycles/t1_2', 'tontine_cycles/t1_3']);
      expect(cycles.map((w) => w.data['beneficiaryUserIds']), [
        ['c'],
        ['a', 'b'],
        ['e', 'd'],
      ]);
      expect(cycles.map((w) => w.data['beneficiaryUserId']), ['c', 'a', 'e']);
      expect(cycles.map((w) => w.data['expectedAmount']).toSet(), {15000});
      expect(cycles.map((w) => w.data['status']), ['collecting', 'upcoming', 'upcoming']);
      expect(cycles.map((w) => (w.data['dueDate'] as Timestamp).toDate()), [DateTime(2026, 12, 10), DateTime(2027, 1, 10), DateTime(2027, 2, 10)]);
    });

    test('refused with fewer members than cycles, or more than 6 in a cycle', () {
      final cfg = TontineConfig.parse(settings)!;
      expect(TontineActions.startBlocker(tontine({'status': 'forming', 'memberIds': ['a', 'b']}), 'a', cfg, const ['a', 'b']), TontinePlan.tooFewMembers);
      expect(TontinePlan.tooFewMembers.replaceAll('@n', '3'), 'At least 3 members are needed for 3 cycles');
      final many = [for (int i = 0; i < 19; i++) 'm$i'];
      expect(TontineActions.startBlocker(tontine({'status': 'forming', 'memberIds': many, 'adminIds': ['m0']}), 'm0', cfg, many), TontinePlan.tooManyPerCycle);
      expect(TontineActions.startBlocker(tontine({'status': 'forming'}), 'a', cfg, const ['a', 'b', 'c', 'd', 'e']), isNull);
    });

    test('an older tontine still has one cycle per member and no list', () {
      final ws = TontineWrites.start(t: tontine({'status': 'forming', 'potAmount': null, 'durationCycles': null}), order: const ['c', 'a', 'b', 'e', 'd'], now: DateTime(2026, 12, 1));
      final cycles = ws.where((w) => w.path.startsWith('tontine_cycles/')).toList();
      expect(cycles, hasLength(5));
      expect(cycles.every((w) => !w.data.containsKey('beneficiaryUserIds')), isTrue);
    });
  });

  group('the contribution that completes a cycle', () {
    Map<String, dynamic> cycle2({int collected = 12000}) => {
          'id': 't1_2',
          'tontineId': 't1',
          'number': 2,
          'beneficiaryUserId': 'b',
          'beneficiaryUserIds': ['b', 'c'],
          'expectedAmount': 15000,
          'collectedAmount': collected,
          'status': 'collecting',
        };

    test('one payout of the pot per beneficiary, never one for the cycle', () {
      final p = TontineWrites.contribute(t: tontine({'currentCycle': 2}), cycle: cycle2(), uid: 'e', walletId: 'wallet_e_XAF', funding: const FinanceFunding.wallet());
      expect(one(p.writes, 'tontine_cycles/t1_2').data['status'], 'payout_pending');
      final payouts = p.writes.where((w) => w.path.startsWith('tontine_payouts/')).toList();
      expect(payouts.map((w) => w.path), ['tontine_payouts/t1_2_b', 'tontine_payouts/t1_2_c']);
      for (final w in payouts) {
        expect((w.op, w.data['amount'], w.data['status'], w.data['cycleId'], w.data['cycleNumber']), ('create', 9000, 'pending_approval', 't1_2', 2));
      }
      expect(payouts.map((w) => w.data['beneficiaryUserId']), ['b', 'c']);
      expect(one(p.writes, 'tontine_payouts/t1_2_b').data.keys.toSet(), {'id', 'tontineId', 'cycleId', 'cycleNumber', 'beneficiaryUserId', 'amount', 'currency', 'status', 'createdAt'});
    });

    test('a payout the job made is left as it is; no payout before the last contribution', () {
      final p = TontineWrites.contribute(
          t: tontine({'currentCycle': 2}), cycle: cycle2(), uid: 'e', walletId: 'wallet_e_XAF', funding: const FinanceFunding.wallet(), existingPayouts: {'t1_2_b'});
      expect(p.writes.where((w) => w.path.startsWith('tontine_payouts/')).map((w) => w.path), ['tontine_payouts/t1_2_c']);
      final early = TontineWrites.contribute(t: tontine({'currentCycle': 2}), cycle: cycle2(collected: 9000), uid: 'e', walletId: 'wallet_e_XAF', funding: const FinanceFunding.wallet());
      expect(early.writes.where((w) => w.path.startsWith('tontine_payouts/')), isEmpty);
    });
  });

  group('approving', () {
    final cycle = {'id': 't1_2', 'tontineId': 't1', 'number': 2, 'beneficiaryUserIds': ['b', 'c'], 'expectedAmount': 15000, 'collectedAmount': 15000, 'status': 'payout_pending'};
    Map<String, dynamic> payout(String uid, [String status = 'pending_approval']) =>
        {'id': 't1_2_$uid', 'tontineId': 't1', 'cycleId': 't1_2', 'cycleNumber': 2, 'beneficiaryUserId': uid, 'amount': 9000, 'status': status};

    test('the cycle closes only with its last payout', () {
      expect(TontineWrites.lastOfCycle(cycle, 't1_2_b', {'t1_2_b': payout('b'), 't1_2_c': payout('c')}), isFalse);
      expect(TontineWrites.lastOfCycle(cycle, 't1_2_c', {'t1_2_b': payout('b', 'paid'), 't1_2_c': payout('c')}), isTrue);
    });

    test('checks: the beneficiary is the cycle\'s, the cycle awaits its payouts, the pot holds enough', () {
      final t = tontine({'currentCycle': 2});
      expect(TontineWrites.potApproveBlocker(t, cycle, payout('b'), 'a', 9000), isNull);
      expect(TontineWrites.potApproveBlocker(t, cycle, payout('b'), 'a', 8999), 'insufficient_funds');
      expect(TontineWrites.potApproveBlocker(t, cycle, payout('d'), 'a', 9000), 'invalid_state');
      expect(TontineWrites.potApproveBlocker(t, {...cycle, 'collectedAmount': 12000}, payout('b'), 'a', 9000), 'invalid_state');
      expect(TontineWrites.potApproveBlocker(t, {...cycle, 'status': 'collecting'}, payout('b'), 'a', 9000), 'invalid_state');
      expect(TontineWrites.potApproveBlocker(t, cycle, payout('b'), 'b', 9000), 'permission_denied');
      expect(TontineWrites.potApproveBlocker(tontine({'currentCycle': 1}), cycle, payout('b'), 'a', 9000), 'invalid_state');
    });

    test('nobody leaves or is removed once a tontine with a pot has started', () {
      final t = tontine({'type': 'association'});
      expect(TontineWrites.removeBlocker(t, 'a', 'b'), 'invalid_state');
      expect(TontineWrites.removeBlocker(tontine({'type': 'association', 'status': 'forming'}), 'a', 'b'), isNull);
      expect(TontineWrites.removeBlocker(tontine({'type': 'association', 'potAmount': null, 'durationCycles': null}), 'a', 'b'), isNull, reason: 'an older tontine: as before');
    });
  });

  group('against a database', () {
    late FakeFirebaseFirestore db;
    Future<Map<String, dynamic>> read(String path) async => (await db.doc(path).get()).data() ?? const {};
    Future<int> balance(String account) async => FinanceSummary.intOf((await read('financial_accounts/$account'))['balance']);

    Future<void> account(String id, int balance, [Map<String, dynamic> extra = const {}]) =>
        db.doc('financial_accounts/$id').set({'id': id, 'currency': 'XAF', 'status': 'active', 'balance': balance, ...extra});
    Future<void> wallet(String uid, int balance) => account('wallet_${uid}_XAF', balance, {'userId': uid, 'kind': 'wallet'});

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'a';
      FinanceService.debugUid = 'a';
      FinanceGroupService.debugDb = db;
      FinanceGroupService.debugUid = 'a';
      FinancePaymentService.debugDb = db;
      FinancePeople.debugDb = db;
      FinancePeople.reset();
      await db.doc('finance_settings/yde_tontines').set({...settings, 'regionId': 'yde', 'module': 'tontines'});
      await db.doc('tontines/t1').set(tontineDoc());
      for (final (i, uid) in ['a', 'b', 'c', 'd', 'e'].indexed) {
        await db.doc('tontine_members/t1_$uid').set({'id': 't1_$uid', 'tontineId': 't1', 'userId': uid, 'status': 'active', 'payoutPosition': i + 1});
      }
      await account('tontine_t1', 0, {'kind': 'tontine_pot', 'refId': 't1'});
      await account('platform_XAF', 0, {'kind': 'platform'});
    });

    tearDown(() {
      FinanceService.debugUid = null;
      FinanceGroupService.debugDb = null;
      FinanceGroupService.debugUid = null;
      FinancePaymentService.debugDb = null;
      FinancePeople.debugDb = null;
      FinancePeople.reset();
    });

    test('start: refused with fewer active members than cycles, then the cycles of the plan', () async {
      await db.doc('tontines/t1').set(tontineDoc({'status': 'forming', 'currentCycle': 0, 'memberIds': ['a', 'b']}));
      await expectLater(FinanceGroupService.start('t1'), _message('At least 3 members are needed for 3 cycles'));
      expect((await db.collection('tontine_cycles').get()).docs, isEmpty);
      await db.doc('tontines/t1').set(tontineDoc({'status': 'forming', 'currentCycle': 0}));
      await FinanceGroupService.start('t1');
      expect((await read('tontines/t1'))['status'], 'active');
      expect((await db.collection('tontine_cycles').get()).docs.map((d) => d.id).toSet(), {'t1_1', 't1_2', 't1_3'});
      expect((await read('tontine_cycles/t1_2'))['beneficiaryUserIds'], ['b', 'c']);
      expect((await read('tontine_cycles/t1_3'))['beneficiaryUserIds'], ['d', 'e']);
    });

    test('start: a member without an active membership is refused before anything is written', () async {
      await db.doc('tontines/t1').set(tontineDoc({'status': 'forming', 'currentCycle': 0, 'payoutOrderMethod': 'random'}));
      await db.doc('tontine_members/t1_e').update({'status': 'restricted'});
      await expectLater(FinanceGroupService.start('t1'), _message(TontinePlan.inactiveMember));
      expect((await db.collection('tontine_cycles').get()).docs, isEmpty);
      await db.doc('tontine_members/t1_e').update({'status': 'active'});
      await FinanceGroupService.start('t1');
      final drawn = [for (final n in [1, 2, 3]) ...List<String>.from((await read('tontine_cycles/t1_$n'))['beneficiaryUserIds'] as List)];
      expect(drawn.toSet(), {'a', 'b', 'c', 'd', 'e'}, reason: 'drawn from memberIds');
    });

    test('the last contribution of cycle 2 makes its two payouts', () async {
      FinanceGroupService.debugUid = 'e';
      TransactionGuard.uid = () => 'e';
      addTearDown(() => FinanceRequestKeys.done('tontine.contribute:e/t1_2'));
      await db.doc('tontines/t1').update({'currentCycle': 2});
      await db.doc('tontine_cycles/t1_2').set({
        'id': 't1_2',
        'tontineId': 't1',
        'number': 2,
        'beneficiaryUserId': 'b',
        'beneficiaryUserIds': ['b', 'c'],
        'expectedAmount': 15000,
        'collectedAmount': 12000,
        'currency': 'XAF',
        'status': 'collecting',
      });
      await wallet('e', 5000);
      expect((await FinanceGroupService.contributeToTontine('t1', 't1_2', const FinanceFunding.wallet()))['status'], 'succeeded');
      expect((await read('tontine_cycles/t1_2'))['status'], 'payout_pending');
      expect((await read('tontine_payouts/t1_2_b'))['amount'], 9000);
      expect((await read('tontine_payouts/t1_2_c'))['beneficiaryUserId'], 'c');
      expect(await read('tontine_payouts/t1_2'), isEmpty, reason: 'no payout of the whole cycle');
    });

    group('payouts', () {
      Future<void> cycleAwaiting(int n, List<String> beneficiaries, {int pot = 21000}) async {
        await db.doc('tontines/t1').update({'currentCycle': n});
        await db.doc('financial_accounts/tontine_t1').update({'balance': pot});
        await db.doc('tontine_cycles/t1_$n').set({
          'id': 't1_$n',
          'tontineId': 't1',
          'number': n,
          'beneficiaryUserId': beneficiaries.first,
          'beneficiaryUserIds': beneficiaries,
          'expectedAmount': 15000,
          'collectedAmount': 15000,
          'status': 'payout_pending',
        });
        for (final b in beneficiaries) {
          await db.doc('tontine_payouts/t1_${n}_$b').set(
              {'id': 't1_${n}_$b', 'tontineId': 't1', 'cycleId': 't1_$n', 'cycleNumber': n, 'beneficiaryUserId': b, 'amount': 9000, 'currency': 'XAF', 'status': 'pending_approval'});
        }
      }

      test('cycle 2: each payout on its own, commission on each; the cycle closes after the last, cycle 3 opens', () async {
        await cycleAwaiting(2, ['b', 'c']);
        await db.doc('tontine_cycles/t1_3').set({'id': 't1_3', 'tontineId': 't1', 'number': 3, 'status': 'upcoming', 'dueDate': Timestamp.fromDate(DateTime(2027, 2, 10))});
        await wallet('b', 0);
        await FinanceGroupService.approvePayout('t1_2_b');
        expect(await balance('tontine_t1'), 12000);
        expect(await balance('wallet_b_XAF'), 8550);
        expect(await balance('platform_XAF'), 450);
        final pb = await read('tontine_payouts/t1_2_b');
        expect((pb['status'], pb['amount'], pb['grossAmount'], pb['commission'], pb['approvedBy']), ('paid', 8550, 9000, 450, 'a'));
        expect((await read('tontine_cycles/t1_2'))['status'], 'payout_pending', reason: 'c is not paid yet');
        expect((await read('tontine_cycles/t1_3'))['status'], 'upcoming');
        expect((await read('tontines/t1'))['currentCycle'], 2);

        await FinanceGroupService.approvePayout('t1_2_c');
        expect(await balance('tontine_t1'), 3000, reason: 'the fund after cycle 2');
        expect(await balance('wallet_c_XAF'), 8550, reason: 'opened by the payout');
        expect(await balance('platform_XAF'), 900);
        expect((await read('tontine_cycles/t1_2'))['status'], 'paid');
        expect((await read('tontine_cycles/t1_3'))['status'], 'collecting');
        final t = await read('tontines/t1');
        expect((t['currentCycle'], t['status'], (t['nextDueAt'] as Timestamp).toDate()), (3, 'active', DateTime(2027, 2, 10)));
        final txs = (await db.collection('ledger_transactions').get()).docs.map((d) => d.data()).toList();
        expect(txs.map((x) => (x['type'], (x['lines'] as List).first['amount'])), [('tontine_payout', 9000), ('tontine_payout', 9000)], reason: 'gross = the pot');
      });

      test('the last cycle completes the tontine; the fund ends at 0', () async {
        await cycleAwaiting(3, ['d', 'e'], pot: 18000);
        await FinanceGroupService.approvePayout('t1_3_e');
        expect((await read('tontines/t1'))['status'], 'active');
        await FinanceGroupService.approvePayout('t1_3_d');
        expect((await read('tontines/t1'))['status'], 'completed');
        expect(await balance('tontine_t1'), 0);
      });

      test('never more than the pot holds', () async {
        await cycleAwaiting(2, ['b', 'c'], pot: 8000);
        await expectLater(FinanceGroupService.approvePayout('t1_2_b'), _reason('insufficient_funds'));
        expect((await read('tontine_payouts/t1_2_b'))['status'], 'pending_approval');
        expect(await balance('tontine_t1'), 8000);
      });
    });

    group('penalties shared between two beneficiaries', () {
      Future<void> penalty(String beneficiary) => db.doc('tontine_penalties/t1_2_e_$beneficiary').set({
            'id': 't1_2_e_$beneficiary',
            'tontineId': 't1',
            'tontineName': 'Family',
            'cycleId': 't1_2',
            'cycleNumber': 2,
            'userId': 'e',
            'beneficiaryUserId': beneficiary,
            'regionId': 'yde',
            'currency': 'XAF',
            'amount': 250,
            'status': 'owed',
          });

      setUp(() async {
        FinanceGroupService.debugUid = 'e';
        TransactionGuard.uid = () => 'e';
        await penalty('b');
        await penalty('c');
      });

      tearDown(() {
        for (final b in ['b', 'c']) {
          FinanceRequestKeys.done(FinanceRequestKeys.intentOf('tontine.penalty', 'e/t1_2_e_$b', 0, const {'method': 'wallet'}));
        }
      });

      test('shown together', () async {
        final groups = TontinePenalty.grouped(await FinanceGroupService.myPenalties('t1').first);
        expect(groups.single.map((p) => p.beneficiaryUserId).toSet(), {'b', 'c'});
      });

      test('paid one after the other; stops at the first that fails and says what was paid', () async {
        await wallet('e', 300);
        final r = await FinanceGroupService.payPenaltiesInTurn(['t1_2_e_b', 't1_2_e_c']);
        expect(r.paid, ['t1_2_e_b']);
        expect(r.error, isA<FinanceException>().having((e) => e.reason, 'reason', 'finance_wallet_insufficient'));
        expect((await read('tontine_penalties/t1_2_e_c'))['status'], 'owed');
        await db.doc('financial_accounts/wallet_e_XAF').update({'balance': 300});
        final again = await FinanceGroupService.payPenaltiesInTurn(['t1_2_e_c']);
        expect(again.paid, ['t1_2_e_c']);
        expect(again.error, isNull);
        expect(await balance('wallet_b_XAF'), 250);
        expect(await balance('wallet_c_XAF'), 250);
        expect(await balance('wallet_e_XAF'), 50);
      });
    });

    group('restart', () {
      setUp(() async {
        await Preferences.initPref();
        await db.doc('users/a').set({'id': 'a', 'regionIds': ['yde']});
        Constant.userModel = UserModel(id: 'a', regionIds: ['yde']);
        FinanceRegion.uidSource = () => 'a';
        await db.doc('tontines/t1').set(tontineDoc({'status': 'completed', 'currentCycle': 3}));
      });

      tearDown(() => Constant.userModel = null);

      Future<({String id, List<String> notInvited, bool already})> restart({int pot = 12000, int duration = 4, String previous = 't1'}) => FinanceGroupService.restartTontine(
            previousId: previous,
            name: 'Family 2',
            description: '',
            rules: '',
            contributionAmount: pot ~/ duration,
            frequency: 'monthly',
            membersLimit: 6,
            payoutOrderMethod: 'fixed',
            startDate: DateTime(2027, 3, 1),
            potAmount: pot,
            durationCycles: duration,
            invitees: {'b': (name: 'Bea', email: 'b@x.com'), 'f': (name: 'Fred', email: 'f@x.com'), 'a': (name: 'Me', email: '')},
          );

      test('a new tontine forming, linked, every chosen member invited again; the old one unchanged', () async {
        final before = await read('tontines/t1');
        final r = await restart();
        expect((r.id, r.already), ('t1_r2', false), reason: 'the id the rules require');
        expect(r.notInvited, isEmpty);
        final t = await read('tontines/${r.id}');
        expect((t['status'], t['previousTontineId'], t['round'], t['potAmount'], t['durationCycles'], t['contributionAmount']), ('forming', 't1', 2, 12000, 4, 3000));
        expect((t['currency'], t['type'], t['regionId'], t['createdBy'], t['commissionPercent']), ('XAF', 'group', 'yde', 'a', 5.0));
        expect((await read('financial_accounts/tontine_${r.id}'))['balance'], 0, reason: 'its own pot account');
        for (final uid in ['b', 'f']) {
          final m = await read('tontine_members/${r.id}_$uid');
          expect((m['status'], m['potAmount'], m['durationCycles'], m['previousTontineId'], m['round']), ('invited', 12000, 4, 't1', 2));
        }
        expect((await read('tontine_members/${r.id}_a'))['role'], 'admin', reason: 'the creator is not invited');
        expect(await read('tontines/t1'), before);
        expect((await db.collection('tontine_cycles').where('tontineId', isEqualTo: r.id).get()).docs, isEmpty, reason: 'nothing copied');
        expect(await FinanceGroupService.restartOf('t1').first, isA<Tontine>().having((x) => x.id, 'id', r.id));
      });

      test('once only, by its creator, finished, in its region', () async {
        await restart();
        // Restarted already (here, or on another device): that one, nobody invited again.
        await db.doc('tontine_members/t1_r2_b').delete();
        final again = await restart(pot: 9000, duration: 3);
        expect((again.id, again.already), ('t1_r2', true));
        expect((await read('tontines/t1_r2'))['potAmount'], 12000);
        expect(await read('tontine_members/t1_r2_b'), isEmpty);
        FinanceGroupService.debugUid = 'b';
        await expectLater(restart(), _reason('invalid_state'));
        FinanceGroupService.debugUid = 'a';
        await db.doc('tontines/t2').set(tontineDoc({'id': 't2', 'status': 'active'}));
        await expectLater(restart(previous: 't2'), _reason('invalid_state'));
        await db.doc('tontines/t3').set(tontineDoc({'id': 't3', 'status': 'completed', 'regionId': null}));
        await expectLater(restart(previous: 't3'), _reason('invalid_state'));
      });

      test('what an invitation shows as changed, and who is offered Restart', () {
        final old = tontineDoc({'contributionAmount': 100000, 'potAmount': 1200000, 'durationCycles': 12});
        final invitation = {'contributionAmount': 120000, 'potAmount': 1440000, 'durationCycles': 12, 'frequency': 'monthly', 'membersLimit': 6, 'payoutOrderMethod': 'fixed', 'commissionPercent': 5, 'currency': 'XAF'};
        expect(TontineRestart.changed(old, invitation), ['potAmount', 'contributionAmount']);
        final cfg = TontineConfig.parse(settings)!;
        final done = tontine({'status': 'completed'});
        expect(TontineRestart.offered(done, 'a', cfg, restarted: false), isTrue);
        expect(TontineRestart.offered(done, 'b', cfg, restarted: false), isFalse, reason: 'the creator only');
        expect(TontineRestart.offered(done, 'a', cfg, restarted: true), isFalse);
        expect(TontineRestart.offered(tontine(), 'a', cfg, restarted: false), isFalse, reason: 'not finished');
        expect(TontineRestart.offered(tontine({'status': 'completed', 'regionId': ''}), 'a', cfg, restarted: false), isFalse, reason: 'no region');
        expect(TontineRestart.offered(done, 'a', TontineConfig.parse({...settings, 'restart': {'enabled': false}}), restarted: false), isFalse);
        expect(TontineRestart.nextRound(done), 2);
        expect(TontineRestart.nextRound(tontine({'round': 2})), 3);
      });
    });
  });
}
