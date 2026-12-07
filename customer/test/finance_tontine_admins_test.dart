// F23: several administrators of a tontine
// (APP-SPEC-F23-TONTINE-PENALTY-ADMINS section 5): the rules and the writes
// as data (the steps: finance_tontine_f23_service_test.dart).
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime? _d(dynamic v) => v is DateTime ? v : (v is Timestamp ? v.toDate() : null);

void main() {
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
  Tontine t({List<String> admins = const ['a'], String status = 'active', String type = 'group', String createdBy = 'a'}) =>
      Tontine.fromMap(doc(admins: admins, status: status, type: type, createdBy: createdBy), _d);
  final members = [
    {'userId': 'a', 'status': 'active', 'role': 'admin'},
    {'userId': 'b', 'status': 'active', 'role': 'member'},
    {'userId': 'c', 'status': 'active', 'role': 'member'},
    {'userId': 'd', 'status': 'restricted', 'role': 'member'},
    {'userId': 'e', 'status': 'invited', 'role': 'member'},
  ];

  group('who changes the administrators', () {
    test('the creator only, of an active member, never of themselves', () {
      String? make(String uid, String member, {List<String> admins = const ['a']}) => TontineWrites.adminBlocker(t(admins: admins), uid, member, true, members);
      expect(make('a', 'b'), isNull);
      expect(make('b', 'c'), 'tontine_creator_only', reason: 'a member');
      expect(make('b', 'c', admins: ['a', 'b']), 'tontine_creator_only', reason: 'a designated administrator');
      expect(make('a', 'a'), 'tontine_creator_admin');
      expect(make('a', 'd'), 'tontine_member_inactive', reason: 'restricted');
      expect(make('a', 'e'), 'tontine_member_inactive', reason: 'invited, not yet a member');
      expect(make('a', 'zz'), 'tontine_member_inactive');
    });

    test('taking it back: the creator only, and the creator always stays one', () {
      String? remove(String uid, String member) => TontineWrites.adminBlocker(t(admins: ['a', 'b']), uid, member, false, members);
      expect(remove('a', 'b'), isNull);
      expect(remove('b', 'b'), 'tontine_creator_only', reason: 'not even their own');
      expect(remove('b', 'a'), 'tontine_creator_only');
      expect(remove('a', 'a'), 'tontine_creator_admin');
    });

    test('a tontine with no creator recorded: nobody', () {
      expect(TontineWrites.adminBlocker(t(createdBy: ''), 'a', 'b', true, members), 'tontine_creator_only');
      expect(t(createdBy: '').isCreator(''), isFalse);
    });

    test('each refusal has its words', () {
      for (final r in ['tontine_creator_only', 'tontine_creator_admin', 'tontine_member_inactive']) {
        expect(FinanceErrors.messageKey(r), isNot(FinanceErrors.messageKey(null)), reason: r);
      }
    });
  });

  group('the write', () {
    test('adminIds and the member\'s role together', () {
      final make = TontineWrites.setAdmin('t1', 'c', true);
      expect(make.map((w) => '${w.op} ${w.path}'), ['update tontines/t1', 'update tontine_members/t1_c']);
      expect(make[0].data, {'adminIds': FieldValue.arrayUnion(['c']), 'updatedAt': FieldValue.serverTimestamp()});
      expect(make[1].data, {'role': 'admin'});
      final back = TontineWrites.setAdmin('t1', 'c', false);
      expect(back[0].data, {'adminIds': FieldValue.arrayRemove(['c']), 'updatedAt': FieldValue.serverTimestamp()});
      expect(back[1].data, {'role': 'member'});
    });

    test('a removed administrator leaves adminIds in the same write; a plain member\'s removal does not touch it', () {
      Map<String, dynamic> at(List<FinanceWrite> ws, String path) => ws.singleWhere((w) => w.path == path).data;
      final admin = TontineWrites.removeMember('t1', 'b', admin: true);
      expect(at(admin, 'tontines/t1')['adminIds'], FieldValue.arrayRemove(['b']));
      expect(at(admin, 'tontines/t1')['memberIds'], FieldValue.arrayRemove(['b']));
      expect((at(admin, 'tontine_members/t1_b')['status'], at(admin, 'tontine_members/t1_b')['role']), ('removed', 'member'));
      final plain = TontineWrites.removeMember('t1', 'c');
      expect(at(plain, 'tontines/t1').containsKey('adminIds'), isFalse);
      expect(at(plain, 'tontine_members/t1_c').containsKey('role'), isFalse);
    });
  });

  group('a designated administrator does what the creator does', () {
    final two = ['a', 'b'];

    test('invites, sets the order and starts', () {
      final forming = t(admins: two, status: 'forming');
      expect(TontineActions.canInvite(forming, 'b', 4), isTrue);
      expect(TontineWrites.inviteBlocker(forming, 'b', 'f', members), isNull);
      expect(TontineWrites.inviteBlocker(forming, 'c', 'f', members), 'permission_denied');
      final cfg = TontineConfig.parse({
        'currencies': ['XAF'],
        'frequencies': ['monthly'],
        'paymentMethods': ['wallet'],
        'minMembers': 2,
        'maxMembers': 10,
      })!;
      expect(TontineActions.startBlocker(forming, 'b', cfg, ['a', 'b', 'c', 'd']), isNull);
      expect(TontineActions.startBlocker(forming, 'c', cfg, ['a', 'b', 'c', 'd']), isNotNull);
    });

    test('approves a payout, except their own', () {
      Map<String, dynamic> payout(String beneficiary) => {'id': 'p', 'tontineId': 't1', 'status': 'pending_approval', 'beneficiaryUserId': beneficiary};
      expect(TontineWrites.approveBlocker(t(admins: two), payout('a'), 'b'), isNull, reason: 'the creator\'s, without the panel');
      expect(TontineWrites.approveBlocker(t(admins: two), payout('c'), 'b'), isNull);
      expect(TontineWrites.approveBlocker(t(admins: two), payout('b'), 'b'), 'payout_self_approval');
      expect(TontineWrites.approveBlocker(t(admins: two), payout('c'), 'd'), 'permission_denied');
      expect(TontineWrites.waitsForSpideli(t(), payout('a')), isTrue);
      expect(TontineWrites.waitsForSpideli(t(admins: two), payout('a')), isFalse);
    });

    test('removes a member, never an administrator nor the creator', () {
      String? remove(String uid, String member) => TontineWrites.removeBlocker(t(admins: ['a', 'b', 'c'], type: 'association'), uid, member);
      expect(remove('b', 'd'), isNull);
      expect(remove('b', 'c'), 'tontine_creator_only');
      expect(remove('b', 'a'), 'tontine_creator_admin');
      expect(remove('b', 'b'), 'cannot_remove_self');
      expect(remove('a', 'c'), isNull, reason: 'the creator');
      expect(remove('d', 'c'), 'permission_denied');
    });
  });
}
