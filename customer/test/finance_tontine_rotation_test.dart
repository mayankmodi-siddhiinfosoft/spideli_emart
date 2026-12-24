// Client point 69: a tontine with a pot and fewer members than cycles. The
// client's case: 3 members pay 1,000 a month and the pot of 3,000 goes to
// one of them each month, over 12 (or 6) months, so each receives it 4 (or 2)
// times, in the same order every round. With at least one member per cycle,
// F31 is unchanged (18 members over 12 months still pay 100,000).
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
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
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
    'minContribution': {'XAF': 250},
    'pot': {'enabled': true, 'maxCycles': 24},
  };
  final cfg = TontineConfig.parse(settings)!;
  String? problem(int pot, int duration, int limit, {TontineConfig? config}) =>
      TontinePlan.problem(pot: pot, duration: duration, membersLimit: limit, cfg: config ?? cfg, currency: 'XAF');

  // The client's tontine: 3 places, a pot of 3,000 over 12 months, 1,000 each.
  Map<String, dynamic> tontineDoc([Map<String, dynamic> extra = const {}]) => {
        'id': 't1',
        'name': 'Family',
        'currency': 'XAF',
        'contributionAmount': 1000,
        'potAmount': 3000,
        'durationCycles': 12,
        'frequency': 'monthly',
        'membersLimit': 3,
        'payoutOrderMethod': 'fixed',
        'status': 'forming',
        'currentCycle': 0,
        'type': 'group',
        'adminIds': ['a'],
        'memberIds': ['a', 'b', 'c'],
        'createdBy': 'a',
        'regionId': 'yde',
        'commissionPercent': 0,
        'penaltyAmount': 0,
        'penaltyGraceDays': 0,
        'startDate': Timestamp.fromDate(DateTime(2027, 1, 10)),
        ...extra,
      };
  Tontine tontine([Map<String, dynamic> extra = const {}]) => Tontine.fromMap(tontineDoc(extra), _d);
  const order = ['c', 'a', 'b'];
  List<List<String>> rounds(List<String> order, int duration) => [
        for (int k = 0; k < duration; k++) [order[k % order.length]],
      ];

  group('the plan', () {
    test('fewer members than cycles: one a cycle, the same order every round, the fund 0 after each', () {
      expect(TontinePlan.counts(3, 12), List.filled(12, 1));
      expect(TontinePlan.counts(3, 6), List.filled(6, 1));
      expect(TontinePlan.counts(5, 12), isEmpty, reason: '12 is not a multiple of 5');
      expect(TontinePlan.beneficiaries(order, 12), rounds(order, 12));
      expect(TontinePlan.beneficiaries(order, 6), rounds(order, 6));
      expect(TontinePlan.beneficiaries(const ['a', 'b', 'c', 'd', 'e'], 12), isEmpty);
      final plan = TontinePlan.beneficiaries(order, 12);
      for (final uid in order) {
        expect(plan.where((b) => b.single == uid).length, 4, reason: '$uid receives 4 times');
      }
      expect(TontinePlan.fundAfter(3, 12, 1000, 3000), List.filled(12, 0));
      expect(TontinePlan.fundAfter(3, 6, 1000, 3000), List.filled(6, 0));
      expect(TontinePlan.fundAfter(4, 12, 750, 3000), List.filled(12, 0));
      expect((TontinePlan.repeats(3, 12), TontinePlan.turns(3, 12), TontinePlan.turns(3, 6), TontinePlan.turns(4, 12)), (true, 4, 2, 3));
      expect((TontinePlan.repeats(12, 12), TontinePlan.turns(12, 12), TontinePlan.turns(18, 12), TontinePlan.turns(5, 12)), (false, 1, 1, 1));
    });

    test('at least one member per cycle: as F31', () {
      expect(TontinePlan.counts(18, 12), [1, 2, 1, 2, 1, 2, 1, 2, 1, 2, 1, 2]);
      expect(TontinePlan.counts(12, 12), List.filled(12, 1));
      expect(TontinePlan.fundAfter(18, 12, 100000, 1200000), [for (int k = 0; k < 12; k++) k.isEven ? 600000 : 0]);
      expect(TontinePlan.beneficiaries(const ['a', 'b', 'c', 'd', 'e'], 3), [
        ['a'],
        ['b', 'c'],
        ['d', 'e'],
      ]);
    });

    test('the contribution: the pot / the members when fewer than the cycles, else / the cycles', () {
      expect(TontinePlan.contribution(3000, 12, members: 3), 1000);
      expect(TontinePlan.contribution(3000, 6, members: 3), 1000);
      expect(TontinePlan.contribution(3000, 12, members: 4), 750);
      expect(TontinePlan.contribution(3000, 12, members: 12), 250);
      expect(TontinePlan.contribution(3000, 12), 250, reason: 'without members: pot / cycles');
      expect(TontinePlan.contribution(3500, 12, members: 3), isNull, reason: '1,166.67');
      expect(TontinePlan.contribution(3000, 12, members: 5), isNull, reason: 'not whole rounds');
      // The client's F31 example, unchanged: 18 members, 12 months, a pot of 1,200,000.
      expect(TontinePlan.contribution(1200000, 12, members: 18), 100000);
      expect(TontinePlan.nearestPots(3500, TontinePlan.divisor(3, 12), min: 1000), [3498, 3501], reason: 'the nearest pots 3 members divide');
      expect((TontinePlan.divisor(3, 12), TontinePlan.divisor(18, 12)), (3, 12));
    });
  });

  group('creating', () {
    test('the client\'s case is accepted; fewer members only in whole rounds, of a pot they divide', () {
      expect(problem(3000, 12, 3), isNull);
      expect(problem(3000, 6, 3), isNull);
      expect(problem(3000, 12, 4), isNull, reason: '750 each, 3 turns');
      expect(problem(3000, 12, 5), 'pot_cycles_not_multiple');
      expect(problem(3500, 12, 3), 'pot_not_divisible_by_members');
      expect(problem(2400, 12, 3, config: TontineConfig.parse({...settings, 'minContribution': {'XAF': 1000}})), 'pot_below_minimum', reason: '800 < 1,000');
      expect(problem(3000, 25, 5), 'pot_too_long');
      // F31 unchanged with at least one member per cycle.
      expect(problem(1200000, 12, 18), isNull);
      expect(problem(3000, 12, 12), isNull);
      expect(problem(3001, 12, 12), 'pot_not_whole');
      // F69 §4.3: the spec's words, with the places and the cycles they allow (pot.maxCycles 24).
      expect(TontinePlan.message('pot_cycles_not_multiple'), TontinePlan.cyclesNotMultiple);
      expect(TontinePlan.cyclesNotMultiple.trParams(FinanceGroupService.multipleParams(3, maxCycles: 24)), 'With more cycles than members, the duration must be a multiple of the number of members (e.g. 3 members: 3, 6, 9 or 12 cycles).');
      expect(FinanceGroupService.multipleParams(5, maxCycles: 12), {'m': '5', 'list': '5 or 10'}, reason: 'never above pot.maxCycles');
      expect(FinanceGroupService.multipleParams(30, maxCycles: 24), {'m': '30', 'list': '30'});
      expect(TontinePlan.exampleDurations(4), [4, 8, 12, 16], reason: 'no longest duration: four of them');
      expect(TontinePlan.message('pot_not_divisible_by_members'), 'The pot must be divisible by the number of members.');
    });

    test('the tontine carries the pot, the duration and pot / members; it knows its turns', () {
      final ws = TontineWrites.create(
        tontineId: 'x',
        uid: 'a',
        displayName: 'Awa',
        email: '',
        name: 'Family',
        description: '',
        rules: '',
        contributionAmount: 1000,
        currency: 'XAF',
        frequency: 'monthly',
        membersLimit: 3,
        payoutOrderMethod: 'fixed',
        startDate: DateTime(2027, 1, 10),
        potAmount: 3000,
        durationCycles: 12,
      );
      final t = ws.singleWhere((w) => w.path == 'tontines/x').data;
      expect((t['potAmount'], t['durationCycles'], t['contributionAmount'], t['membersLimit']), (3000, 12, 1000, 3));
      final created = Tontine.fromMap(t, _d);
      expect((created.repeatsTurns, created.turnsEach), (true, 4));
      expect((tontine({'durationCycles': 6}).turnsEach, tontine({'membersLimit': 12, 'contributionAmount': 250}).repeatsTurns), (2, false));
      expect(tontine({'potAmount': null, 'durationCycles': null}).turnsEach, 1, reason: 'no pot');
    });
  });

  group('starting', () {
    test('every place taken first; F31 still needs a member per cycle', () {
      expect(TontineActions.startBlocker(tontine(), 'a', cfg, const ['a', 'b', 'c']), isNull);
      expect(TontineActions.startBlocker(tontine({'memberIds': ['a', 'b']}), 'a', cfg, const ['a', 'b']), TontinePlan.allMembersNeeded);
      expect(TontinePlan.allMembersNeeded.replaceAll('@n', '3'), 'All 3 members must have joined before the tontine starts.');
      expect(TontineActions.startBlocker(tontine({'membersLimit': 12, 'contributionAmount': 250}), 'a', cfg, const ['a', 'b', 'c']), TontinePlan.tooFewMembers);
    });

    test('a tontine stored with places that are not whole rounds of the cycles never starts (it would have no cycle)', () {
      // Not created by the app nor allowed by the rules: data written by hand, or an older admin tool.
      final odd = tontine({'durationCycles': 10});
      expect(TontinePlan.beneficiaries(order, 10), isEmpty, reason: 'no plan to write');
      expect(TontineActions.startBlocker(odd, 'a', cfg, const ['a', 'b', 'c']), TontinePlan.cyclesNotMultiple);
    });

    test('12 cycles, one beneficiary each, the order again every round, monthly; the pot of 3,000 each cycle', () {
      final ws = TontineWrites.start(t: tontine(), order: order, now: DateTime(2027, 1, 1));
      final cycles = ws.where((w) => w.path.startsWith('tontine_cycles/')).toList();
      expect(cycles.map((w) => w.path), [for (int k = 1; k <= 12; k++) 'tontine_cycles/t1_$k']);
      expect(cycles.map((w) => w.data['beneficiaryUserIds']), rounds(order, 12));
      expect(cycles.map((w) => w.data['beneficiaryUserId']), [for (final b in rounds(order, 12)) b.single]);
      expect(cycles.map((w) => w.data['expectedAmount']).toSet(), {3000});
      expect(cycles.map((w) => w.data['status']), ['collecting', for (int k = 2; k <= 12; k++) 'upcoming']);
      expect(cycles.map((w) => (w.data['dueDate'] as Timestamp).toDate()), [for (int m = 1; m <= 12; m++) DateTime(2027, m, 10)]);
      expect(ws.singleWhere((w) => w.path == 'tontines/t1').data['status'], 'active');
    });

    test('the cycle\'s one payout is the pot, its id names the cycle', () {
      final t = tontine({'status': 'active', 'currentCycle': 4});
      final cycle = {
        'id': 't1_4',
        'tontineId': 't1',
        'number': 4,
        'beneficiaryUserId': 'c',
        'beneficiaryUserIds': ['c'],
        'expectedAmount': 3000,
        'collectedAmount': 2000,
        'status': 'collecting',
      };
      final p = TontineWrites.contribute(t: t, cycle: cycle, uid: 'b', walletId: 'wallet_b_XAF', funding: const FinanceFunding.wallet());
      final payout = p.writes.singleWhere((w) => w.path.startsWith('tontine_payouts/'));
      expect((payout.path, payout.data['amount'], payout.data['beneficiaryUserId']), ('tontine_payouts/t1_4_c', 3000, 'c'));
      // The only administrator's own turns wait for Spideli, at every turn.
      expect(TontineWrites.waitsForSpideli(t, {'beneficiaryUserId': 'a'}), isTrue);
      expect(TontineWrites.waitsForSpideli(tontine({'adminIds': ['a', 'b']}), {'beneficiaryUserId': 'a'}), isFalse);
      expect(TontinePlan.soleAdminTurns.replaceAll('@k', '4'),
          'You are the only administrator: Spideli approves each of your 4 payouts. Make another member an administrator so that they can approve them.');
    });
  });

  group('changing it before the start (F32)', () {
    test('the places across the cycles change the contribution; whole rounds only', () {
      final t = tontine();
      Map<String, dynamic> next(Map<String, dynamic> change) => {...t.storedSettings, ...change};
      expect(TontineWrites.changeProblem(cfg, t, next({'membersLimit': 4, 'contributionAmount': 750})), isNull);
      expect(TontineWrites.changeProblem(cfg, t, next({'membersLimit': 4})), 'pot_not_whole', reason: 'the contribution must become 750');
      expect(TontineWrites.changeProblem(cfg, t, next({'membersLimit': 5, 'contributionAmount': 600})), 'pot_cycles_not_multiple');
      expect(TontineWrites.changeProblem(cfg, t, next({'membersLimit': 12, 'contributionAmount': 250})), isNull, reason: 'a member per cycle: pot / cycles');
      expect(TontineWrites.changeProblem(cfg, t, next({'durationCycles': 6})), isNull, reason: '3 members over 6 cycles: still 1,000');
      expect(TontineWrites.changeProblem(cfg, t, next({'durationCycles': 7})), 'pot_cycles_not_multiple');
      expect(TontineWrites.changeProblem(cfg, t, next({'potAmount': 3500, 'contributionAmount': 1166})), 'pot_not_divisible_by_members');
      expect(TontineWrites.changeProblem(TontineConfig.parse({...settings, 'minContribution': {'XAF': 1000}}), t, next({'membersLimit': 4, 'contributionAmount': 750})),
          'below_minimum');
      // F31 unchanged: 18 -> 20 places over 12 cycles keeps 100,000.
      final f31 = tontine({'potAmount': 1200000, 'contributionAmount': 100000, 'membersLimit': 18});
      expect(TontineWrites.changeProblem(cfg, f31, {...f31.storedSettings, 'membersLimit': 20}), isNull);
    });

    test('a change of the places is a change of the terms: everybody accepts again', () {
      final p = TontineWrites.modify(
        before: tontineDoc(),
        next: {...tontine().storedSettings, 'membersLimit': 4, 'contributionAmount': 750},
        members: const [
          {'userId': 'a', 'status': 'active', 'role': 'admin'},
          {'userId': 'b', 'status': 'active', 'role': 'member'},
          {'userId': 'c', 'status': 'active', 'role': 'member'},
        ],
        uid: 'a',
        changeId: 'ch1',
      );
      expect(p.terms, isTrue);
      expect(p.reinvited.toSet(), {'b', 'c'});
      final t = p.writes.singleWhere((w) => w.path == 'tontines/t1').data;
      expect((t['membersLimit'], t['contributionAmount'], t['termsVersion']), (4, 750, 2));
      expect(t['memberIds'], ['a']);
    });
  });

  group('penalties', () {
    TontinePenalty penalty(String beneficiary) => TontinePenalty.fromMap(
        {'id': 't1_4_b_$beneficiary', 'tontineId': 't1', 'cycleNumber': 4, 'userId': 'b', 'beneficiaryUserId': beneficiary, 'amount': 500, 'currency': 'XAF', 'status': 'owed'}, _d);

    test('never one a member would owe to themself', () {
      expect((penalty('b').isOwnBeneficiary, penalty('c').isOwnBeneficiary), (true, false));
      expect(TontinePenalty.payableTo([penalty('b'), penalty('c')]).map((p) => p.id), ['t1_4_b_c']);
      expect(TontineWrites.penaltyBlocker({'userId': 'b', 'beneficiaryUserId': 'b', 'amount': 500, 'currency': 'XAF', 'status': 'owed'}, 'b'), 'invalid_state',
          reason: 'and paying one is refused');
    });
  });

  group('against a database', () {
    late FakeFirebaseFirestore db;
    Future<Map<String, dynamic>> read(String path) async => (await db.doc(path).get()).data() ?? const {};
    Future<int> balance(String account) async => FinanceSummary.intOf((await read('financial_accounts/$account'))['balance']);
    Future<void> account(String id, int balance, [Map<String, dynamic> extra = const {}]) =>
        db.doc('financial_accounts/$id').set({'id': id, 'currency': 'XAF', 'status': 'active', 'balance': balance, ...extra});
    Future<void> wallet(String uid, int balance) => account('wallet_${uid}_XAF', balance, {'userId': uid, 'kind': 'wallet'});

    void as(String uid) {
      FinanceService.debugUid = uid;
      FinanceGroupService.debugUid = uid;
      TransactionGuard.uid = () => uid;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      FinanceGroupService.debugDb = db;
      FinancePaymentService.debugDb = db;
      FinancePeople.debugDb = db;
      FinancePeople.reset();
      as('a');
      await db.doc('finance_settings/yde_tontines').set({...settings, 'regionId': 'yde', 'module': 'tontines'});
      await db.doc('tontines/t1').set(tontineDoc());
      for (final (i, uid) in ['a', 'b', 'c'].indexed) {
        await db.doc('tontine_members/t1_$uid').set(
            {'id': 't1_$uid', 'tontineId': 't1', 'userId': uid, 'status': 'active', 'role': uid == 'a' ? 'admin' : 'member', 'payoutPosition': i + 1});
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
      Constant.userModel = null;
    });

    test('created with 3 places over 12 cycles at 1,000; another contribution, or places not in whole rounds, refused', () async {
      as('creator');
      FinanceRegion.uidSource = () => 'creator';
      await db.doc('users/creator').set({'id': 'creator', 'regionIds': ['yde']});
      Constant.userModel = UserModel(id: 'creator', regionIds: ['yde']);
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose('yde');
      Future<String> create({required String name, int contribution = 1000, int limit = 3, int pot = 3000, int duration = 12}) => FinanceGroupService.createTontine(
            name: name,
            description: '',
            rules: '',
            contributionAmount: contribution,
            currency: 'XAF',
            frequency: 'monthly',
            membersLimit: limit,
            payoutOrderMethod: 'fixed',
            startDate: DateTime(2027, 1, 10),
            potAmount: pot,
            durationCycles: duration,
          );
      final id = await create(name: 'Family');
      final t = await read('tontines/$id');
      expect((t['potAmount'], t['durationCycles'], t['contributionAmount'], t['membersLimit']), (3000, 12, 1000, 3));
      expect(t['memberIds'], ['creator']);
      await expectLater(create(name: 'Quarter', contribution: 250), _reason('invalid_state'));
      await expectLater(create(name: 'Five', contribution: 600, limit: 5), _message('With more cycles than members, the duration must be a multiple of the number of members (e.g. 5 members: 5, 10, 15 or 20 cycles).'));
      await expectLater(create(name: 'Odd', contribution: 1166, pot: 3500), _message('The pot must be divisible by the number of members.'));
      expect((await db.collection('tontines').where('createdBy', isEqualTo: 'creator').get()).docs, hasLength(1));
    });

    test('start: refused until every place is taken, then 12 cycles in the same order every round', () async {
      await db.doc('tontines/t1').set(tontineDoc({'memberIds': ['a', 'b']}));
      await db.doc('tontine_members/t1_c').update({'status': 'invited', 'payoutPosition': FieldValue.delete()});
      await expectLater(FinanceGroupService.start('t1'), _message('All 3 members must have joined before the tontine starts.'));
      expect((await db.collection('tontine_cycles').get()).docs, isEmpty);
      await db.doc('tontines/t1').set(tontineDoc());
      await db.doc('tontine_members/t1_c').update({'status': 'active', 'payoutPosition': 3});
      await FinanceGroupService.start('t1');
      expect((await read('tontines/t1'))['status'], 'active');
      final cycles = (await db.collection('tontine_cycles').get()).docs.map((d) => d.data()).toList()..sort((x, y) => (x['number'] as int).compareTo(y['number'] as int));
      expect(cycles.map((c) => c['id']), [for (int k = 1; k <= 12; k++) 't1_$k']);
      expect(cycles.map((c) => c['beneficiaryUserIds']), rounds(const ['a', 'b', 'c'], 12));
    });

    test('start of a tontine stored with 3 places over 10 cycles: refused with the reason, nothing written', () async {
      await db.doc('tontines/t1').set(tontineDoc({'durationCycles': 10}));
      await expectLater(FinanceGroupService.start('t1'), _message('With more cycles than members, the duration must be a multiple of the number of members (e.g. 3 members: 3, 6, 9 or 12 cycles).'));
      expect((await read('tontines/t1'))['status'], 'forming');
      expect((await db.collection('tontine_cycles').get()).docs, isEmpty);
    });

    test('a turn paid: the last contribution makes the pot\'s payout, an administrator pays it, the next turn opens', () async {
      as('b');
      addTearDown(() => FinanceRequestKeys.done('tontine.contribute:b/t1_4'));
      await db.doc('tontines/t1').set(tontineDoc({'status': 'active', 'currentCycle': 4}));
      Map<String, dynamic> cycle(int n, String status, {int collected = 0}) => {
            'id': 't1_$n',
            'tontineId': 't1',
            'number': n,
            'beneficiaryUserId': ['a', 'b', 'c'][(n - 1) % 3],
            'beneficiaryUserIds': [['a', 'b', 'c'][(n - 1) % 3]],
            'expectedAmount': 3000,
            'collectedAmount': collected,
            'currency': 'XAF',
            'status': status,
            'dueDate': Timestamp.fromDate(DateTime(2027, n, 10)),
          };
      await db.doc('tontine_cycles/t1_4').set(cycle(4, 'collecting', collected: 2000));
      await db.doc('tontine_cycles/t1_5').set(cycle(5, 'upcoming'));
      await db.doc('financial_accounts/tontine_t1').update({'balance': 2000});
      await wallet('b', 1000);
      expect((await FinanceGroupService.contributeToTontine('t1', 't1_4', const FinanceFunding.wallet()))['status'], 'succeeded');
      final payout = await read('tontine_payouts/t1_4_a');
      expect((payout['amount'], payout['beneficiaryUserId'], payout['status']), (3000, 'a', 'pending_approval'));
      // A receives in cycle 4 and is the only administrator: Spideli approves; with B as a second administrator, B does.
      final t = Tontine.fromMap(await read('tontines/t1'), _d);
      expect(TontineWrites.waitsForSpideli(t, payout), isTrue);
      await db.doc('tontines/t1').update({'adminIds': ['a', 'b']});
      await FinanceGroupService.approvePayout('t1_4_a');
      expect(await balance('wallet_a_XAF'), 3000);
      expect(await balance('tontine_t1'), 0, reason: 'the fund after every cycle');
      expect((await read('tontine_cycles/t1_4'))['status'], 'paid');
      expect((await read('tontine_cycles/t1_5'))['status'], 'collecting');
      expect((await read('tontines/t1'))['currentCycle'], 5);
    });

    test('modify: 3 places to 4 at 750 is a change of the terms, everybody invited again', () async {
      final r = await FinanceGroupService.modifyTontine('t1',
          name: 'Family',
          description: '',
          rules: '',
          contributionAmount: 750,
          frequency: 'monthly',
          membersLimit: 4,
          payoutOrderMethod: 'fixed',
          startDate: DateTime(2027, 1, 10),
          potAmount: 3000,
          durationCycles: 12);
      expect((r.changed, r.terms, r.reinvited), (true, true, 2));
      final t = await read('tontines/t1');
      expect((t['membersLimit'], t['contributionAmount'], t['termsVersion']), (4, 750, 2));
      expect(t['memberIds'], ['a']);
      for (final uid in ['b', 'c']) {
        final m = await read('tontine_members/t1_$uid');
        expect((m['status'], m['contributionAmount'], m['membersLimit']), ('invited', 750, 4), reason: uid);
      }
      await expectLater(
          FinanceGroupService.modifyTontine('t1',
              name: 'Family',
              description: '',
              rules: '',
              contributionAmount: 600,
              frequency: 'monthly',
              membersLimit: 5,
              payoutOrderMethod: 'fixed',
              startDate: DateTime(2027, 1, 10),
              potAmount: 3000,
              durationCycles: 12),
          _message('With more cycles than members, the duration must be a multiple of the number of members (e.g. 5 members: 5, 10, 15 or 20 cycles).'));
    });

    test('my penalties never list one I would owe to myself', () async {
      as('b');
      Future<void> penalty(String id, String beneficiary) => db.doc('tontine_penalties/$id').set({
            'id': id,
            'tontineId': 't1',
            'tontineName': 'Family',
            'cycleId': 't1_2',
            'cycleNumber': 2,
            'userId': 'b',
            'beneficiaryUserId': beneficiary,
            'regionId': 'yde',
            'currency': 'XAF',
            'amount': 500,
            'status': 'owed',
          });
      await penalty('t1_2_b_b', 'b');
      await penalty('t1_5_b_c', 'c');
      expect((await FinanceGroupService.myPenalties('t1').first).map((p) => p.id), ['t1_5_b_c']);
      expect((await FinanceGroupService.myPenalties().first).map((p) => p.id), ['t1_5_b_c']);
    });
  });
}
