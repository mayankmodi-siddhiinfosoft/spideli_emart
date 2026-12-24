// F32 (APP-SPEC-F32-MODIFY-DELETE-TONTINE): the creator modifies or deletes
// a tontine before its first cycle.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_push_tap.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [real], with [meanwhile] run once just before a transaction starts
/// (another phone, between the first reads and the transaction).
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

Matcher _message(String message) => throwsA(isA<FinanceException>().having((e) => e.details['message'], 'message', message));

DateTime? _d(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(FakeFirebaseFirestore.new);

  // A created it; C is an administrator; M accepted; N is invited.
  Map<String, dynamic> tontineDoc([Map<String, dynamic> extra = const {}]) => {
        'id': 't1',
        'name': 'Family',
        'currency': 'XAF',
        'contributionAmount': 1000,
        'frequency': 'monthly',
        'membersLimit': 4,
        'payoutOrderMethod': 'fixed',
        'status': 'forming',
        'type': 'group',
        'adminIds': ['a', 'c'],
        'memberIds': ['a', 'c', 'm'],
        'currentCycle': 0,
        'createdBy': 'a',
        'regionId': 'yde',
        'commissionPercent': 0,
        'penaltyAmount': 0,
        'penaltyGraceDays': 0,
        'potAccountId': 'tontine_t1',
        'startDate': Timestamp.fromDate(DateTime(2027, 1, 10)),
        ...extra,
      };
  final members = [
    {'userId': 'a', 'status': 'active', 'role': 'admin', 'payoutPosition': 1},
    {'userId': 'c', 'status': 'active', 'role': 'admin', 'payoutPosition': 2},
    {'userId': 'm', 'status': 'active', 'role': 'member', 'payoutPosition': 3},
    {'userId': 'n', 'status': 'invited', 'role': 'member', 'contributionAmount': 1000},
    {'userId': 'o', 'status': 'declined', 'role': 'member'},
  ];
  final settings = {
    'regionId': 'yde',
    'module': 'tontines',
    'currencies': ['XAF'],
    'frequencies': ['monthly', 'weekly'],
    'paymentMethods': ['wallet'],
    'payoutOrderMethods': ['fixed'],
    'minMembers': 2,
    'maxMembers': 10,
    'minContribution': {'XAF': 500},
    'restart': {'enabled': true},
  };

  group('the plan of a change', () {
    test('a new name only: the tontine and one change, nobody invited again', () {
      final p = TontineWrites.modify(before: tontineDoc(), next: {'name': 'Family 2', 'contributionAmount': 1000}, members: members, uid: 'a', changeId: 'ch1');
      expect(p.terms, isFalse);
      expect(p.reinvited, isEmpty);
      expect(p.writes.map((w) => w.path), ['tontines/t1', 'tontine_changes/ch1']);
      expect(p.writes.first.data.keys.toSet(), {'name', 'updatedAt'}, reason: 'no adminIds, no memberIds');
      expect(p.writes.singleWhere((w) => w.path.startsWith('tontine_changes/')).data['changes'], [
        {'field': 'name', 'from': 'Family', 'to': 'Family 2'},
      ]);
      expect((p.writes.last.data['termsChanged'], p.writes.last.data['changedBy'], p.writes.last.data['tontineId']), (false, 'a', 't1'));
    });

    test('a new contribution: termsVersion + 1, only the creator stays a member, the others invited again with the new terms', () {
      final p = TontineWrites.modify(before: tontineDoc(), next: {'contributionAmount': 1500}, members: members, uid: 'a', changeId: 'ch1');
      expect(p.terms, isTrue);
      expect(p.reinvited, ['c', 'm', 'n'], reason: 'the declined one is left');
      final t = p.writes.first.data;
      expect((t['contributionAmount'], t['termsVersion']), (1500, 2));
      expect(t['memberIds'], ['a']);
      expect(t['adminIds'], ['a'], reason: 'an administrator invited again is no longer one');
      expect(p.writes.singleWhere((w) => w.path == 'tontine_members/t1_c').data['role'], 'member');
      final m = p.writes.singleWhere((w) => w.path == 'tontine_members/t1_m').data;
      expect((m['status'], m['termsVersion'], m['contributionAmount'], m['tontineName'], m['penaltyAmount']), ('invited', 2, 1500, 'Family', 0));
      expect(m['reinvitedAt'], isNotNull);
      expect(m.containsKey('penaltyGraceDays'), isFalse, reason: 'never written on a change');
      expect(p.writes.singleWhere((w) => w.path == 'tontines/t1').data.containsKey('penaltyGraceDays'), isFalse);
      expect(p.writes.singleWhere((w) => w.path.startsWith('tontine_changes/')).data['changes'], [
        {'field': 'contributionAmount', 'from': 1000, 'to': 1500},
      ]);
    });

    test('a professional tontine\'s HR administrator never becomes a member', () {
      final p = TontineWrites.modify(before: tontineDoc({'memberIds': ['c', 'm']}), next: {'frequency': 'weekly'}, members: members, uid: 'a', changeId: 'ch1');
      expect(p.writes.first.data['memberIds'], <String>[]);
    });

    test('nothing changed: nothing written; an absent value is null in the record', () {
      expect(TontineWrites.modify(before: tontineDoc(), next: {'name': 'Family', 'description': '', 'startDate': DateTime(2027, 1, 10, 15)}, members: members, uid: 'a', changeId: 'x').writes, isEmpty);
      expect(TontineWrites.changesOf(tontineDoc(), {'description': 'Hello'}), [
        {'field': 'description', 'from': null, 'to': 'Hello'},
      ]);
      expect(TontineWrites.changesOf(tontineDoc(), {'startDate': DateTime(2027, 2, 1)}).single['to'], Timestamp.fromDate(DateTime(2027, 2, 1)));
    });

    test('a later invitation carries the terms version', () {
      final t = Tontine.fromMap(tontineDoc({'termsVersion': 3}), _d);
      expect(TontineWrites.inviteTerms(t)['termsVersion'], 3);
      expect(TontineWrites.inviteTerms(Tontine.fromMap(tontineDoc(), _d)).containsKey('termsVersion'), isFalse, reason: 'missing = 1');
    });

    test('delete: cancelled, open invitations removed, nothing deleted', () {
      final ws = TontineWrites.cancel(t: Tontine.fromMap(tontineDoc(), _d), uid: 'a', members: members, reason: ' No longer ');
      expect(ws.map((w) => (w.path, w.op)), [('tontines/t1', 'update'), ('tontine_members/t1_n', 'update')]);
      expect((ws.first.data['status'], ws.first.data['cancelledBy'], ws.first.data['cancelReason']), ('cancelled', 'a', 'No longer'));
      expect(ws.last.data['status'], 'removed');
      expect(TontineWrites.cancel(t: Tontine.fromMap(tontineDoc(), _d), uid: 'a', members: const []).single.data.containsKey('cancelReason'), isFalse);
    });

    test('only the creator, while forming and never started', () {
      final t = Tontine.fromMap(tontineDoc(), _d);
      expect(t.editableBy('a'), isTrue);
      expect(t.editableBy('c'), isFalse, reason: 'another administrator');
      expect(Tontine.fromMap(tontineDoc({'status': 'active'}), _d).editableBy('a'), isFalse);
      expect(Tontine.fromMap(tontineDoc({'startedAt': Timestamp.now()}), _d).editableBy('a'), isFalse);
    });

    test('the lists: a deleted tontine shows only to its creator, under Deleted', () {
      final all = [Tontine.fromMap(tontineDoc(), _d), Tontine.fromMap(tontineDoc({'id': 't2', 'status': 'cancelled'}), _d)];
      final mine = TontineLists.of(all, 'a');
      expect(mine.shown.map((t) => t.id), ['t1']);
      expect(mine.deleted.map((t) => t.id), ['t2']);
      final theirs = TontineLists.of(all, 'm');
      expect(theirs.shown.map((t) => t.id), ['t1']);
      expect(theirs.deleted, isEmpty);
    });

    test('a terms-changed push opens the list, where the invitation is', () {
      expect(FinancePushTap.targetOf({'type': 'tontine_terms_changed', 'tontineId': 't1'}), (kind: FinanceTapKind.tontines, id: ''));
      expect(FinancePushTap.targetOf({'type': 'tontine_cancelled', 'tontineId': 't1'}), (kind: FinanceTapKind.tontines, id: ''), reason: 'people only invited cannot read it');
      expect(FinancePushTap.targetOf({'type': 'tontine_updated', 'tontineId': 't1'}), (kind: FinanceTapKind.tontine, id: 't1'));
    });

    test('the start date invited again is the one stored, not this phone\'s midnight', () {
      final stored = Timestamp.fromDate(DateTime.utc(2027, 1, 9, 23));
      final p = TontineWrites.modify(before: tontineDoc({'startDate': stored}), next: {'contributionAmount': 1500}, members: members, uid: 'a', changeId: 'ch1');
      expect(p.writes.singleWhere((w) => w.path == 'tontine_members/t1_m').data['startDate'], stored);
    });

    test('invited again after a decline: every term replaced, the older reinvitation cleared', () {
      final t = Tontine.fromMap(tontineDoc({'status': 'forming'}), _d);
      final w = TontineWrites.invite(t: t, inviterUid: 'a', inviterName: 'Awa', inviteeUid: 'o', inviteeName: 'O', inviteeEmail: '', again: true).single.data;
      expect((w['penaltyAmount'], w['penaltyGraceDays'], w['reinvitedAt']), (0, 0, FieldValue.delete()));
      final first = TontineWrites.invite(t: t, inviterUid: 'a', inviterName: 'Awa', inviteeUid: 'p', inviteeName: 'P', inviteeEmail: '').single.data;
      expect(first.keys.toSet().intersection({'penaltyAmount', 'reinvitedAt'}), isEmpty);
    });

    test('the region\'s settings are checked on the changed values only', () {
      final cfg = TontineConfig.parse({...settings, 'frequencies': ['weekly'], 'minContribution': {'XAF': 2000}, 'maxMembers': 3})!;
      final t = Tontine.fromMap(tontineDoc(), _d);
      expect(TontineWrites.changeProblem(cfg, t, {...t.storedSettings, 'name': 'Family 2'}), isNull, reason: 'monthly, 1,000 and 4 members are kept');
      expect(TontineWrites.changeProblem(cfg, t, {...t.storedSettings, 'contributionAmount': 1500}), 'below_minimum');
      expect(TontineWrites.changeProblem(cfg, t, {...t.storedSettings, 'frequency': 'biweekly'}), 'invalid_state');
      expect(TontineWrites.changeProblem(cfg, t, {...t.storedSettings, 'frequency': 'weekly'}), isNull);
      expect(TontineWrites.changeProblem(cfg, t, {...t.storedSettings, 'membersLimit': 5}), 'invalid_state');
      expect(TontineWrites.changeProblem(null, t, t.storedSettings), 'invalid_state');
      final pot = Tontine.fromMap(tontineDoc({'potAmount': 3000, 'durationCycles': 3}), _d);
      // Client point 69: fewer members than cycles only in whole rounds (3 cycles, 2 members: no).
      expect(TontineWrites.changeProblem(cfg, pot, {...pot.storedSettings, 'membersLimit': 2}), 'pot_cycles_not_multiple');
      final open = TontineConfig.parse({...settings, 'pot': {'enabled': true}})!;
      expect(TontineWrites.changeProblem(open, pot, {...pot.storedSettings, 'membersLimit': 19}), 'invalid_state', reason: 'above the maximum');
      expect(TontineWrites.changeProblem(TontineConfig.parse({...settings, 'maxMembers': 30})!, pot, {...pot.storedSettings, 'membersLimit': 19}), 'pot_too_many_per_cycle');
      expect(TontineWrites.changeProblem(open, pot, {...pot.storedSettings, 'potAmount': 3001, 'contributionAmount': 1000}), 'pot_not_whole');
    });

    test('a reason is cut by characters', () {
      final ws = TontineWrites.cancel(t: Tontine.fromMap(tontineDoc(), _d), uid: 'a', members: const [], reason: '😀' * 501);
      expect((ws.single.data['cancelReason'] as String).runes.length, 500);
    });
  });

  group('against a database', () {
    late FakeFirebaseFirestore real;
    late _RacingDb db;
    Future<Map<String, dynamic>> read(String path) async => (await real.doc(path).get()).data() ?? const {};
    Future<int> count(String collection) async => (await real.collection(collection).get()).docs.length;

    void as(String uid) {
      FinanceGroupService.debugUid = uid;
      TransactionGuard.uid = () => uid;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      real = FakeFirebaseFirestore();
      db = _RacingDb(real);
      FireStoreUtils.fireStore = real;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      FinanceGroupService.debugDb = db;
      FinancePeople.debugDb = db;
      FinancePeople.reset();
      as('a');
      await real.doc('finance_settings/yde_tontines').set(settings);
      await real.doc('tontines/t1').set(tontineDoc());
      for (final m in members) {
        await real.doc('tontine_members/t1_${m['userId']}').set({...m, 'id': 't1_${m['userId']}', 'tontineId': 't1'});
      }
      await real.doc('financial_accounts/tontine_t1').set({'id': 'tontine_t1', 'kind': 'tontine_pot', 'refId': 't1', 'currency': 'XAF', 'balance': 0});
    });

    tearDown(() {
      FinanceGroupService.debugDb = null;
      FinanceGroupService.debugUid = null;
      FinancePeople.debugDb = null;
      FinancePeople.reset();
      Constant.userModel = null;
    });

    Future<({bool changed, bool terms, int reinvited})> modify({String name = 'Family', int amount = 1000, String frequency = 'monthly', int limit = 4}) =>
        FinanceGroupService.modifyTontine('t1',
            name: name,
            description: '',
            rules: '',
            contributionAmount: amount,
            frequency: frequency,
            membersLimit: limit,
            payoutOrderMethod: 'fixed',
            startDate: DateTime(2027, 1, 10));

    test('the name only: M stays a member and is only told', () async {
      final r = await modify(name: 'Family 2');
      expect((r.changed, r.terms, r.reinvited), (true, false, 0));
      final t = await read('tontines/t1');
      expect((t['name'], t.containsKey('termsVersion')), ('Family 2', false));
      expect(t['memberIds'], ['a', 'c', 'm']);
      expect((await read('tontine_members/t1_m'))['status'], 'active');
      final change = (await real.collection('tontine_changes').get()).docs.single.data();
      expect((change['termsChanged'], change['changedBy']), (false, 'a'));
    });

    test('the contribution: everybody accepts again with the new terms', () async {
      final r = await modify(amount: 1500);
      expect((r.changed, r.terms, r.reinvited), (true, true, 3));
      final t = await read('tontines/t1');
      expect((t['contributionAmount'], t['termsVersion']), (1500, 2));
      expect(t['memberIds'], ['a']);
      for (final uid in ['c', 'm', 'n']) {
        final m = await read('tontine_members/t1_$uid');
        expect((m['status'], m['termsVersion'], m['contributionAmount']), ('invited', 2, 1500), reason: uid);
      }
      expect((await read('tontine_members/t1_o'))['status'], 'declined');
      expect((await read('tontine_members/t1_a'))['status'], 'active');
      // Start: the members are those who accepted again.
      final cfg = TontineConfig.parse(settings)!;
      expect(TontineActions.startBlocker(Tontine.fromMap(t, _d), 'a', cfg, const ['a']), 'More members are needed to start.');
    });

    test('a frequency the region no longer offers is kept: the name still changes', () async {
      await real.doc('finance_settings/yde_tontines').update({'frequencies': ['weekly'], 'minContribution': {'XAF': 5000}});
      expect((await modify(name: 'Family 2')).changed, isTrue);
      expect((await read('tontines/t1'))['frequency'], 'monthly');
      await expectLater(modify(name: 'Family 2', amount: 1500), _reason('below_minimum'));
    });

    test('an invitation made meanwhile: refused, nothing written (it would keep the old terms, or stay open)', () async {
      Future<void> invited() => real.doc('tontine_members/t1_q').set({'id': 't1_q', 'tontineId': 't1', 'userId': 'q', 'status': 'invited'});
      db.meanwhile = invited;
      await expectLater(modify(amount: 1500), _reason('state_changed'));
      expect(await count('tontine_changes'), 0);
      await real.doc('tontine_members/t1_q').delete();
      db.meanwhile = invited;
      await expectLater(FinanceGroupService.cancelTontine('t1'), _reason('state_changed'));
      expect((await read('tontines/t1'))['status'], 'forming');
    });

    test('a deleted tontine says so', () async {
      await FinanceGroupService.cancelTontine('t1');
      await expectLater(modify(amount: 1500), _message(TontineChangeText.deleted));
    });

    test('an automatic payment of the old amount is proposed again', () async {
      await real.doc('finance_settings/yde_tontines').update({'autopay': {'enabled': true}});
      as('m');
      await real.doc('tontine_autopay/t1_m').set({'id': 't1_m', 'tontineId': 't1', 'userId': 'm', 'enabled': true, 'amount': 1000, 'currency': 'XAF'});
      expect(await FinanceTontineAutopay.toPropose('t1'), isNull, reason: 'on for these terms');
      await real.doc('tontine_autopay/t1_m').update({'amount': 900});
      expect((await FinanceTontineAutopay.toPropose('t1'))?.id, 't1');
    });

    test('what changed: only the changes after the latest of the answer and the invitation', () async {
      Timestamp at(int month) => Timestamp.fromDate(DateTime(2026, month, 1));
      Future<void> save(String id, int month, int from, int to) => real.doc('tontine_changes/$id').set({
            'id': id,
            'tontineId': 't1',
            'termsChanged': true,
            'createdAt': at(month),
            'changes': [
              {'field': 'contributionAmount', 'from': from, 'to': to},
            ],
          });
      await save('c1', 2, 800, 1000);
      await save('c2', 4, 1000, 1200);
      await save('c3', 5, 1200, 1500);
      final changes = await FinanceGroupService.changesSince({'tontineId': 't1', 'reinvitedAt': at(5), 'joinedAt': at(1), 'invitedAt': at(3)});
      expect(changes, [
        {'field': 'contributionAmount', 'from': 1000, 'to': 1500},
      ]);
      expect(await FinanceGroupService.changesSince({'tontineId': 't1', 'invitedAt': at(3)}), isEmpty, reason: 'never invited again');
    });

    test('nothing changed: nothing written', () async {
      final r = await modify();
      expect(r.changed, isFalse);
      expect(await count('tontine_changes'), 0);
    });

    test('below the members and the people invited: refused', () async {
      await real.doc('tontines/t1').update({'membersLimit': 6});
      await expectLater(modify(limit: 3), throwsA(isA<FinanceException>()));
      expect((await read('tontines/t1'))['membersLimit'], 6);
    });

    test('started on another phone meanwhile: refused, nothing written', () async {
      db.meanwhile = () => real.doc('tontines/t1').update({'status': 'active', 'startedAt': Timestamp.now()});
      await expectLater(modify(amount: 1500), _message(TontineWrites.startedText));
      expect((await read('tontines/t1'))['contributionAmount'], 1000);
      expect(await count('tontine_changes'), 0);
      expect((await read('tontine_members/t1_m'))['status'], 'active');
    });

    test('not the creator, even an administrator: refused', () async {
      as('c');
      await expectLater(modify(amount: 1500), _reason('permission_denied'));
      await expectLater(FinanceGroupService.cancelTontine('t1'), _reason('permission_denied'));
      expect(await count('tontine_changes'), 0);
    });

    test('delete: cancelled, the invitation removed, nothing deleted', () async {
      await FinanceGroupService.cancelTontine('t1', reason: 'Changed plans');
      final t = await read('tontines/t1');
      expect((t['status'], t['cancelledBy'], t['cancelReason']), ('cancelled', 'a', 'Changed plans'));
      expect(t['cancelledAt'], isNotNull);
      expect((await read('tontine_members/t1_n'))['status'], 'removed');
      expect((await read('tontine_members/t1_m'))['status'], 'active');
      expect(await count('tontine_members'), 5);
      expect(await read('financial_accounts/tontine_t1'), isNotEmpty);
      // Again: nothing more.
      await FinanceGroupService.cancelTontine('t1');
      expect((await read('tontines/t1'))['cancelReason'], 'Changed plans');
    });

    test('delete: refused with money in the pot', () async {
      await real.doc('financial_accounts/tontine_t1').update({'balance': 500});
      await expectLater(FinanceGroupService.cancelTontine('t1'), _message(TontineChangeText.potNotEmpty));
      expect((await read('tontines/t1'))['status'], 'forming');
      expect((await read('tontine_members/t1_n'))['status'], 'invited');
    });

    test('accepting terms that changed meanwhile is refused', () async {
      await modify(amount: 1500);
      as('n');
      await expectLater(FinanceGroupService.respondToInvite('t1', true, termsVersion: 1), _message(TontineChangeText.stale));
      expect((await read('tontine_members/t1_n'))['status'], 'invited');
      await FinanceGroupService.respondToInvite('t1', true, termsVersion: 2);
      expect((await read('tontine_members/t1_n'))['status'], 'active');
      expect((await read('tontines/t1'))['memberIds'], ['a', 'n']);
    });

    test('a restart deleted before its start: the finished tontine is restarted again, the next round', () async {
      Constant.userModel = UserModel(id: 'a');
      FinanceRegion.uidSource = () => 'a';
      await real.doc('users/a').set({'id': 'a'});
      await real.doc('tontines/t1').set(tontineDoc({'status': 'completed'}));
      await real.doc('tontines/t1_r2').set(tontineDoc({'id': 't1_r2', 'status': 'cancelled', 'previousTontineId': 't1', 'round': 2, 'adminIds': ['a']}));
      expect(await FinanceGroupService.restartOf('t1').first, isNull, reason: 'a deleted restart does not count');
      final r = await FinanceGroupService.restartTontine(
        previousId: 't1',
        name: 'Family again',
        description: '',
        rules: '',
        contributionAmount: 1000,
        frequency: 'monthly',
        membersLimit: 4,
        payoutOrderMethod: 'fixed',
        startDate: DateTime(2027, 3, 1),
        invitees: const {},
      );
      expect((r.id, r.already), ('t1_r3', false));
      final t = await read('tontines/t1_r3');
      expect((t['previousTontineId'], t['round'], t['status']), ('t1', 3, 'forming'));
      expect((await read('tontines/t1_r2'))['status'], 'cancelled', reason: 'kept');
    });
  });
}
