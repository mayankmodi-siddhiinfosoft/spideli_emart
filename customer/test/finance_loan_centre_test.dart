// ignore_for_file: subtype_of_sealed_class
// F25 (APP-SPEC-F25-LOAN-CENTRE-NO-VOTE): a Loan Centre loan is published by the
// admin, without a group vote, and everyone but its borrower and guarantor
// can lend on it. Group loans are unchanged.
import 'dart:async' show Completer;

import 'package:cloud_firestore/cloud_firestore.dart'
    show CollectionReference, DocumentReference, DocumentSnapshot, FirebaseException, FirebaseFirestore, GetOptions, Timestamp, TransactionHandler, WriteBatch;
import 'package:customer/screen_ui/finance/lending_screens.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_actions.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_push_tap.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' show Get, GetMaterialApp, LocalesIntl;

DateTime? _d(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

/// [real], whose transactions answer once their writes are in (the fake's own
/// answer before).
class _Db extends Fake implements FirebaseFirestore {
  _Db(this.real);

  final FakeFirebaseFirestore real;

  /// Whether the rules refuse the next read of a loan.
  bool Function() deniesLoan = () => false;

  /// The writes of a transaction are refused.
  bool deniesCommit = false;

  /// Runs before each transaction.
  Future<void> Function()? beforeTransaction;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      path == 'loan_applications' ? _Loans(real.collection(path), () => deniesLoan()) : real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  WriteBatch batch() => real.batch();

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    await beforeTransaction?.call();
    if (deniesCommit) {
      // The funding; keeping its money in the wallet is another one.
      deniesCommit = false;
      throw _denied();
    }
    final T r = await real.runTransaction(transactionHandler);
    await pumpEventQueue();
    return r;
  }
}

FirebaseException _denied() => FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');

/// `loan_applications`, each read of a loan refused while [denies] says so.
class _Loans extends Fake implements CollectionReference<Map<String, dynamic>> {
  _Loans(this.real, this.denies);

  final CollectionReference<Map<String, dynamic>> real;
  final bool Function() denies;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _LoanRef(real.doc(path), denies);
}

class _LoanRef extends Fake implements DocumentReference<Map<String, dynamic>> {
  _LoanRef(this.real, this.denies);

  final DocumentReference<Map<String, dynamic>> real;
  final bool Function() denies;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (denies()) throw _denied();
    return real.get();
  }
}

