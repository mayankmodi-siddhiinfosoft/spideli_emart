// ignore_for_file: subtype_of_sealed_class
// Client point 41: "In an Association Tontine, we don't need a guarantor to
// request a loan." The form showed no guarantor field for an Association
// tontine, but the request was still refused with "A guarantor is required".
// One rule now decides for both (LoanChecks.guarantorRequired): the Loan
// Centre's setting, or a Group tontine. A Professional or an Association
// tontine asks for none: its company or its association answers for the debt.
// A Professional tontine's loans are capped at a third of the salary its
// administrator confirmed, read by the request itself (and the rules).
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_group_rules.dart' show MemberSalary, TontineConfig;
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [real], whose transactions answer once their writes are in (the fake's
/// own answer comes before).
class _Db extends Fake implements FirebaseFirestore {
  _Db(this.real);

  final FakeFirebaseFirestore real;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  WriteBatch batch() => real.batch();

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    final T r = await real.runTransaction(transactionHandler);
    await pumpEventQueue();
    return r;
  }
}

const String _me = 'me';
const String _region = 'yaounde';

/// The region's Member loans settings, as the admin saves them.
const Map<String, dynamic> _lendingCfg = {
  'currencies': ['XAF'],
  'durationsMonths': [3, 6, 12],
  'repaymentFrequencies': ['monthly'],
  'purposes': ['business'],
  'interest': {'method': 'flat', 'annualPercent': 12},
  'feePercent': 0,
  'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
  'paymentMethods': ['wallet'],
};

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('who must name a guarantor (pure)', () {
    final LendingConfig cfg = LendingConfig.parse(_lendingCfg)!;

    test('a Group tontine asks for a guarantor; an Association or a Professional one does not', () {
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'group'), isTrue);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'association'), isFalse);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'professional'), isFalse);
    });

    test('a tontine made before the types existed counts as a Group one', () {
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false), isTrue);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: ''), isTrue);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: '  '), isTrue);
    });

    test('a type this app does not know asks for one, as a Group tontine', () {
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'cooperative'), isTrue);
    });

    test("F41: a Group tontine follows its region's group.guarantorRequired; the sponsor's tontines never ask", () {
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'group', groupSetting: false), isFalse);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, groupSetting: false), isFalse, reason: 'no type: a Group one');
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'group', groupSetting: true), isTrue);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'group'), isTrue, reason: 'unread: required');
      expect(LoanChecks.guarantorRequired(cfg, isPublic: false, tontineType: 'association', groupSetting: true), isFalse);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: true, groupSetting: false), isTrue, reason: 'the Loan Centre: always');
      expect([for (final t in ['professional', 'association', ' association ', 'group', '', null, 'cooperative']) LoanChecks.sponsorAnswers(t)], [true, true, true, false, false, false, false]);
      // The setting is read on its own, even from incomplete settings.
      expect([
        for (final raw in <Map<String, dynamic>?>[
          null,
          {},
          {'group': null},
          {'group': {}},
          {'group': {'guarantorRequired': true}},
          {'group': {'guarantorRequired': false}},
          {'group': {'guarantorRequired': 'false'}},
        ])
          TontineConfig.groupGuarantorOf(raw),
      ], [true, true, true, true, true, false, true]);
    });

    test('the salary a Professional tontine needs: declared, confirmed, in the request\'s currency', () {
      MemberSalary salary({String currency = 'XAF', bool confirmed = true, int amount = 90000}) => MemberSalary(
            tontineId: 't1',
            userId: _me,
            monthlySalary: amount,
            currency: currency,
            declaredAt: DateTime(2026, 11, 1),
            confirmedBy: confirmed ? 'a' : null,
            confirmedAt: confirmed ? DateTime(2026, 11, 2) : null,
          );
      expect(LoanChecks.salaryProblem(null, 'XAF'), 'salary_not_confirmed');
      expect(LoanChecks.salaryProblem(salary(confirmed: false), 'XAF'), 'salary_not_confirmed');
      expect(LoanChecks.salaryProblem(salary(amount: 0), 'XAF'), 'salary_not_confirmed');
      expect(LoanChecks.salaryProblem(salary(currency: 'EUR'), 'XAF'), 'salary_currency_mismatch');
      expect(LoanChecks.salaryProblem(salary(), 'XAF'), isNull);
      // A third, rounded down to whole minor units (the rules: 3 x amount <= salary).
      expect(salary(amount: 90002).loanCap, 30000);
    });

    test('the Loan Centre always asks for a guarantor (F41 §1, re-sent 23 Dec 2026), whatever the type or its old setting', () {
      expect(LoanChecks.guarantorRequired(cfg, isPublic: true), isTrue);
      expect(LoanChecks.guarantorRequired(cfg, isPublic: true, tontineType: 'association'), isTrue);
      final open = LendingConfig.parse({
        ..._lendingCfg,
        'loanCentre': {'guarantorRequired': false},
      })!;
      expect(LoanChecks.guarantorRequired(open, isPublic: true), isTrue, reason: 'the admin approves a Loan Centre loan only once its guarantor has accepted');
      // The Loan Centre's setting never changes what a tontine asks.
      expect(LoanChecks.guarantorRequired(open, isPublic: false, tontineType: 'group'), isTrue);
      expect(LoanChecks.guarantorRequired(open, isPublic: false, tontineType: 'association'), isFalse);
    });
  });

  group('requesting a loan in a tontine', () {
    late FakeFirebaseFirestore real;
    late _Db db;

    Future<Map<String, dynamic>?> read(String path) async {
      await pumpEventQueue();
      return (await real.doc(path).get()).data();
    }

    /// A running tontine of [type] (none: one made before the types) with
    /// the borrower and two other members.
    Future<void> tontine(String id, String? type) => real.doc('tontines/$id').set({
          'id': id,
          'name': 'Entre associations',
          'type': ?type,
          if (type == 'association' || type == 'professional') 'sponsorId': 'sponsor_1',
          'currency': 'XAF',
          'status': 'active',
          'adminIds': ['a'],
          'memberIds': [_me, 'b', 'c'],
          'regionId': _region,
        });

    /// The member's salary in [tontineId], as declared ([confirmed]: and
    /// confirmed by the tontine's administrator).
    Future<void> salary(String tontineId, int monthly, {bool confirmed = true, String currency = 'XAF'}) =>
        real.doc('member_salaries/${tontineId}_$_me').set({
          'tontineId': tontineId,
          'userId': _me,
          'monthlySalary': monthly,
          'currency': currency,
          'declaredAt': Timestamp.fromDate(DateTime(2026, 11, 1)),
          'confirmedBy': confirmed ? 'a' : null,
          'confirmedAt': confirmed ? Timestamp.fromDate(DateTime(2026, 11, 2)) : null,
        });

    Future<void> apply(String loanId, String groupId, {String? guarantorUserId, int amount = 3500}) => FinanceLendingService.apply(
          loanId: loanId,
          config: LendingConfig.parse(_lendingCfg)!,
          amount: amount,
          currency: 'XAF',
          purpose: 'business',
          durationMonths: 6,
          repaymentFrequency: 'monthly',
          groupId: groupId,
          description: '',
          guarantorUserId: guarantorUserId,
        );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      real = FakeFirebaseFirestore();
      db = _Db(real);
      FireStoreUtils.fireStore = real;
      FinanceRegion.uidSource = () => _me;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => _me;
      FinanceService.debugUid = _me;
      FinanceService.debugDb = db;
      FinanceLendingService.debugUid = _me;
      FinanceLendingService.debugDb = db;
      FinanceLendingService.debugPushed = (type, to, values) {};
      await real.doc('users/$_me').set({'id': _me, 'firstName': 'Awa', 'lastName': 'Ndiaye', 'regionIds': [_region]});
      Constant.userModel = UserModel(id: _me, regionIds: [_region]);
      await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await real.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose(_region);
      await real.doc('finance_settings/${_region}_lending').set({..._lendingCfg, 'regionId': _region, 'module': 'lending'});
    });

    tearDown(() {
      FinanceService.debugUid = null;
      FinanceService.debugDb = null;
      FinanceLendingService.debugUid = null;
      FinanceLendingService.debugDb = null;
      FinanceLendingService.debugPushed = null;
      TransactionGuard.reset();
      Constant.userModel = null;
    });

    test('an Association tontine: the request is sent without a guarantor (the client\'s case)', () async {
      await tontine('t1', 'association');
      await apply('loan1', 't1');
      final loan = await read('loan_applications/loan1');
      expect(loan, isNotNull);
      // Straight to the group, with nobody to wait for.
      expect(loan!['status'], 'submitted');
      expect(loan.containsKey('guarantor'), isFalse);
      expect(loan['groupId'], 't1');
      expect(loan['amount'], 3500);
      expect(loan['eligibleVoterIds'], unorderedEquals(['b', 'c']));
    });

    test('a Professional tontine: no guarantor either', () async {
      await tontine('t1', 'professional');
      await salary('t1', 30000);
      await apply('loan1', 't1');
      final loan = await read('loan_applications/loan1');
      expect(loan?['status'], 'submitted');
      expect(loan!.containsKey('guarantor'), isFalse);
      // The cap kept is the one read from the confirmed salary.
      expect(loan['salaryCap'], 10000);
    });

    test('a Professional tontine: refused without a confirmed salary, and nothing is written', () async {
      await tontine('t1', 'professional');
      await expectLater(apply('loan1', 't1'), _reason('salary_not_confirmed'));
      await salary('t1', 30000, confirmed: false);
      await expectLater(apply('loan1', 't1'), _reason('salary_not_confirmed'));
      await salary('t1', 30000, currency: 'EUR');
      await expectLater(apply('loan1', 't1'), _reason('salary_currency_mismatch'));
      // Above a third of a salary in another currency: the currency is the reason.
      await expectLater(apply('loan1', 't1', amount: 20000), _reason('salary_currency_mismatch'));
      expect(await read('loan_applications/loan1'), isNull);
      expect(await read('loan_offers/loan1'), isNull);
    });

    test('a Professional tontine: at most a third of the confirmed salary', () async {
      await tontine('t1', 'professional');
      await salary('t1', 30002);
      await expectLater(apply('loan1', 't1', amount: 10001), _reason('salary_cap_exceeded'));
      expect(await read('loan_applications/loan1'), isNull);
      await apply('loan2', 't1', amount: 10000);
      expect((await read('loan_applications/loan2'))?['amount'], 10000);
    });

    test('an Association tontine has no salary cap', () async {
      await tontine('t1', 'association');
      await apply('loan1', 't1', amount: 500000);
      final loan = await read('loan_applications/loan1');
      expect(loan?['amount'], 500000);
      expect(loan!.containsKey('salaryCap'), isFalse);
    });

    test('a Group tontine still asks for one: refused, and nothing is written', () async {
      await tontine('t1', 'group');
      await expectLater(apply('loan1', 't1'), _reason('guarantor_required'));
      expect(await read('loan_applications/loan1'), isNull);
      expect(await read('loan_offers/loan1'), isNull);
    });

    test('a tontine made before the types existed is a Group one: a guarantor is asked', () async {
      await tontine('t1', null);
      await expectLater(apply('loan1', 't1'), _reason('guarantor_required'));
      expect(await read('loan_applications/loan1'), isNull);
    });

    test('the Loan Centre still asks for one, even where its old setting says no (F41 §3.4): refused, and nothing is written', () async {
      final LendingConfig open = LendingConfig.parse({
        ..._lendingCfg,
        'loanCentre': {'guarantorRequired': false},
      })!;
      expect(open.loanCentreGuarantorRequired, isFalse, reason: 'the region says no');
      await expectLater(
          FinanceLendingService.apply(
            loanId: 'lc1',
            config: open,
            amount: 3500,
            currency: 'XAF',
            purpose: 'business',
            durationMonths: 6,
            repaymentFrequency: 'monthly',
            description: '',
            visibility: 'public',
          ),
          _reason('guarantor_required'));
      expect(await read('loan_applications/lc1'), isNull);
      expect(await read('loan_offers/lc1'), isNull);
    });

    test('a Group tontine with a guarantor: the request waits for their answer', () async {
      await tontine('t1', 'group');
      await real.doc('users/g1').set({'id': 'g1', 'firstName': 'Guy', 'lastName': 'Mbarga'});
      await apply('loan1', 't1', guarantorUserId: 'g1');
      final loan = await read('loan_applications/loan1');
      expect(loan?['status'], 'guarantor_pending');
      expect((loan!['guarantor'] as Map)['userId'], 'g1');
      expect((loan['guarantor'] as Map)['status'], 'invited');
    });

    // APP-SPEC-F41-TONTINE-LOAN-GUARANTOR.
    group('F41', () {
      late List<(String, String)> pushed;
      setUp(() {
        pushed = [];
        FinanceLendingService.resetKept();
        FinanceLendingService.debugPushed = (type, to, values) => pushed.add((type, to));
      });

      /// The tontines settings of the region, `group.guarantorRequired` [required] (null: absent).
      Future<void> tontineSettings(bool? required) => real.doc('finance_settings/${_region}_tontines').set({
            'regionId': _region,
            'module': 'tontines',
            'currencies': ['XAF'],
            'frequencies': ['monthly'],
            'group': {'guarantorRequired': ?required},
          });

      for (final type in ['association', 'professional']) {
        test('a $type tontine: a guarantor given anyway is neither written nor invited', () async {
          await tontine('t1', type);
          if (type == 'professional') await salary('t1', 30000);
          await real.doc('users/g1').set({'id': 'g1', 'firstName': 'Guy', 'lastName': 'Mbarga'});
          await apply('loan1', 't1', guarantorUserId: 'g1');
          final loan = await read('loan_applications/loan1');
          expect(loan?['status'], 'submitted', reason: 'straight to the members\' vote');
          expect(loan!.containsKey('guarantor'), isFalse);
          await pumpEventQueue();
          expect(pushed.where((p) => p.$1 == 'loan_guarantor_request'), isEmpty);
        });
      }

      test("a Group tontine whose region sets group.guarantorRequired false: sent without one", () async {
        await tontineSettings(false);
        await tontine('t1', 'group');
        await apply('loan1', 't1');
        expect((await read('loan_applications/loan1'))?['status'], 'submitted');
      });

      test('a Group tontine: true or absent in the settings still asks for one, and invites them', () async {
        for (final (i, setting) in [(1, true), (2, null)]) {
          await tontineSettings(setting);
          await tontine('t$i', 'group');
          await expectLater(apply('loan$i', 't$i'), _reason('guarantor_required'), reason: 'group.guarantorRequired $setting');
        }
        await real.doc('users/g1').set({'id': 'g1', 'firstName': 'Guy', 'lastName': 'Mbarga'});
        await apply('loan3', 't1', guarantorUserId: 'g1');
        await pumpEventQueue();
        expect(pushed, contains(('loan_guarantor_request', 'g1')));
      });

      test("the setting of the tontine's own region, not the customer's", () async {
        await real.doc('finance_settings/douala_tontines').set({'regionId': 'douala', 'module': 'tontines', 'group': {'guarantorRequired': false}});
        await tontineSettings(true);
        await real.doc('tontines/t1').set({'id': 't1', 'name': 'Douala', 'type': 'group', 'currency': 'XAF', 'status': 'active', 'adminIds': ['a'], 'memberIds': [_me, 'b', 'c'], 'regionId': 'douala'});
        await apply('loan1', 't1');
        expect((await read('loan_applications/loan1'))?['status'], 'submitted');
      });

      test("the sponsor's name: its business name, else the account's name; '' without one", () async {
        await real.doc('users/co').set({'id': 'co', 'firstName': 'Paul', 'lastName': 'Biya', 'accountType': 'business', 'businessProfile': {'companyName': 'Fedhen SARL', 'kind': 'company'}});
        await real.doc('users/p').set({'id': 'p', 'firstName': 'Awa', 'lastName': 'Diallo'});
        expect(await FinanceLendingService.sponsorName('co'), 'Fedhen SARL');
        expect(await FinanceLendingService.sponsorName('p'), 'Awa Diallo');
        expect(await FinanceLendingService.sponsorName('gone'), '');
        expect(await FinanceLendingService.sponsorName(null), '');
      });

      test('who answers for a loan: the sponsor of a Professional or an Association tontine; nobody named for a Group one', () async {
        await real.doc('users/sponsor_1').set({'id': 'sponsor_1', 'businessProfile': {'companyName': 'Quartier Uni', 'kind': 'association'}});
        await tontine('t1', 'association');
        await tontine('t2', 'group');
        await real.doc('tontines/t3').set({'id': 't3', 'type': 'professional', 'memberIds': [_me]});
        expect(await FinanceLendingService.sponsorFor('t1'), ('association', 'Quartier Uni'));
        expect(await FinanceLendingService.sponsorFor('t2'), isNull);
        expect(await FinanceLendingService.sponsorFor('t3'), ('professional', ''), reason: 'no sponsor on the tontine');
        expect(await FinanceLendingService.sponsorFor('missing'), isNull);
      });
    });
  });
}
