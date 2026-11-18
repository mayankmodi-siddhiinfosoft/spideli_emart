// F12: only a verified company may create a professional tontine
// (APP-SPEC-F12-PROFESSIONAL-TONTINE).
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/utils/business_account.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> user(String? accountType, Map<String, dynamic>? profile) => {'accountType': ?accountType, 'businessProfile': ?profile};

  test('a verified company: a business account, approved, of kind company (absent = company)', () {
    expect(BusinessAccount.isVerifiedCompany(user('business', {'status': 'approved', 'kind': 'company'})), isTrue);
    expect(BusinessAccount.isVerifiedCompany(user('business', {'status': 'approved'})), isTrue, reason: 'missing kind = company');
  });

  test('not a verified company: pending, rejected, an association, a personal account, nothing', () {
    expect(BusinessAccount.isVerifiedCompany(user('business', {'status': 'pending', 'kind': 'company'})), isFalse);
    expect(BusinessAccount.isVerifiedCompany(user('business', {'status': 'rejected'})), isFalse);
    expect(BusinessAccount.isVerifiedCompany(user('business', {'status': 'approved', 'kind': 'association'})), isFalse);
    expect(BusinessAccount.isVerifiedCompany(user('personal', {'status': 'approved', 'kind': 'company'})), isFalse, reason: 'accountType must be business');
    expect(BusinessAccount.isVerifiedCompany(user(null, {'status': 'approved'})), isFalse);
    expect(BusinessAccount.isVerifiedCompany(user('business', null)), isFalse);
    expect(BusinessAccount.isVerifiedCompany(null), isFalse);
  });

  test('a refusal says why', () {
    expect(FinanceErrors.messageKey('professional_tontine_company_only'), 'Only a verified company can create a professional tontine.');
  });

  // A professional tontine's HR administrator (the company, 'hr') is an admin
  // with an active membership but not a member: no seat, no payout position.
  group('the HR administrator of a professional tontine', () {
    Tontine pro({List<String> memberIds = const [], String type = 'professional', int limit = 3, List<String> admins = const ['hr']}) => Tontine.fromMap({
          'id': 'p1',
          'name': 'Staff',
          'currency': 'XAF',
          'contributionAmount': 5000,
          'frequency': 'weekly',
          'membersLimit': limit,
          'payoutOrderMethod': 'fixed',
          'status': 'forming',
          'type': type,
          'sponsorId': 'hr',
          'adminIds': admins,
          'memberIds': memberIds,
        }, (v) => v is Timestamp ? v.toDate() : null);
    const hr = {'userId': 'hr', 'status': 'active', 'role': 'admin', 'sponsoredBy': 'hr'};

    test('holds no seat: the limit is for the members', () {
      final t = pro();
      final invited = [hr, {'userId': 'a', 'status': 'invited'}, {'userId': 'b', 'status': 'invited'}];
      expect(TontineActions.seatsTaken(t, [hr]), 0);
      expect(TontineActions.seatsTaken(t, invited), 2);
      expect(TontineActions.canInvite(t, 'hr', TontineActions.seatsTaken(t, invited)), isTrue, reason: 'the third of 3 seats is free');
      expect(TontineWrites.inviteBlocker(t, 'hr', 'c', invited), isNull);
      final full = [...invited, {'userId': 'c', 'status': 'invited'}];
      expect(TontineWrites.inviteBlocker(t, 'hr', 'd', full), 'group_full');
      expect(TontineActions.canInvite(t, 'hr', TontineActions.seatsTaken(t, full)), isFalse);
    });

    test('three members can join a tontine of three, so it can start', () {
      final t = pro(memberIds: ['a', 'b', 'c']);
      final members = [hr, for (final u in ['a', 'b', 'c']) {'userId': u, 'status': 'active'}];
      expect(TontineActions.seatsTaken(t, members), 3);
      expect(TontineActions.contributing(t, members).map((m) => m['userId']), ['a', 'b', 'c'], reason: 'the payout order: the members only');
      final cfg = TontineConfig.parse({'currencies': ['XAF'], 'frequencies': ['weekly'], 'payoutOrderMethods': ['fixed'], 'paymentMethods': ['wallet'], 'minMembers': 3, 'maxMembers': 30})!;
      expect(TontineActions.startBlocker(t, 'hr', cfg, ['b', 'a', 'c']), isNull, reason: 'an order of the members alone is complete');
      expect(TontineActions.startBlocker(t, 'hr', cfg, ['hr', 'a', 'b', 'c']), isNotNull, reason: 'the HR administrator is never in it');
    });

    test('is listed apart, as an administrator; nobody else is', () {
      final members = [hr, {'userId': 'a', 'status': 'active'}, {'userId': 'b', 'status': 'invited'}];
      expect(TontineActions.staff(pro(memberIds: ['a']), members).map((m) => m['userId']), ['hr']);
      expect(TontineActions.contributing(pro(memberIds: ['a']), members).map((m) => m['userId']), ['a']);
      // A group tontine's creator is a member like the others.
      final group = pro(type: 'group', memberIds: ['hr', 'a'], admins: ['hr']);
      expect(TontineActions.staff(group, members), isEmpty);
      expect(TontineActions.contributing(group, members).map((m) => m['userId']), ['hr', 'a']);
      expect(TontineActions.seatsTaken(group, members), 3);
    });
  });
}