void main() {
  final now = DateTime(2026, 12, 2, 12);

  // A Loan Centre request of b, guaranteed by g.
  Map<String, dynamic> centreDoc(String status, {Map<String, dynamic> extra = const {}}) => {
        'id': 'l1',
        'borrowerId': 'b',
        'groupId': '',
        'groupName': 'Loan Centre',
        'visibility': 'public',
        'anonymous': true,
        'status': status,
        'regionId': 'yde',
        'currency': 'XAF',
        'amount': 100000,
        'fundedAmount': 0,
        'outstandingAmount': 0,
        'repaidAmount': 0,
        'durationMonths': 3,
        'repaymentFrequency': 'monthly',
        'purpose': 'business',
        'description': 'Stock',
        'eligibleVoterIds': <String>[],
        'lenderIds': <String>[],
        'votes': {'yes': 0, 'no': 0},
        'guarantor': {'userId': 'g', 'status': status == 'guarantor_pending' ? 'invited' : 'accepted'},
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 20)),
        ...extra,
      };
  Loan centre(String status, {Map<String, dynamic> extra = const {}}) => Loan.fromMap(centreDoc(status, extra: extra), _d);

  // A group's loan of b, guaranteed by m1 (who is also a member).
  Loan groupLoan(String status, {Map<String, dynamic> extra = const {}}) => Loan.fromMap({
        'id': 'g1',
        'borrowerId': 'b',
        'groupId': 't1',
        'groupName': 'Family',
        'visibility': 'group',
        'status': status,
        'currency': 'XAF',
        'amount': 100000,
        'durationMonths': 3,
        'repaymentFrequency': 'monthly',
        'purpose': 'business',
        'eligibleVoterIds': ['m1', 'm2'],
        'votes': {'yes': 0, 'no': 0},
        'guarantor': {'userId': 'm1', 'status': 'accepted'},
        ...extra,
      }, _d);

  final settings = {
    'regionId': 'yde',
    'module': 'lending',
    'currencies': ['XAF'],
    'durationsMonths': [3, 6],
    'repaymentFrequencies': ['monthly'],
    'purposes': ['business'],
    'interest': {'method': 'flat', 'annualPercent': 12},
    'feePercent': 0,
    'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
    'paymentMethods': ['wallet'],
  };
  final cfg = LendingConfig.parse(settings)!;

  group('what is a Loan Centre loan', () {
    test('public, or without a group and not a group\'s', () {
      expect(centre('submitted').isLoanCentre, isTrue);
      expect(Loan.fromMap({'id': 'l', 'groupId': ''}, _d).isLoanCentre, isTrue, reason: 'no group, no visibility');
      expect(groupLoan('submitted').isLoanCentre, isFalse);
      expect(Loan.fromMap({'id': 'l', 'groupId': 't1'}, _d).isLoanCentre, isFalse, reason: 'an older group loan has no visibility');
      expect(Loan.fromMap({'id': 'l', 'groupId': '', 'visibility': 'group'}, _d).isLoanCentre, isFalse);
    });
  });

  group('the published list', () {
    LoanOffer offer(String id, {String visibility = 'public', String status = 'funding', DateTime? published, DateTime? created, String regionId = 'yde'}) => LoanOffer.fromMap({
          'loanId': id,
          'visibility': visibility,
          'status': status,
          'currency': 'XAF',
          'amount': 1000,
          'regionId': regionId,
          if (published != null) 'publishedAt': Timestamp.fromDate(published),
          if (created != null) 'createdAt': Timestamp.fromDate(created),
        }, _d);

    test('only public requests in funding', () {
      final list = LoanOffer.published([
        offer('ok'),
        offer('group', visibility: 'group'),
        for (final s in ['guarantor_pending', 'submitted', 'under_review', 'voting', 'rejected', 'cancelled', 'agreement_pending', 'active', 'repaid']) offer(s, status: s),
      ]);
      expect(list.map((o) => o.id), ['ok']);
    });

    test('the last published first; a copy without publishedAt by its createdAt', () {
      final list = LoanOffer.published([
        offer('none'),
        offer('published 1 Dec, asked long ago', published: DateTime(2026, 12, 1), created: DateTime(2026, 1, 1)),
        offer('older copy of 15 Nov', created: DateTime(2026, 11, 15)),
        offer('published 10 Nov', published: DateTime(2026, 11, 10), created: DateTime(2026, 11, 30)),
      ]);
      expect(list.map((o) => o.id), ['published 1 Dec, asked long ago', 'older copy of 15 Nov', 'published 10 Nov', 'none']);
    });

    test('the interest shown: the offer\'s own, else the one the agreement will use', () {
      expect(offer('a').annualInterest(cfg), 12);
      expect(LoanOffer.fromMap({'currency': 'XAF', 'interestPercent': 8}, _d).annualInterest(cfg), 8);
      expect(LoanOffer.fromMap({'currency': 'EUR', 'regionId': 'yde'}, _d).annualInterest(cfg), isNull, reason: 'a currency its region does not lend in');
      expect(LoanOffer.fromMap({'regionId': 'yde'}, _d).annualInterest(cfg), isNull, reason: 'no currency');
      expect(offer('a', regionId: '').annualInterest(cfg), isNull, reason: 'a copy without its region: never the viewer\'s rate');
      expect(offer('a').annualInterest(null), isNull);
    });

    test('a loan\'s interest is its own region\'s', () {
      expect(centre('funding').annualInterest(cfg), 12);
      expect(centre('funding', extra: {'regionId': null}).annualInterest(cfg), isNull);
      expect(centre('funding', extra: {'currency': 'EUR'}).annualInterest(cfg), isNull);
      expect(centre('funding').annualInterest(null), isNull);
    });

    test('every published one is listed, not 200 of them', () async {
      final db = FakeFirebaseFirestore();
      FinanceLendingService.debugDb = db;
      addTearDown(() => FinanceLendingService.debugDb = null);
      for (int i = 0; i < 205; i++) {
        await db.doc('loan_offers/o$i').set({
          'loanId': 'o$i', 'visibility': 'public', 'status': 'funding', 'amount': 1, 'currency': 'XAF', //
          'publishedAt': Timestamp.fromDate(DateTime(2026, 1, 1).add(Duration(hours: i))),
        });
      }
      final list = await FinanceLendingService.loanCentreOffers().first;
      expect((list.length, list.first.id, list.last.id), (205, 'o204', 'o0'));
    });

    testWidgets('each shows the rate of its own region; none without its region', (tester) async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      FinanceLendingService.debugDb = db;
      addTearDown(() => FinanceLendingService.debugDb = null);
      await db.doc('finance_settings/yde_lending').set(settings);
      await db.doc('finance_settings/dla_lending').set({...settings, 'regionId': 'dla', 'interest': {'method': 'flat', 'annualPercent': 7}});
      for (final (id, region) in [('a', 'yde'), ('b', 'dla'), ('c', null)]) {
        await db.doc('loan_offers/$id').set({
          'loanId': id, 'visibility': 'public', 'status': 'funding', 'amount': 1000, 'fundedAmount': 0, 'currency': 'XAF', //
          'durationMonths': 6, 'repaymentFrequency': 'monthly', 'purpose': 'business', 'regionId': ?region,
        });
      }
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const Scaffold(body: SingleChildScrollView(child: LoanCentreList()))));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(LoanOfferTile), findsNWidgets(3));
      expect(find.textContaining('12%'), findsOneWidget);
      expect(find.textContaining('7%'), findsOneWidget);
      expect(find.textContaining('a year'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a row without its region shows no rate, whatever the settings at hand', (tester) async {
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        home: Scaffold(body: LoanOfferTile(config: cfg, offer: offer('a', regionId: ''))),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('12%'), findsNothing);
    });

    test('from the database: the offers only, never the requests', () async {
      final db = FakeFirebaseFirestore();
      FinanceLendingService.debugDb = db;
      addTearDown(() => FinanceLendingService.debugDb = null);
      await db.doc('loan_applications/unpublished').set(centreDoc('funding'));
      await db.doc('loan_offers/waiting').set({'loanId': 'waiting', 'visibility': 'public', 'status': 'under_review', 'amount': 1, 'currency': 'XAF'});
      await db.doc('loan_offers/group').set({'loanId': 'group', 'visibility': 'group', 'status': 'funding', 'amount': 1, 'currency': 'XAF'});
      await db.doc('loan_offers/old').set({'loanId': 'old', 'visibility': 'public', 'status': 'funding', 'amount': 1, 'currency': 'XAF', 'createdAt': Timestamp.fromDate(DateTime(2026, 10, 1))});
      await db.doc('loan_offers/new').set({
        'loanId': 'new',
        'visibility': 'public',
        'status': 'funding',
        'amount': 100000,
        'fundedAmount': 25000,
        'currency': 'XAF',
        'durationMonths': 6,
        'repaymentFrequency': 'monthly',
        'purpose': 'business',
        'scoreBand': 'good',
        'createdAt': Timestamp.fromDate(DateTime(2026, 9, 1)),
        'publishedAt': Timestamp.fromDate(DateTime(2026, 12, 1)),
      });
      final list = await FinanceLendingService.loanCentreOffers().first;
      expect(list.map((o) => o.id), ['new', 'old']);
      expect((list.first.amount, list.first.fundedAmount, list.first.fundingProgress, list.first.scoreBand), (100000, 25000, 0.25, 'good'));
    });

    testWidgets('a row shows its terms and what is funded', (tester) async {
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: LoanOfferTile(
              config: cfg,
              offer: LoanOffer.fromMap({
                'id': 'l1', 'visibility': 'public', 'status': 'funding', 'currency': 'XAF', 'amount': 100000, 'fundedAmount': 25000,
                'durationMonths': 6, 'repaymentFrequency': 'monthly', 'purpose': 'business', 'scoreBand': 'good', 'regionId': 'yde',
                // Never in a copy: it would not be shown either.
                'borrowerId': 'b', 'borrowerName': 'Awa Ndiaye',
              }, _d),
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Business project'), findsOneWidget);
      expect(find.textContaining('6 months'), findsOneWidget);
      expect(find.textContaining('Every month'), findsOneWidget);
      expect(find.textContaining('12%'), findsOneWidget);
      expect(find.textContaining('Good score'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.textContaining('Awa'), findsNothing);
    });
  });

  group('the anonymous copy', () {
    test('never the borrower, the guarantor or the lenders; nothing of the admin\'s', () {
      for (final l in [centre('guarantor_pending'), centre('submitted'), centre('rejected'), groupLoan('voting')]) {
        final copy = LoanPlans.offerCopy(l);
        for (final hidden in ['borrowerId', 'borrowerName', 'groupName', 'description', 'guarantor', 'eligibleVoterIds', 'lenderIds', 'fees', 'publishedAt', 'approvedAt', 'approvedBy']) {
          expect(copy.containsKey(hidden), isFalse, reason: hidden);
        }
      }
    });

    test('a Loan Centre copy carries the band the request was made with', () {
      const fees = {'riskBand': 'poor', 'originationPercent': 2};
      expect(LoanPlans.offerCopy(centre('submitted', extra: {'fees': fees}))['scoreBand'], 'poor');
      expect(LoanPlans.offerCopy(centre('submitted', extra: {'fees': fees, 'scoreBand': 'good'}))['scoreBand'], 'good');
      expect(LoanPlans.offerCopy(groupLoan('submitted', extra: {'fees': fees}))['scoreBand'], 'fair', reason: 'unchanged');
    });

    test('before publication the whole copy; afterwards only what the app changes, never funding nor publishedAt', () {
      for (final s in ['guarantor_pending', 'submitted', 'under_review', 'rejected', 'cancelled']) {
        final w = LoanPlans.offerSync(centre(s));
        expect((w.path, w.op, w.data['status'], w.data['visibility']), ('loan_offers/l1', 'merge', s, 'public'), reason: s);
        expect(w.data.containsKey('publishedAt'), isFalse);
      }
      final funding = LoanPlans.offerSync(centre('funding', extra: {'fundedAmount': 40000}));
      expect((funding.op, funding.data['fundedAmount'], funding.data['regionId']), ('update', 40000, 'yde'));
      expect(funding.data.keys.toSet(), {'fundedAmount', 'regionId', 'updatedAt'});
      for (final s in ['agreement_pending', 'disbursing', 'active', 'overdue', 'repaid', 'defaulted']) {
        final w = LoanPlans.offerSync(centre(s, extra: {'fundedAmount': 100000}));
        expect(w.op, 'update', reason: s);
        expect(w.data.keys.toSet(), {'status', 'fundedAmount', 'regionId', 'updatedAt'}, reason: s);
        expect((w.data['status'], w.data['fundedAmount']), (s, 100000));
      }
    });

    test('the copy names the loan\'s region, in each of the app\'s writes; a loan without one leaves it out', () {
      expect(LoanPlans.offerCopy(centre('submitted'))['regionId'], 'yde');
      for (final s in ['guarantor_pending', 'cancelled', 'funding', 'agreement_pending', 'repaid']) {
        expect(LoanPlans.offerSync(centre(s)).data['regionId'], 'yde', reason: s);
        expect(LoanPlans.offerSync(centre(s, extra: {'regionId': null})).data.containsKey('regionId'), isFalse, reason: s);
      }
      expect(LoanPlans.offerSync(groupLoan('funding', extra: {'regionId': 'dla'})).data['regionId'], 'dla');
      expect(LoanPlans.offerCopy(groupLoan('funding')).containsKey('regionId'), isFalse);
    });

    test('a group\'s copy is written whole, as before', () {
      final w = LoanPlans.offerSync(groupLoan('funding'));
      expect((w.op, w.data['status'], w.data['groupId'], w.data['visibility']), ('merge', 'funding', 't1', 'group'));
    });

    test('a request asks for no status or date that is the admin\'s', () {
      final m = LoanPlans.apply(
        loanId: 'l1', uid: 'b', groupId: '', groupName: 'Loan Centre', memberIds: const [], amount: 100000, currency: 'XAF', purpose: 'business',
        durationMonths: 3, repaymentFrequency: 'monthly', description: '', visibility: 'public', guarantorUserId: 'g',
      ).single.data;
      expect(m['status'], 'guarantor_pending');
      for (final k in ['approvedBy', 'approvedAt', 'publishedAt']) {
        expect(m.containsKey(k), isFalse, reason: k);
      }
    });
  });

  group('who sees it', () {
    test('before publication, its borrower and guarantor only', () {
      for (final s in ['guarantor_pending', 'submitted', 'under_review', 'rejected', 'cancelled']) {
        expect(LoanActions.canSee(centre(s), 'b'), isTrue, reason: s);
        expect(LoanActions.canSee(centre(s), 'g'), isTrue, reason: s);
        expect(LoanActions.canSee(centre(s), 'x'), isFalse, reason: s);
        expect(LoanActions.canSee(centre(s), ''), isFalse, reason: s);
      }
    });
    test('everyone while it is being funded; then the lenders too', () {
      expect(LoanActions.canSee(centre('funding'), 'x'), isTrue);
      expect(LoanActions.canSee(centre('active'), 'x'), isFalse);
      expect(LoanActions.canSee(centre('active', extra: {'lenderIds': ['x']}), 'x'), isTrue);
    });
    test('a group\'s loan is unchanged', () {
      for (final s in ['submitted', 'under_review', 'voting', 'funding', 'active']) {
        expect(LoanActions.canSee(groupLoan(s), 'm2'), isTrue, reason: s);
      }
    });
    test('group requests never list one', () async {
      final db = FakeFirebaseFirestore();
      FinanceLendingService.debugDb = db;
      FinanceLendingService.debugUid = 'm1';
      addTearDown(() {
        FinanceLendingService.debugDb = null;
        FinanceLendingService.debugUid = null;
      });
      await db.doc('loan_applications/c').set(centreDoc('under_review', extra: {'eligibleVoterIds': ['m1']}));
      await db.doc('loan_applications/g').set({'groupId': 't1', 'status': 'submitted', 'eligibleVoterIds': ['m1'], 'createdAt': Timestamp.fromDate(DateTime(2026, 11, 1))});
      expect((await FinanceLendingService.groupRequests().first).map((l) => l.id), ['g']);
    });
  });

  group('lending', () {
    test('anyone but the borrower and the guarantor, up to what is left', () {
      final l = centre('funding', extra: {'fundedAmount': 60000});
      expect(LoanActions.canFund(l, 'x'), isTrue, reason: 'in no group, in no list of voters');
      expect(LoanChecks.fund(l, 'x', 40000, restricted: false, walletBalance: 40000), isNull);
      expect(LoanChecks.fund(l, 'x', 40001, restricted: false), 'amount_out_of_range');
      expect(LoanChecks.fund(l, 'x', 0, restricted: false), 'amount_out_of_range');
      expect(LoanChecks.fund(l, 'x', 40000, restricted: false, walletBalance: 39999), 'insufficient_funds');
      expect(LoanActions.canFund(l, 'b'), isFalse);
      expect(LoanChecks.fund(l, 'b', 1000, restricted: false), 'state_changed');
      expect(LoanActions.canFund(l, 'g'), isFalse);
      expect(LoanChecks.fund(l, 'g', 1000, restricted: false), 'guarantor_cannot_lend');
      expect(LoanErrors.message('guarantor_cannot_lend'), isNotNull);
      expect(LoanActions.canFund(l, ''), isFalse);
      expect(LoanActions.canFund(centre('funding', extra: {'fundedAmount': 100000}), 'x'), isFalse);
      for (final s in ['guarantor_pending', 'submitted', 'under_review', 'voting', 'agreement_pending', 'active', 'repaid', 'rejected']) {
        expect(LoanChecks.fund(centre(s), 'x', 1000, restricted: false), 'state_changed', reason: s);
      }
    });

    test('a group\'s loan: its voters only, its guarantor as before', () {
      expect(LoanActions.canFund(groupLoan('funding'), 'm2'), isTrue);
      expect(LoanActions.canFund(groupLoan('funding'), 'm1'), isTrue, reason: 'the guarantor, a voter');
      expect(LoanActions.canFund(groupLoan('funding'), 'x'), isFalse);
      expect(LoanActions.canFund(groupLoan('funding'), 'b'), isFalse);
    });
  });

  group('no vote', () {
    test('never on a Loan Centre loan, whatever it says', () {
      final l = centre('voting', extra: {'eligibleVoterIds': ['x'], 'votes': {'yes': 1, 'no': 0}, 'votingEndsAt': Timestamp.fromDate(now.add(const Duration(days: 1)))});
      expect(LoanActions.hasVote(l), isFalse);
      expect(LoanActions.canVote(l, 'x', alreadyVoted: false, now: now), isFalse);
      expect(LoanActions.canCloseVote(l, 'b', now: now.add(const Duration(days: 2))), isFalse, reason: 'closing would set funding');
      expect(LoanChecks.vote(l, 'x', now: now, restricted: false), 'state_changed');
      expect(LoanChecks.closeVote(l, 'x', now: now.add(const Duration(days: 2))), 'state_changed');
      expect(LoanActions.labelOf(l), 'Under review');
      expect(FinanceActions.collect(uid: 'x', now: now, groupLoans: [l], toDate: _d), isEmpty);
    });

    test('a group\'s loan votes as before', () {
      final l = groupLoan('voting');
      expect(LoanActions.hasVote(l), isTrue);
      expect(LoanActions.canVote(l, 'm1', alreadyVoted: false, now: now), isTrue);
      expect(LoanActions.canCloseVote(groupLoan('voting', extra: {'votes': {'yes': 2, 'no': 0}}), 'b', now: now), isTrue);
      expect(LoanActions.labelOf(l), 'Members are voting');
    });

    test('the timeline: Guarantor, Review, Published, Funded, Active', () {
      final t = LoanActions.timeline(centre('guarantor_pending'));
      expect([for (final k in t.labels) enUS[k] ?? k], ['Guarantor', 'Review', 'Published', 'Funded', 'Active']);
      const at = {
        'guarantor_pending': 0, 'submitted': 1, 'under_review': 1, 'voting': 1, 'funding': 2, 'agreement_pending': 3, 'disbursing': 3,
        'active': 4, 'overdue': 4, 'repaid': 4, 'defaulted': 4, 'rejected': -1, 'cancelled': -1,
      };
      at.forEach((s, i) => expect(LoanActions.timeline(centre(s)).current, i, reason: s));
    });

    test('a group\'s timeline keeps its vote', () {
      final t = LoanActions.timeline(groupLoan('voting'));
      expect(t.labels[t.current], 'Members are voting');
      expect(t.labels, hasLength(LoanActions.steps.length));
      expect(LoanActions.timeline(groupLoan('overdue')).current, LoanActions.steps.indexOf('active'));
      expect(LoanActions.timeline(groupLoan('rejected')).current, -1);
    });
  });

  group('the steps of the app keep the copy up to date', () {
    late FakeFirebaseFirestore db;
    late _Db app;
    Future<Map<String, dynamic>> read(String path) async => (await db.doc(path).get()).data() ?? const {};
    Future<Map<String, dynamic>> offer() async {
      await pumpEventQueue();
      return read('loan_offers/l1');
    }

    final published = Timestamp.fromDate(DateTime(2026, 12, 1));

    Future<void> wallet(String uid, int balance) => db.doc('financial_accounts/wallet_${uid}_XAF').set({
          'id': 'wallet_${uid}_XAF', 'userId': uid, 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': balance, //
        });

    /// The request as the admin published it, with its copy.
    Future<void> publish() async {
      await db.doc('loan_applications/l1').set(centreDoc('funding', extra: {'approvedBy': 'admin:1', 'approvedAt': published, 'publishedAt': published}));
      await db.doc('loan_offers/l1').set({
        'loanId': 'l1', 'visibility': 'public', 'groupId': '', 'status': 'funding', 'scoreBand': 'good', 'votingEndsAt': null, 'amount': 100000,
        'currency': 'XAF', 'durationMonths': 3, 'repaymentFrequency': 'monthly', 'interestPercent': 0, 'purpose': 'business', 'fundedAmount': 0,
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 20)), 'publishedAt': published, 'updatedAt': published, //
      });
    }

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      FinanceLendingService.debugDb = app = _Db(db);
      FinanceLendingService.debugUid = 'b';
      await db.doc('finance_settings/yde_lending').set(settings);
      for (final u in ['b', 'g', 'x', 'y']) {
        await db.doc('users/$u').set({'id': u, 'firstName': u});
        await wallet(u, 200000);
      }
      await db.doc('financial_accounts/platform_XAF').set({'id': 'platform_XAF', 'kind': 'platform', 'currency': 'XAF', 'status': 'active', 'balance': 0});
    });

    tearDown(() {
      FinanceLendingService.debugDb = null;
      FinanceLendingService.debugUid = null;
    });

    test('the borrower withdraws: the copy is made with no name, then cancelled', () async {
      await db.doc('loan_applications/l1').set(centreDoc('submitted'));
      await FinanceLendingService.cancel('l1');
      final o = await offer();
      expect((o['status'], o['visibility'], o['fundedAmount']), ('cancelled', 'public', 0));
      expect(o.containsKey('borrowerId'), isFalse);
      expect(o.containsKey('publishedAt'), isFalse);
    });

    test('the guarantor declines: rejected', () async {
      await db.doc('loan_applications/l1').set(centreDoc('guarantor_pending'));
      FinanceLendingService.debugUid = 'g';
      await FinanceLendingService.declineGuarantor('l1', reason: 'Not now');
      expect((await offer())['status'], 'rejected');
    });

    test('from published to repaid: the amounts and the statuses follow, the admin\'s fields stay', () async {
      await publish();
      FinanceLendingService.debugUid = 'x';
      await FinanceLendingService.fund('l1', 40000, const FinanceFunding.wallet(), 'k1', currency: 'XAF', regionId: 'yde');
      var o = await offer();
      expect((o['status'], o['fundedAmount'], o['publishedAt']), ('funding', 40000, published));
      expect((await read('loan_applications/l1'))['status'], 'funding');
      expect((await read('financial_accounts/wallet_x_XAF'))['balance'], 160000);
      expect((await read('financial_accounts/loan_l1'))['balance'], 40000);
      expect((await read('loan_fundings/l1_x_1'))['amount'], 40000);

      // More than what is left is refused, with nothing written.
      FinanceLendingService.debugUid = 'y';
      await expectLater(FinanceLendingService.fund('l1', 60001, const FinanceFunding.wallet(), 'k2', currency: 'XAF', regionId: 'yde'), _reason('amount_out_of_range'));
      await FinanceLendingService.fund('l1', 60000, const FinanceFunding.wallet(), 'k3', currency: 'XAF', regionId: 'yde');
      o = await offer();
      expect((o['status'], o['fundedAmount'], o['publishedAt']), ('agreement_pending', 100000, published));
      expect(await FinanceLendingService.loanCentreOffers().first, isEmpty, reason: 'fully funded: not in the list any more');

      FinanceLendingService.debugUid = 'b';
      await FinanceLendingService.acceptAgreement('l1', 1);
      expect((await offer())['status'], 'active');

      final int owed = (await read('loan_applications/l1'))['outstandingAmount'] as int;
      await FinanceLendingService.repay('l1', owed, const FinanceFunding.wallet(), 'r1');
      o = await offer();
      expect((await read('loan_applications/l1'))['status'], 'repaid');
      expect((o['status'], o['fundedAmount'], o['publishedAt']), ('repaid', 100000, published));
      expect(o.containsKey('borrowerId'), isFalse);
    });

    test('the borrower and the guarantor are refused, with nothing written', () async {
      await publish();
      FinanceLendingService.debugUid = 'b';
      await expectLater(FinanceLendingService.fund('l1', 1000, const FinanceFunding.wallet(), 'k1', currency: 'XAF', regionId: 'yde'), _reason('state_changed'));
      FinanceLendingService.debugUid = 'g';
      await expectLater(FinanceLendingService.fund('l1', 1000, const FinanceFunding.wallet(), 'k2', currency: 'XAF', regionId: 'yde'), _reason('guarantor_cannot_lend'));
      expect((await db.collection('loan_fundings').get()).docs, isEmpty);
      expect((await db.collection('ledger_transactions').get()).docs, isEmpty);
      expect((await offer())['fundedAmount'], 0);
    });

    // The rules let a non-lender read a Loan Centre loan only while it is funding.
    group('completed by someone else', () {
      const card = FinanceFunding.gateway('stripe', 'pi_1');
      Future<int> walletOf(String uid) async => (await read('financial_accounts/wallet_${uid}_XAF'))['balance'] as int;

      /// The reads of the loan are refused from the [n]th on.
      void denyFrom(int n) {
        int reads = 0;
        app.deniesLoan = () => ++reads >= n;
      }

      Future<Map<String, dynamic>> lend(FinanceFunding funding, {int amount = 40000}) =>
          FinanceLendingService.fund('l1', amount, funding, 'k1', currency: 'XAF', regionId: 'yde');

      Future<void> expectKept(Map<String, dynamic> reply) async {
        expect(reply['status'], 'succeeded');
        expect(reply['instructions'], isNotNull);
        expect(await walletOf('x'), 240000);
        final op = await read('wallet_operations/stripe_pi_1');
        expect((op['userId'], op['amount'], op['currency'], op['regionId']), ('x', 40000, 'XAF', 'yde'));
        expect(op['purpose'], {'kind': 'loan_fundings', 'id': 'l1'});
        expect((await db.collection('loan_fundings').get()).docs, isEmpty);
      }

      setUp(() async {
        await publish();
        FinanceLendingService.debugUid = 'x';
      });

      test('before the first read: a gateway payment is kept in the wallet, once', () async {
        denyFrom(1);
        await expectKept(await lend(card));
        await expectKept(await lend(card));
      });

      test('between the two reads: a gateway payment is kept in the wallet', () async {
        denyFrom(2);
        await expectKept(await lend(card));
      });

      test('between the read and the write: what the loan is now says so', () async {
        app.deniesCommit = true;
        denyFrom(2);
        await expectKept(await lend(card));
      });

      test('a loan that is gone: a gateway payment is kept too', () async {
        await db.doc('loan_applications/l1').delete();
        await expectKept(await lend(card));
      });

      test('a wallet payer is told it is no longer possible, and pays nothing', () async {
        for (final n in [1, 2]) {
          denyFrom(n);
          await expectLater(lend(const FinanceFunding.wallet()), _reason('state_changed'));
        }
        expect(await walletOf('x'), 200000);
        expect((await db.collection('wallet_operations').get()).docs, isEmpty);
      });

      test('a funding already made is found, never kept a second time', () async {
        await lend(card);
        denyFrom(1);
        expect((await lend(card))['instructions'], isNull);
        expect(await walletOf('x'), 200000);
      });

      test('a refused write on a loan still open stays a refusal', () async {
        app.deniesCommit = true;
        await expectLater(lend(card), _reason('permission_denied'));
        app.deniesCommit = true;
        await expectLater(lend(const FinanceFunding.wallet()), _reason('permission_denied'));
        expect((await db.collection('wallet_operations').get()).docs, isEmpty);
      });

      test('readable: the gateway payment funds the loan, as before', () async {
        final reply = await lend(card);
        expect(reply['status'], 'succeeded');
        expect(reply['instructions'], isNull);
        expect((await read('loan_fundings/l1_x_1'))['amount'], 40000);
        expect((await read('loan_applications/l1'))['fundedAmount'], 40000);
        expect(await walletOf('x'), 200000);
        expect((await db.collection('wallet_operations').get()).docs, isEmpty);
      });
    });

    /// Lends [amount] with the copy's own transaction held: whether the answer
    /// came before it.
    Future<bool> answersBeforeCopy(int amount) async {
      await publish();
      FinanceLendingService.debugUid = 'x';
      final held = Completer<void>();
      final reached = Completer<void>();
      int transactions = 0;
      app.beforeTransaction = () async {
        if (++transactions != 2) return;
        reached.complete();
        await held.future;
      };
      bool answered = false;
      final reply = FinanceLendingService.fund('l1', amount, const FinanceFunding.wallet(), 'k1', currency: 'XAF', regionId: 'yde').then((_) => answered = true);
      await reached.future;
      await pumpEventQueue();
      final bool before = answered;
      held.complete();
      await reply;
      return before;
    }

    test('the last funding waits for the copy, so it never stays in funding', () async {
      expect(await answersBeforeCopy(100000), isFalse);
      expect((await read('loan_offers/l1'))['status'], 'agreement_pending');
    });

    test('a funding that leaves some to lend does not wait for it', () async {
      expect(await answersBeforeCopy(40000), isTrue);
      expect((await offer())['fundedAmount'], 40000);
    });
  });

  group('the dashboard\'s actions', () {
    test('name the Loan Centre in the user\'s language, a group as it is stored', () {
      Get.addTranslations({'fr': frFR});
      final old = Get.locale;
      Get.locale = const Locale('fr');
      addTearDown(() {
        Get.locale = old;
        Get.clearTranslations();
      });
      final actions = FinanceActions.collect(
        uid: 'b', now: now, borrowed: [centre('agreement_pending'), centre('overdue'), groupLoan('overdue')], toDate: _d, //
      );
      expect(actions.map((a) => a.detail), unorderedEquals(['Centre de prêts', 'Centre de prêts', 'Family']));
    });
  });

  group('loan_published', () {
    test('opens the loan; without its id, the loans', () {
      expect(FinancePushTap.targetOf({'type': 'loan_published', 'loanId': 'l1'}), (kind: FinanceTapKind.loan, id: 'l1'));
      expect(FinancePushTap.targetOf({'type': 'loan_published'}), (kind: FinanceTapKind.loans, id: ''));
      expect(FinancePushTap.targetOf({'type': 'loan_approved', 'loanId': 'g1'}), (kind: FinanceTapKind.loan, id: 'g1'));
    });
  });

  test('the words are in English, French and Arabic', () {
    for (final k in [
      ...LoanActions.loanCentreSteps,
      'Loan Centre',
      'No active loan requests in the Loan Centre.',
      'Your loan request of @amount was approved. It is now in the Loan Centre, open to lenders.',
      'You are the guarantor of this loan: you cannot lend on it.',
      'Payslips, invoices, a business plan... Only the reviewers see them.',
      'Hide your name and account identity from other members.',
    ]) {
      for (final map in [enUS, frFR, arAR]) {
        expect(map[k], isNotNull, reason: k);
      }
    }
  });
}
