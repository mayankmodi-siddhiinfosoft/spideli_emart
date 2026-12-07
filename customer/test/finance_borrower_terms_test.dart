// ignore_for_file: subtype_of_sealed_class
// F38 (APP-SPEC-F38-BORROWER-LOAN-TERMS), client point 38: "Allow the
// customer requesting a loan to define for themselves the repayment date,
// the repayment interest rate, and the number of installments they intend
// to make (once, twice, etc.) to repay the loan."
//
// Where the region allows it (finance_settings/{region}_lending.
// borrowerTerms), a request carries the borrower's own rate, number of
// installments and last day; its agreement and its schedule are worked out
// from them. Every other loan is as before. The rules, the plans and the
// service, against a database. The screens: finance_borrower_terms_screens_test.dart.
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_group_rules.dart' show Frequency;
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

DateTime? _d(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

const String _region = 'yaounde';

/// The region's Member loans settings, as the admin saves them: the
/// region's own rate is 12 % a year, flat.
const Map<String, dynamic> _base = {
  'currencies': ['XAF'],
  'durationsMonths': [3, 6, 12],
  'repaymentFrequencies': ['monthly'],
  'purposes': ['business'],
  'interest': {'method': 'flat', 'annualPercent': 12},
  'feePercent': 0,
  'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
  'paymentMethods': ['wallet'],
};

/// The borrower chooses: from 5 % to 12 % a year, up to 6 installments, the
/// last one within 12 months, at least 7 days apart.
const Map<String, dynamic> _choice = {'enabled': true, 'minInterestPercent': 5, 'maxInterestPercent': 12, 'maxInstallments': 6, 'maxMonths': 12, 'minDaysBetween': 7};

Map<String, dynamic> _settings([Map<String, dynamic> terms = _choice, Map<String, dynamic> extra = const {}]) => {..._base, 'borrowerTerms': terms, ...extra};

LendingConfig _cfg([Map<String, dynamic> terms = _choice, Map<String, dynamic> extra = const {}]) => LendingConfig.parse(_settings(terms, extra))!;

BorrowerTerms _terms(Map<String, dynamic> raw) => BorrowerTerms.parse(raw);

/// The keys the security rules let each document have (firestore.rules.draft:
/// fLoanApplyOk, fAgreementOk, fOfferWriteOk and loan_schedules).
const Set<String> _requestKeys = {
  'id', 'borrowerId', 'borrowerName', 'groupId', 'groupName', 'visibility', 'anonymous', 'interestPercent', 'salaryCap', 'guarantor', 'liablePartyId', 'scoreBand', 'fees', //
  'status', 'currency', 'amount', 'fundedAmount', 'outstandingAmount', 'repaidAmount', 'durationMonths', 'repaymentFrequency', 'termsChosenByBorrower', 'installmentCount',
  'finalRepaymentDate', 'purpose', 'description', 'eligibleVoterIds', 'lenderIds', 'votes', 'documents', 'regionId', 'createdAt', 'updatedAt',
};
const Set<String> _agreementKeys = {
  'loanId', 'borrowerId', 'version', 'principal', 'currency', 'interestMethod', 'annualInterestPercent', 'fee', 'totalRepayable', 'latePenaltyPercent', 'durationMonths', //
  'repaymentFrequency', 'terms', 'installments', 'createdAt', 'acceptedAt',
};
const Set<String> _offerKeys = {
  'loanId', 'groupId', 'visibility', 'amount', 'currency', 'durationMonths', 'repaymentFrequency', 'interestPercent', 'termsChosenByBorrower', 'installmentCount', //
  'finalRepaymentDate', 'purpose', 'scoreBand', 'status', 'fundedAmount', 'votes', 'votingEndsAt', 'regionId', 'createdAt', 'updatedAt',
};
const Set<String> _installmentKeys = {'number', 'dueDate', 'amount', 'principal', 'interest', 'penalty', 'amountDue', 'paidAmount', 'status'};

/// The end of [day], as a request keeps the day the borrower chose.
DateTime _endOf(DateTime day) => DateTime(day.year, day.month, day.day, 23, 59, 59, 999);

/// A request of b whose borrower chose the terms: [rate] % a year, [count]
/// installments, the last one on [finalDay].
Map<String, dynamic> _ownLoan({
  required DateTime finalDay,
  int count = 3,
  num rate = 8,
  String status = 'funding',
  int months = 3,
  Map<String, dynamic> extra = const {},
}) =>
    {
      'id': 'l1',
      'borrowerId': 'b',
      'groupId': '',
      'groupName': 'Loan Centre',
      'visibility': 'public',
      'anonymous': true,
      'status': status,
      'regionId': _region,
      'currency': 'XAF',
      'amount': 100000,
      'fundedAmount': 0,
      'outstandingAmount': 0,
      'repaidAmount': 0,
      'interestPercent': rate,
      'durationMonths': months,
      'repaymentFrequency': 'custom',
      'termsChosenByBorrower': true,
      'installmentCount': count,
      'finalRepaymentDate': Timestamp.fromDate(_endOf(finalDay)),
      'purpose': 'business',
      'description': 'Stock',
      'eligibleVoterIds': <String>[],
      'lenderIds': <String>[],
      'votes': {'yes': 0, 'no': 0},
      'createdAt': Timestamp.fromDate(DateTime(2026, 12, 4, 10, 30)),
      ...extra,
    };

/// The most the security rules let a loan with the borrower's terms repay
/// (fAgreementTermsOk): flat interest at its rate from [now] to its last
/// day, or [count] x [minDays] days when that is longer, + 1 day, + 1 minor
/// unit an installment.
int _rulesMost({required int principal, required num rate, required DateTime now, required DateTime finalDate, required int count, required int minDays}) {
  const int day = 86400000;
  final int ahead = finalDate.millisecondsSinceEpoch - now.millisecondsSinceEpoch;
  final int least = count * minDays * day;
  return principal + (principal * rate * (math.max(ahead, least) + day) / 3153600000000.0).ceil() + count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The plans stamp their documents with the server's time: the fake's own
  // stamps, from the first plan on (the kind of stamp is kept for the run).
  FakeFirebaseFirestore();

  // The client asks on 4 December 2026, at 10:30.
  final DateTime now = DateTime(2026, 12, 4, 10, 30);

  group('the region\'s settings (borrowerTerms)', () {
    test('off unless the admin turned it on with a highest rate', () {
      expect(LendingConfig.parse(_base)!.borrowerTerms.enabled, isFalse);
      expect(_terms({}).enabled, isFalse);
      expect(_terms({'maxInterestPercent': 12}).enabled, isFalse, reason: 'not turned on');
      expect(_terms({'enabled': false, 'maxInterestPercent': 12}).enabled, isFalse);
      expect(_terms({'enabled': 'true', 'maxInterestPercent': 12}).enabled, isFalse, reason: 'true only');
      expect(_terms({'enabled': true}).enabled, isFalse, reason: 'no highest rate');
      expect(_terms({'enabled': true, 'maxInterestPercent': '12'}).enabled, isFalse, reason: 'not a number');
      expect(BorrowerTerms.parse(null).enabled, isFalse);
      expect(BorrowerTerms.parse('yes').enabled, isFalse);
    });

    test('on: the limits, and what a limit left out is', () {
      final t = _terms({'enabled': true, 'maxInterestPercent': 12});
      expect((t.enabled, t.minInterestPercent, t.maxInterestPercent, t.maxInstallments, t.maxMonths, t.minDaysBetween), (true, 0.0, 12.0, 12, 12, 7));
      final all = _terms({'enabled': true, 'minInterestPercent': 5, 'maxInterestPercent': 12.5, 'maxInstallments': 4, 'maxMonths': 24, 'minDaysBetween': 14});
      expect((all.enabled, all.minInterestPercent, all.maxInterestPercent, all.maxInstallments, all.maxMonths, all.minDaysBetween), (true, 5.0, 12.5, 4, 24, 14));
      // The same lowest and highest: the region's own rate, nothing to choose.
      expect(_terms({'enabled': true, 'minInterestPercent': 8, 'maxInterestPercent': 8}).enabled, isTrue);
      expect(_terms({'enabled': true, 'maxInterestPercent': 0}).enabled, isTrue, reason: 'interest-free loans');
    });

    test('a limit outside its range is brought in only where that is stricter', () {
      final t = _terms({'enabled': true, 'minInterestPercent': -3, 'maxInterestPercent': 150, 'maxInstallments': 500, 'maxMonths': 500});
      expect((t.enabled, t.minInterestPercent, t.maxInterestPercent, t.maxInstallments, t.maxMonths), (true, 0.0, 100.0, 120, 120));
      // 3.7 installments at most: 3, never 4.
      expect(_terms({'enabled': true, 'maxInterestPercent': 12, 'maxInstallments': 3.7, 'maxMonths': 6.9}).maxInstallments, 3);
      expect(_terms({'enabled': true, 'maxInterestPercent': 12, 'maxInstallments': 3.7, 'maxMonths': 6.9}).maxMonths, 6);
    });

    test('what cannot be used turns the choice off: the rules read the limits as stored', () {
      for (final Map<String, dynamic> bad in [
        {'maxInterestPercent': -1},
        {'minInterestPercent': 13, 'maxInterestPercent': 12},
        {'minInterestPercent': 101, 'maxInterestPercent': 150},
        {'minInterestPercent': 'low', 'maxInterestPercent': 12},
        {'maxInterestPercent': 12, 'maxInstallments': 0},
        {'maxInterestPercent': 12, 'maxInstallments': 'many'},
        {'maxInterestPercent': 12, 'maxMonths': 0},
        {'maxInterestPercent': 12, 'minDaysBetween': 0},
        {'maxInterestPercent': 12, 'minDaysBetween': 91},
        {'maxInterestPercent': 12, 'minDaysBetween': 2.5},
        // No day would do: 45 days before the first installment, 1 month at most.
        {'maxInterestPercent': 12, 'minDaysBetween': 45, 'maxMonths': 1},
      ]) {
        expect(_terms({'enabled': true, ...bad}).enabled, isFalse, reason: '$bad');
      }
      // As many days as a month can have: a loan repaid in one go has a day.
      expect(_terms({'enabled': true, 'maxInterestPercent': 12, 'minDaysBetween': 31, 'maxMonths': 1}).enabled, isTrue);
    });

    test('the days between installments are read even when the choice is off: a loan requested with it keeps them', () {
      final t = _terms({'enabled': false, 'maxInterestPercent': 12, 'minDaysBetween': 14});
      expect((t.enabled, t.minDaysBetween), (false, 14));
      expect(BorrowerTerms.off.minDaysBetween, 7);
      expect(_terms({'enabled': true, 'maxInterestPercent': 12, 'minDaysBetween': 0}).minDaysBetween, 1, reason: 'never two installments on one day');
    });

    test('turned off later: the loans already requested keep their settings (their vote, agreement and guarantor\'s note)', () {
      final Map<String, dynamic> bare = {..._base, 'durationsMonths': <int>[], 'repaymentFrequencies': <String>[], 'borrowerTerms': {..._choice, 'enabled': false}};
      expect(LendingConfig.parse(bare), isNull, reason: 'no new request');
      final LendingConfig? underWay = LendingConfig.parse(bare, underWay: true);
      expect(underWay, isNotNull);
      expect(underWay!.interestMethod, 'flat');
      // An unusable limit turns the choice off: the same.
      final Map<String, dynamic> wrong = {...bare, 'borrowerTerms': {..._choice, 'minDaysBetween': 7.5}};
      expect(LendingConfig.parse(wrong, underWay: true), isNotNull);
      // Settings missing what every loan needs: none, even then.
      expect(LendingConfig.parse({...bare, 'currencies': <String>[]}, underWay: true), isNull);
    });

    test('on: a region without durations or frequencies still has its settings; off: it has none, as before', () {
      final Map<String, dynamic> bare = {..._base, 'durationsMonths': <int>[], 'repaymentFrequencies': <String>[]};
      expect(LendingConfig.parse(bare), isNull);
      expect(LendingConfig.parse({...bare, 'borrowerTerms': {'enabled': false, 'maxInterestPercent': 12}}), isNull);
      final LendingConfig? on = LendingConfig.parse({...bare, 'borrowerTerms': _choice});
      expect(on, isNotNull);
      expect(on!.borrowerTerms.enabled, isTrue);
      expect(on.durationsMonths, isEmpty);
      expect(on.repaymentFrequencies, isEmpty);
      final Map<String, dynamic> none = Map.of(_base)
        ..remove('durationsMonths')
        ..remove('repaymentFrequencies');
      expect(LendingConfig.parse({...none, 'borrowerTerms': _choice}), isNotNull);
      // Everything else is still asked of the settings.
      expect(LendingConfig.parse({...bare, 'borrowerTerms': _choice, 'currencies': <String>[]}), isNull);
      expect(LendingConfig.parse({...bare, 'borrowerTerms': _choice, 'interest': {'method': 'magic'}}), isNull);
    });

    test('"custom" is the frequency of such a loan, and no period of the app', () {
      expect(BorrowerTerms.frequency, 'custom');
      expect(Frequency.all, isNot(contains('custom')));
      // The region's frequencies never list it.
      expect(LendingConfig.parse({..._base, 'repaymentFrequencies': ['custom', 'monthly']})!.repaymentFrequencies, ['monthly']);
    });
  });

  group('the days of a request', () {
    test('calendar days on the phone, whatever the time', () {
      expect(LoanCalculator.dayOf(DateTime(2026, 12, 4, 23, 59)), DateTime(2026, 12, 4));
      expect(LoanCalculator.daysAfter(DateTime(2026, 12, 4, 23, 59), 28), DateTime(2027, 1, 1));
      expect(LoanCalculator.daysBetween(DateTime(2026, 12, 4, 23, 59), DateTime(2026, 12, 5, 0, 1)), 1);
      expect(LoanCalculator.daysBetween(DateTime(2026, 12, 4, 0, 1), DateTime(2026, 12, 4, 23, 59)), 0);
      expect(LoanCalculator.daysBetween(now, DateTime(2027, 3, 1, 23, 59, 59, 999)), 87);
      expect(LoanCalculator.daysBetween(DateTime(2027, 3, 1), now), -87);
      // A leap day counts.
      expect(LoanCalculator.daysBetween(DateTime(2028, 2, 1), DateTime(2028, 3, 1)), 29);
    });

    test('months later: the same day, kept in its month', () {
      expect(LoanCalculator.monthsAfter(DateTime(2026, 12, 4, 10, 30), 12), DateTime(2027, 12, 4));
      expect(LoanCalculator.monthsAfter(DateTime(2027, 1, 31), 1), DateTime(2027, 2, 28));
      expect(LoanCalculator.monthsAfter(DateTime(2028, 1, 31), 1), DateTime(2028, 2, 29));
      expect(LoanCalculator.monthsAfter(DateTime(2026, 11, 30), 3), DateTime(2027, 2, 28));
      expect(LoanCalculator.monthsAfter(DateTime(2026, 12, 4), 120), DateTime(2036, 12, 4));
    });

    test('durationMonths: the months to the last day, a month begun counting as one, at least 1', () {
      expect(LoanCalculator.monthsUntil(now, DateTime(2026, 12, 4)), 1, reason: 'never 0');
      expect(LoanCalculator.monthsUntil(now, DateTime(2026, 12, 11)), 1);
      expect(LoanCalculator.monthsUntil(now, DateTime(2027, 1, 4)), 1);
      expect(LoanCalculator.monthsUntil(now, DateTime(2027, 1, 5)), 2);
      expect(LoanCalculator.monthsUntil(now, DateTime(2027, 3, 1)), 3);
      expect(LoanCalculator.monthsUntil(now, DateTime(2027, 3, 4, 23, 59)), 3);
      expect(LoanCalculator.monthsUntil(now, DateTime(2027, 3, 5)), 4);
      expect(LoanCalculator.monthsUntil(now, DateTime(2027, 12, 4)), 12);
      // The end of a month.
      expect(LoanCalculator.monthsUntil(DateTime(2027, 1, 31), DateTime(2027, 2, 28)), 1);
      expect(LoanCalculator.monthsUntil(DateTime(2027, 1, 31), DateTime(2027, 3, 1)), 2);
    });

    test('the window of the last day: the installments apart, within the region\'s months', () {
      final BorrowerTerms t = _cfg().borrowerTerms;
      expect(t.earliestFinalDay(now, 1), DateTime(2026, 12, 11));
      expect(t.earliestFinalDay(now, 3), DateTime(2026, 12, 25));
      expect(t.latestFinalDay(now), DateTime(2027, 12, 4));
      expect(t.mostInstallments(now), 6, reason: 'the region\'s 6 fit');
      // 12 installments 14 days apart need 168 days: 3 months hold 6.
      final BorrowerTerms tight = _terms({'enabled': true, 'maxInterestPercent': 12, 'maxInstallments': 12, 'maxMonths': 3, 'minDaysBetween': 14});
      expect(tight.latestFinalDay(now), DateTime(2027, 3, 4));
      expect(tight.mostInstallments(now), 6);
      expect(tight.earliestFinalDay(now, 6).isAfter(tight.latestFinalDay(now)), isFalse);
      expect(tight.earliestFinalDay(now, 7).isAfter(tight.latestFinalDay(now)), isTrue);
      // One month, 31 days before the first installment, asked in February:
      // one installment always has its day.
      final BorrowerTerms month = _terms({'enabled': true, 'maxInterestPercent': 12, 'maxMonths': 1, 'minDaysBetween': 31});
      final DateTime february = DateTime(2027, 2, 1, 9);
      expect(month.earliestFinalDay(february, 1), DateTime(2027, 3, 4));
      expect(month.latestFinalDay(february), DateTime(2027, 3, 4));
      expect(month.mostInstallments(february), 1);
      expect(month.problem(BorrowerLoanTerms(interestPercent: 8, installmentCount: 1, finalDate: DateTime(2027, 3, 4)), february), isNull);
      // What the rules ask of it: 1 to maxMonths + 1.
      expect(LoanCalculator.monthsUntil(february, DateTime(2027, 3, 4)), 2);
    });

    test('never more than maxMonths x 31 - 1 days ahead: the rules\' bound, with room for a clock change or a phone clock ahead', () {
      // 1 Oct 00:30: a calendar month is 1 Nov, 31 days ahead; kept to 31 Oct.
      final BorrowerTerms month = _terms({'enabled': true, 'maxInterestPercent': 12, 'maxMonths': 1, 'minDaysBetween': 7});
      expect(month.latestFinalDay(DateTime(2026, 10, 1, 0, 30)), DateTime(2026, 10, 31));
      // A 30-day month is untouched.
      expect(month.latestFinalDay(DateTime(2026, 11, 1, 0, 30)), DateTime(2026, 12, 1));
      // Two 31-day months: 1 Jul to 1 Sep is 62 days; kept to 31 Aug.
      final BorrowerTerms two = _terms({'enabled': true, 'maxInterestPercent': 12, 'maxMonths': 2, 'minDaysBetween': 7});
      expect(two.latestFinalDay(DateTime(2027, 7, 1, 0, 30)), DateTime(2027, 8, 31));
      // Every day of two years, every maxMonths.
      for (int m = 1; m <= 12; m++) {
        final BorrowerTerms t = _terms({'enabled': true, 'maxInterestPercent': 12, 'maxMonths': m, 'minDaysBetween': 7});
        for (DateTime d = DateTime(2026, 1, 1, 0, 0, 30); d.year < 2028; d = LoanCalculator.daysAfter(d, 1).add(const Duration(seconds: 30))) {
          expect(LoanCalculator.daysBetween(d, t.latestFinalDay(d)), lessThanOrEqualTo(m * 31 - 1), reason: '$m months from $d');
        }
      }
    });

    test('finalRepaymentDate is the end of the chosen day on the phone', () {
      final terms = BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: DateTime(2027, 3, 1));
      expect(terms.finalRepaymentDate, DateTime(2027, 3, 1, 23, 59, 59, 999));
      expect(BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: DateTime(2027, 3, 1, 15, 45)).finalRepaymentDate, DateTime(2027, 3, 1, 23, 59, 59, 999));
    });
  });

  group('the calculator', () {
    // 100 000 XAF at 8 % a year, in 3 installments, the last on 1 March 2027:
    // 87 days from 4 December 2026.
    final DateTime last = DateTime(2027, 3, 1, 23, 59, 59, 999);

    LoanEstimate of(String method, {int principal = 100000, int count = 3, double rate = 8, DateTime? start, DateTime? finalDate, int minDays = 7, double fee = 0}) =>
        LoanCalculator.custom(
          principal: principal,
          count: count,
          start: start ?? now,
          finalDate: finalDate ?? last,
          minDaysBetween: minDays,
          method: method,
          annualPercent: rate,
          feePercent: fee,
        );

    test('the dates: evenly spaced in whole days, the last one the chosen day', () {
      final plan = LoanCalculator.customDates(start: now, finalDate: last, count: 3, minDaysBetween: 7);
      expect((plan.days, plan.movedLater), (87, false));
      expect(plan.dates, [DateTime(2027, 1, 2, 23, 59, 59, 999), DateTime(2027, 1, 31, 23, 59, 59, 999), last]);
      // 29, 58 and 87 days after the start.
      expect([for (final d in plan.dates) LoanCalculator.daysBetween(now, d)], [29, 58, 87]);
      // Days that do not divide: the rest goes to the last gaps, never past the day.
      final uneven = LoanCalculator.customDates(start: now, finalDate: DateTime(2026, 12, 14, 23, 59, 59, 999), count: 3, minDaysBetween: 1);
      expect([for (final d in uneven.dates) LoanCalculator.daysBetween(now, d)], [3, 6, 10]);
      expect(uneven.dates.last, DateTime(2026, 12, 14, 23, 59, 59, 999));
      expect(uneven.movedLater, isFalse);
    });

    test('one installment: the chosen day', () {
      final plan = LoanCalculator.customDates(start: now, finalDate: last, count: 1, minDaysBetween: 7);
      expect(plan.dates, [last]);
      expect((plan.days, plan.movedLater), (87, false));
    });

    test('too close: the region\'s days apart from the start, the last one later than chosen, never earlier', () {
      // 10 days for 3 installments at least 7 days apart: 21 days are needed.
      final DateTime chosen = DateTime(2026, 12, 14, 23, 59, 59, 999);
      final plan = LoanCalculator.customDates(start: now, finalDate: chosen, count: 3, minDaysBetween: 7);
      expect((plan.days, plan.movedLater), (21, true));
      expect(plan.dates, [DateTime(2026, 12, 11, 23, 59, 59, 999), DateTime(2026, 12, 18, 23, 59, 59, 999), DateTime(2026, 12, 25, 23, 59, 59, 999)]);
      expect(plan.dates.last.isAfter(chosen), isTrue);
      // Exactly enough days: nothing moves.
      final exact = LoanCalculator.customDates(start: now, finalDate: DateTime(2026, 12, 25, 23, 59, 59, 999), count: 3, minDaysBetween: 7);
      expect((exact.days, exact.movedLater, exact.dates.last), (21, false, DateTime(2026, 12, 25, 23, 59, 59, 999)));
      // A day already past (the funding took very long): from the start.
      final past = LoanCalculator.customDates(start: now, finalDate: DateTime(2026, 11, 1, 23, 59, 59, 999), count: 2, minDaysBetween: 7);
      expect((past.days, past.movedLater), (14, true));
      expect([for (final d in past.dates) LoanCalculator.daysBetween(now, d)], [7, 14]);
      // One installment, the day after: 7 days at least.
      final one = LoanCalculator.customDates(start: now, finalDate: DateTime(2026, 12, 5, 23, 59, 59, 999), count: 1, minDaysBetween: 7);
      expect((one.dates.single, one.movedLater), (DateTime(2026, 12, 11, 23, 59, 59, 999), true));
    });

    test('whatever the count and the days, the dates go forward, at least the region\'s days apart, and end on the chosen day or later', () {
      for (int count = 1; count <= 12; count++) {
        for (final int span in [0, 1, 6, 7, 13, 29, 87, 200, 365]) {
          for (final int gap in [1, 7, 30]) {
            final DateTime chosen = LoanCalculator.daysAfter(now, span).add(const Duration(hours: 23, minutes: 59));
            final plan = LoanCalculator.customDates(start: now, finalDate: chosen, count: count, minDaysBetween: gap);
            expect(plan.dates, hasLength(count));
            int before = 0;
            for (final d in plan.dates) {
              final int at = LoanCalculator.daysBetween(now, d);
              expect(at - before, greaterThanOrEqualTo(gap), reason: '$count installments, $span days, $gap apart');
              before = at;
            }
            expect(before, plan.days);
            expect(LoanCalculator.daysBetween(chosen, plan.dates.last), greaterThanOrEqualTo(0), reason: 'never earlier than chosen');
            expect(plan.movedLater, span < count * gap);
            if (!plan.movedLater) expect(plan.dates.last, chosen);
          }
        }
      }
    });

    test('flat (the worked example): interest on the principal over the real days, spread evenly', () {
      final e = of('flat');
      // 100 000 x 8 % x 87 / 365 = 1 906.85: 1 907.
      expect(e.totalInterest, 1907);
      expect([for (final i in e.installments) (i.number, i.principal, i.interest, i.total)], [(1, 33333, 635, 33968), (2, 33333, 635, 33968), (3, 33334, 637, 33971)]);
      expect([for (final i in e.installments) i.dueDate], [DateTime(2027, 1, 2, 23, 59, 59, 999), DateTime(2027, 1, 31, 23, 59, 59, 999), last]);
      expect((e.totalRepaid, e.installmentAmount, e.movedLater), (101907, 33968, false));
    });

    test('declining: equal installments, the interest of each on what is left', () {
      final e = of('declining');
      // A period of 29 days: 8 % x 29 / 365 = 0.6356 % on 100 000, then on 66 878, then on 33 545.
      expect([for (final i in e.installments) (i.number, i.principal, i.interest, i.total)], [(1, 33122, 636, 33758), (2, 33333, 425, 33758), (3, 33545, 213, 33758)]);
      expect((e.totalInterest, e.totalRepaid), (1274, 101274));
      expect(e.totalInterest, lessThan(of('flat').totalInterest), reason: 'less than flat: the rules bound both by flat');
      // A year in 12 installments at 12 %: what a monthly loan of the region costs.
      final year = of('declining', count: 12, rate: 12, finalDate: DateTime(2027, 12, 4, 23, 59, 59, 999));
      expect((year.installments.first.total, year.installments.last.total, year.totalInterest), (8885, 8884, 6619));
      expect(of('flat', count: 12, rate: 12, finalDate: DateTime(2027, 12, 4, 23, 59, 59, 999)).totalInterest, 12000);
    });

    test('in one go: the principal and its interest in one payment, the same with both methods', () {
      for (final method in ['flat', 'declining']) {
        final e = of(method, count: 1);
        expect(e.installments, hasLength(1), reason: method);
        expect((e.installments.single.principal, e.installments.single.interest, e.installments.single.total, e.installments.single.dueDate), (100000, 1907, 101907, last), reason: method);
      }
    });

    test('rounding: whole minor units, the last installment takes the rest', () {
      for (final method in ['flat', 'declining']) {
        for (final int principal in [1, 7, 999, 100000, 100001, 3333333]) {
          for (int count = 1; count <= 12; count++) {
            for (final double rate in [0, 0.5, 7.5, 12, 100]) {
              final e = of(method, principal: principal, count: count, rate: rate);
              expect(e.installments, hasLength(count));
              expect(e.installments.fold<int>(0, (s, i) => s + i.principal), principal, reason: '$method $principal in $count at $rate %');
              expect(e.installments.every((i) => i.principal >= 0 && i.interest >= 0), isTrue, reason: '$method $principal in $count at $rate %');
              expect(e.totalRepaid, principal + e.totalInterest);
              // Never more than flat interest over the days, + 1 an installment (the rules' bound).
              expect(e.totalInterest, lessThanOrEqualTo((principal * rate / 100 * 87 / 365).ceil() + count), reason: '$method $principal in $count at $rate %');
            }
          }
        }
      }
      final flat = of('flat', principal: 100001, count: 4, rate: 7.5, finalDate: DateTime(2027, 2, 3, 23, 59, 59, 999));
      // 61 days: 100 001 x 7.5 % x 61 / 365 = 1 253.44: 1 253, in 313 + 313 + 313 + 314.
      expect([for (final i in flat.installments) (i.principal, i.interest)], [(25000, 313), (25000, 313), (25000, 313), (25001, 314)]);
      final declining = of('declining', principal: 100001, count: 4, rate: 7.5, finalDate: DateTime(2027, 2, 3, 23, 59, 59, 999));
      expect([for (final i in declining.installments) (i.principal, i.interest)], [(24883, 313), (24961, 235), (25039, 157), (25118, 79)]);
    });

    test('no interest at 0 %; the admin\'s fee as before', () {
      for (final method in ['flat', 'declining']) {
        final e = of(method, rate: 0, fee: 2);
        expect([for (final i in e.installments) (i.principal, i.interest)], [(33333, 0), (33333, 0), (33334, 0)], reason: method);
        expect((e.totalInterest, e.fee), (0, 2000));
      }
      // A rate that is no number costs nothing rather than anything.
      expect(of('flat', rate: double.nan).totalInterest, 0);
      expect(of('flat', rate: -5).totalInterest, 0);
    });

    test('too close: the interest counts the days the schedule really takes', () {
      // 3 installments 7 days apart: 21 days, whatever day was chosen before that.
      final e = of('flat', finalDate: DateTime(2026, 12, 14, 23, 59, 59, 999));
      expect((e.movedLater, e.totalInterest), (true, 460)); // 100 000 x 8 % x 21 / 365 = 460.27
      expect([for (final i in e.installments) i.total], [33486, 33486, 33488]);
      expect(e.installments.last.dueDate, DateTime(2026, 12, 25, 23, 59, 59, 999));
      // The same loan with enough days: only the 10 it lasts.
      expect(of('flat', finalDate: DateTime(2026, 12, 14, 23, 59, 59, 999), minDays: 1).totalInterest, 219);
    });
  });

  group('what a request may ask (the checks)', () {
    final BorrowerTerms limits = _cfg().borrowerTerms;
    BorrowerLoanTerms terms({double rate = 8, int count = 3, DateTime? day}) => BorrowerLoanTerms(interestPercent: rate, installmentCount: count, finalDate: day ?? DateTime(2027, 3, 1));

    test('sent just after midnight: the earliest day the form allowed the evening before still passes (the rules allow a day)', () {
      final DateTime evening = DateTime(2026, 12, 4, 23, 59), night = DateTime(2026, 12, 5, 0, 1);
      final DateTime earliest = limits.earliestFinalDay(evening, 3);
      final BorrowerLoanTerms chosen = terms(day: earliest);
      expect(limits.problem(chosen, evening), isNull);
      expect(limits.problem(chosen, night), 'loan_date_too_early', reason: 'the form, a day later');
      expect(limits.problem(chosen, night, sending: true), isNull);
      // One more day early: refused, as by the rules.
      expect(limits.problem(terms(day: LoanCalculator.daysAfter(earliest, -1)), night, sending: true), 'loan_date_too_early');
    });

    test('within the limits: nothing to say', () {
      expect(limits.problem(terms(), now), isNull);
      expect(limits.problem(terms(rate: 5), now), isNull, reason: 'the lowest rate itself');
      expect(limits.problem(terms(rate: 12), now), isNull, reason: 'the highest rate itself');
      expect(limits.problem(terms(count: 1), now), isNull);
      expect(limits.problem(terms(count: 6), now), isNull);
    });

    test('the rate outside the region\'s', () {
      expect(limits.problem(terms(rate: 4.99), now), 'loan_rate_out_of_range');
      expect(limits.problem(terms(rate: 12.01), now), 'loan_rate_out_of_range');
      expect(limits.problem(terms(rate: -1), now), 'loan_rate_out_of_range');
      expect(limits.problem(terms(rate: double.nan), now), 'loan_rate_out_of_range');
      expect(limits.problem(terms(rate: double.infinity), now), 'loan_rate_out_of_range');
    });

    test('the number of installments outside 1 .. the region\'s', () {
      expect(limits.problem(terms(count: 0), now), 'loan_installments_out_of_range');
      expect(limits.problem(terms(count: -2), now), 'loan_installments_out_of_range');
      expect(limits.problem(terms(count: 7), now), 'loan_installments_out_of_range');
    });

    test('the last day outside its window', () {
      // 3 installments 7 days apart: 25 December at the earliest.
      expect(limits.problem(terms(day: DateTime(2026, 12, 24)), now), 'loan_date_too_early');
      expect(limits.problem(terms(day: DateTime(2026, 12, 25)), now), isNull);
      expect(limits.problem(terms(day: DateTime(2026, 12, 4)), now), 'loan_date_too_early', reason: 'today');
      expect(limits.problem(terms(day: DateTime(2026, 11, 1)), now), 'loan_date_too_early', reason: 'a day past');
      // One installment: a week from today.
      expect(limits.problem(terms(count: 1, day: DateTime(2026, 12, 10)), now), 'loan_date_too_early');
      expect(limits.problem(terms(count: 1, day: DateTime(2026, 12, 11)), now), isNull);
      // 12 months at most.
      expect(limits.problem(terms(day: DateTime(2027, 12, 4)), now), isNull);
      expect(limits.problem(terms(day: DateTime(2027, 12, 4, 23, 59)), now), isNull, reason: 'the whole day');
      expect(limits.problem(terms(day: DateTime(2027, 12, 5)), now), 'loan_date_too_late');
    });

    test('a region that does not let borrowers choose', () {
      expect(BorrowerTerms.off.problem(terms(), now), 'loan_terms_unavailable');
      expect(LendingConfig.parse(_base)!.borrowerTerms.problem(terms(), now), 'loan_terms_unavailable');
    });

    test('what the app accepts, the security rules accept (fLoanTermsOk)', () {
      const int day = 86400000;
      // Asked at any time of the day, for the earliest and the latest day of each count.
      for (final DateTime at in [DateTime(2026, 12, 4, 0, 0, 1), now, DateTime(2026, 12, 4, 23, 59, 58), DateTime(2027, 1, 31, 12), DateTime(2028, 2, 29, 8)]) {
        for (final Map<String, dynamic> raw in [
          _choice,
          {'enabled': true, 'maxInterestPercent': 12, 'maxInstallments': 12, 'maxMonths': 3, 'minDaysBetween': 14},
          {'enabled': true, 'maxInterestPercent': 12, 'maxMonths': 1, 'minDaysBetween': 31},
          {'enabled': true, 'maxInterestPercent': 12, 'maxMonths': 120, 'maxInstallments': 120, 'minDaysBetween': 30},
        ]) {
          final BorrowerTerms t = _terms(raw);
          for (int count = 1; count <= t.mostInstallments(at); count++) {
            for (final DateTime chosen in [t.earliestFinalDay(at, count), t.latestFinalDay(at)]) {
              final BorrowerLoanTerms asked = BorrowerLoanTerms(interestPercent: 8, installmentCount: count, finalDate: chosen);
              expect(t.problem(asked, at), isNull, reason: '$raw, $count on $chosen');
              final int ahead = asked.finalRepaymentDate.millisecondsSinceEpoch - at.millisecondsSinceEpoch;
              expect(ahead, lessThanOrEqualTo(t.maxMonths * 2678400000 + day), reason: '$raw, $count on $chosen, asked $at');
              expect(ahead, greaterThanOrEqualTo(count * t.minDaysBetween * day - day), reason: '$raw, $count on $chosen, asked $at');
              final int months = LoanCalculator.monthsUntil(at, chosen);
              expect(months, inInclusiveRange(1, t.maxMonths + 1), reason: '$raw, $count on $chosen, asked $at');
            }
          }
        }
      }
    });

    group('LoanChecks.apply', () {
      String? check({LendingConfig? config, BorrowerLoanTerms? own, int months = 0, String frequency = '', int amount = 50000, String? guarantor = 'g', bool guarantorRequired = false}) =>
          LoanChecks.apply(
            config: config ?? _cfg(),
            uid: 'me',
            memberIds: const [],
            amount: amount,
            currency: 'XAF',
            durationMonths: months,
            frequency: frequency,
            restricted: false,
            isPublic: true,
            guarantorRequired: guarantorRequired,
            guarantorUserId: guarantor,
            terms: own,
            now: now,
          );

      test('with the borrower\'s terms: the region\'s durations and frequencies are not asked', () {
        expect(check(own: terms()), isNull);
        // A region that lists none.
        final LendingConfig bare = _cfg(_choice, {'durationsMonths': <int>[], 'repaymentFrequencies': <String>[]});
        expect(check(config: bare, own: terms()), isNull);
      });

      test('outside the limits: refused with its reason', () {
        expect(check(own: terms(rate: 13)), 'loan_rate_out_of_range');
        expect(check(own: terms(rate: 4)), 'loan_rate_out_of_range');
        expect(check(own: terms(count: 0)), 'loan_installments_out_of_range');
        expect(check(own: terms(count: 7)), 'loan_installments_out_of_range');
        expect(check(own: terms(day: DateTime(2026, 12, 20))), 'loan_date_too_early');
        expect(check(own: terms(day: DateTime(2028, 1, 1))), 'loan_date_too_late');
        expect(check(config: LendingConfig.parse(_base)!, own: terms()), 'loan_terms_unavailable');
      });

      test('the other checks still apply', () {
        expect(check(own: terms(), amount: 0), 'amount_out_of_range');
        expect(check(own: terms(), guarantor: null, guarantorRequired: true), 'guarantor_required');
        expect(check(own: terms(), guarantor: 'me'), 'invite_self');
        expect(
          LoanChecks.apply(config: _cfg(), uid: 'me', memberIds: const [], amount: 50000, currency: 'EUR', restricted: false, isPublic: true, terms: terms(), now: now),
          'state_changed',
          reason: 'a currency the region does not lend in',
        );
        expect(
          LoanChecks.apply(config: _cfg(), uid: 'me', memberIds: const ['me'], amount: 50000, currency: 'XAF', restricted: false, terms: terms(), now: now),
          'loan_no_voters',
        );
        expect(
          LoanChecks.apply(config: _cfg(), uid: 'me', memberIds: const [], amount: 50000, currency: 'XAF', restricted: true, isPublic: true, terms: terms(), now: now),
          'finance_restricted',
        );
      });

      test('without them: one of the region\'s durations and frequencies, as before', () {
        expect(check(months: 6, frequency: 'monthly'), isNull);
        expect(check(months: 5, frequency: 'monthly'), 'state_changed');
        expect(check(months: 6, frequency: 'weekly'), 'state_changed');
        expect(check(months: 6, frequency: 'custom'), 'state_changed', reason: 'never asked without the terms');
        expect(check(), 'state_changed', reason: 'neither');
        expect(check(config: LendingConfig.parse(_base)!, months: 6, frequency: 'monthly'), isNull);
      });
    });

    test('each refusal has its words', () {
      for (final reason in ['loan_terms_unavailable', 'loan_rate_out_of_range', 'loan_installments_out_of_range', 'loan_date_too_early', 'loan_date_too_late']) {
        expect(LoanErrors.message(reason), isNotNull, reason: reason);
      }
    });
  });

  group('the request (LoanPlans.apply)', () {
    Map<String, dynamic> request({BorrowerLoanTerms? own, int months = 0, String frequency = '', double interest = 0}) => LoanPlans.apply(
          loanId: 'l1',
          uid: 'me',
          groupId: '',
          groupName: 'Loan Centre',
          memberIds: const [],
          amount: 100000,
          currency: 'XAF',
          purpose: 'business',
          durationMonths: months,
          repaymentFrequency: frequency,
          description: '',
          visibility: 'public',
          interestPercent: interest,
          terms: own,
          now: now,
        ).single.data;

    test('with the borrower\'s terms: the fields the spec names', () {
      final d = request(own: BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: DateTime(2027, 3, 1)));
      expect(d['termsChosenByBorrower'], true);
      expect(d['installmentCount'], 3);
      expect(d['installmentCount'], isA<int>());
      expect(d['finalRepaymentDate'], Timestamp.fromDate(DateTime(2027, 3, 1, 23, 59, 59, 999)));
      expect(d['interestPercent'], 8.0);
      expect(d['repaymentFrequency'], 'custom');
      // 4 December to 1 March: 2 months and 25 days, rounded up.
      expect(d['durationMonths'], 3);
      expect(d['durationMonths'], isA<int>());
      expect(d.keys.toSet().difference(_requestKeys), isEmpty, reason: 'only what the rules let a request have');
      expect((d['status'], d['amount'], d['fundedAmount']), ('submitted', 100000, 0));
      expect(d['votes'], {'yes': 0, 'no': 0});
    });

    test('the borrower\'s rate is the request\'s, whatever else is passed; the months are at least 1', () {
      final d = request(own: BorrowerLoanTerms(interestPercent: 7.5, installmentCount: 1, finalDate: DateTime(2026, 12, 11)), months: 12, frequency: 'monthly', interest: 20);
      expect((d['interestPercent'], d['installmentCount'], d['durationMonths'], d['repaymentFrequency']), (7.5, 1, 1, 'custom'));
      expect(request(own: BorrowerLoanTerms(interestPercent: 0, installmentCount: 2, finalDate: DateTime(2027, 12, 4)))['durationMonths'], 12);
      expect(request(own: BorrowerLoanTerms(interestPercent: 0, installmentCount: 2, finalDate: DateTime(2027, 12, 4)))['interestPercent'], 0.0);
    });

    test('any other request: none of the three fields, as before', () {
      final d = request(months: 6, frequency: 'monthly');
      expect(d.containsKey('termsChosenByBorrower'), isFalse);
      expect(d.containsKey('installmentCount'), isFalse);
      expect(d.containsKey('finalRepaymentDate'), isFalse);
      expect((d['durationMonths'], d['repaymentFrequency'], d['interestPercent']), (6, 'monthly', 0.0));
    });
  });

  group('the loan and its anonymous copy', () {
    final DateTime chosen = DateTime(2027, 3, 1);

    test('a loan reads the three fields; any other loan has none', () {
      final Loan own = Loan.fromMap(_ownLoan(finalDay: chosen), _d);
      expect((own.termsChosenByBorrower, own.installmentCount, own.borrowerInstallments, own.finalRepaymentDate), (true, 3, 3, _endOf(chosen)));
      expect((own.interestPercent, own.frequency, own.durationMonths), (8.0, 'custom', 3));
      final Loan other = Loan.fromMap({'id': 'l2', 'borrowerId': 'b', 'currency': 'XAF', 'amount': 1000, 'durationMonths': 6, 'repaymentFrequency': 'monthly'}, _d);
      expect((other.termsChosenByBorrower, other.installmentCount, other.finalRepaymentDate), (false, 0, null));
      // Only true is the borrower's choice.
      expect(Loan.fromMap({..._ownLoan(finalDay: chosen), 'termsChosenByBorrower': 'true'}, _d).termsChosenByBorrower, isFalse);
      expect(Loan.fromMap({..._ownLoan(finalDay: chosen), 'installmentCount': 0}, _d).borrowerInstallments, 1, reason: 'at least 1, whatever is stored');
    });

    test('its interest is the rate the borrower proposed, never the region\'s (12 %), 0 included', () {
      expect(Loan.fromMap(_ownLoan(finalDay: chosen), _d).annualInterest(_cfg()), 8.0);
      expect(Loan.fromMap(_ownLoan(finalDay: chosen, rate: 0), _d).annualInterest(_cfg()), 0.0);
      expect(Loan.fromMap(_ownLoan(finalDay: chosen), _d).annualInterest(null), 8.0, reason: 'known without the region\'s settings');
      // Any other loan: the region's, as before.
      final Map<String, dynamic> other = Map.of(_ownLoan(finalDay: chosen))
        ..remove('termsChosenByBorrower')
        ..remove('installmentCount')
        ..remove('finalRepaymentDate')
        ..['repaymentFrequency'] = 'monthly';
      expect(Loan.fromMap(other, _d).annualInterest(_cfg()), 12.0);
    });

    test('the copy carries them, so voters and lenders see them', () {
      final Map<String, dynamic> copy = LoanPlans.offerCopy(Loan.fromMap(_ownLoan(finalDay: chosen), _d));
      expect((copy['termsChosenByBorrower'], copy['installmentCount'], copy['finalRepaymentDate']), (true, 3, Timestamp.fromDate(_endOf(chosen))));
      expect((copy['interestPercent'], copy['repaymentFrequency'], copy['durationMonths']), (8.0, 'custom', 3));
      expect(copy.keys.toSet().difference(_offerKeys), isEmpty, reason: 'only what the rules let a copy have');
      expect(copy.containsKey('borrowerId'), isFalse);
      final LoanOffer offer = LoanOffer.fromMap(copy, _d);
      expect((offer.termsChosenByBorrower, offer.installmentCount, offer.borrowerInstallments, offer.finalRepaymentDate), (true, 3, 3, _endOf(chosen)));
      expect(offer.annualInterest(_cfg()), 8.0);
      // A rate of 0 the borrower proposed is the offer's own, not the region's.
      expect(LoanOffer.fromMap({...copy, 'interestPercent': 0}, _d).annualInterest(_cfg()), 0.0);
    });

    test('any other loan\'s copy has none of them, as before', () {
      final Map<String, dynamic> other = Map.of(_ownLoan(finalDay: chosen))
        ..remove('termsChosenByBorrower')
        ..remove('installmentCount')
        ..remove('finalRepaymentDate')
        ..['repaymentFrequency'] = 'monthly';
      final Map<String, dynamic> copy = LoanPlans.offerCopy(Loan.fromMap(other, _d));
      expect(copy.containsKey('termsChosenByBorrower'), isFalse);
      expect(copy.containsKey('installmentCount'), isFalse);
      expect(copy.containsKey('finalRepaymentDate'), isFalse);
      final LoanOffer offer = LoanOffer.fromMap(copy, _d);
      expect((offer.termsChosenByBorrower, offer.installmentCount, offer.finalRepaymentDate), (false, 0, null));
    });
  });

  group('the agreement (the last funder)', () {
    final DateTime chosen = DateTime(2027, 3, 1);
    Loan own({int count = 3, num rate = 8, DateTime? day}) => Loan.fromMap(_ownLoan(finalDay: day ?? chosen, count: count, rate: rate), _d);

    test('a loan with the borrower\'s terms: their rate, the region\'s method, its installments from now to its last day', () {
      final Map<String, dynamic> a = LoanPlans.agreement(own(), _cfg(), now);
      expect(a['annualInterestPercent'], 8.0, reason: 'the loan\'s, not the region\'s 12 %');
      expect(a['interestMethod'], 'flat');
      expect(a['repaymentFrequency'], 'custom');
      expect(a['durationMonths'], 3);
      expect((a['principal'], a['currency'], a['version'], a['loanId'], a['borrowerId'], a['acceptedAt']), (100000, 'XAF', 1, 'l1', 'b', null));
      // The worked example: 87 days at 8 %.
      expect(a['installments'], [
        {'number': 1, 'amount': 33968, 'principal': 33333, 'interest': 635},
        {'number': 2, 'amount': 33968, 'principal': 33333, 'interest': 635},
        {'number': 3, 'amount': 33971, 'principal': 33334, 'interest': 637},
      ]);
      expect(a['totalRepayable'], 101907);
      expect(a.keys.toSet().difference(_agreementKeys), isEmpty, reason: 'only what the rules let an agreement have');
      expect(a['totalRepayable'], lessThanOrEqualTo(_rulesMost(principal: 100000, rate: 8, now: now, finalDate: _endOf(chosen), count: 3, minDays: 7)));
    });

    test('the region\'s method: declining too', () {
      final Map<String, dynamic> a = LoanPlans.agreement(own(), _cfg(_choice, {'interest': {'method': 'declining', 'annualPercent': 12}}), now);
      expect((a['interestMethod'], a['annualInterestPercent'], a['totalRepayable']), ('declining', 8.0, 101274));
      expect([for (final i in a['installments'] as List) (i as Map)['amount']], [33758, 33758, 33758]);
    });

    test('in one go; and at 0 %', () {
      final Map<String, dynamic> one = LoanPlans.agreement(own(count: 1), _cfg(), now);
      expect(one['installments'], [
        {'number': 1, 'amount': 101907, 'principal': 100000, 'interest': 1907},
      ]);
      final Map<String, dynamic> free = LoanPlans.agreement(own(rate: 0), _cfg(), now);
      expect((free['annualInterestPercent'], free['totalRepayable']), (0.0, 100000));
    });

    test('the funding ended late: the days the schedule will really take, with the region\'s days now', () {
      // The last day in 10 days, 3 installments: 21 days at 7 days apart.
      final Loan l = own(day: DateTime(2026, 12, 14));
      final Map<String, dynamic> a = LoanPlans.agreement(l, _cfg(), now);
      expect(a['totalRepayable'], 100460);
      expect(a['totalRepayable'], lessThanOrEqualTo(_rulesMost(principal: 100000, rate: 8, now: now, finalDate: _endOf(DateTime(2026, 12, 14)), count: 3, minDays: 7)));
      // The region now asks 14 days: 42 days.
      final LendingConfig wider = _cfg({..._choice, 'minDaysBetween': 14});
      final Map<String, dynamic> b = LoanPlans.agreement(l, wider, now);
      expect(b['totalRepayable'], 100000 + (100000 * 8 / 100 * 42 / 365).round());
      expect(b['totalRepayable'], lessThanOrEqualTo(_rulesMost(principal: 100000, rate: 8, now: now, finalDate: _endOf(DateTime(2026, 12, 14)), count: 3, minDays: 14)));
      // The region turned the choice off since: the loan keeps its terms.
      final Map<String, dynamic> c = LoanPlans.agreement(l, _cfg({..._choice, 'enabled': false}), now);
      expect((c['annualInterestPercent'], c['repaymentFrequency'], c['totalRepayable']), (8.0, 'custom', 100460));
    });

    test('whatever the terms, the total stays within what the rules allow', () {
      for (final method in ['flat', 'declining']) {
        final LendingConfig cfg = _cfg(_choice, {'interest': {'method': method, 'annualPercent': 12}});
        for (int count = 1; count <= 6; count++) {
          for (final num rate in [0, 5, 7.5, 12]) {
            for (final int ahead in [0, 3, 21, 87, 365]) {
              final DateTime day = LoanCalculator.daysAfter(now, ahead);
              final Map<String, dynamic> a = LoanPlans.agreement(own(count: count, rate: rate, day: day), cfg, now);
              expect((a['installments'] as List), hasLength(count));
              expect(a['totalRepayable'], greaterThanOrEqualTo(100000));
              expect(a['totalRepayable'], lessThanOrEqualTo(_rulesMost(principal: 100000, rate: rate, now: now, finalDate: _endOf(day), count: count, minDays: 7)),
                  reason: '$method, $count installments at $rate %, $ahead days');
            }
          }
        }
      }
    });

    test('any other loan: the region\'s rate and its periods, as before', () {
      final Map<String, dynamic> other = Map.of(_ownLoan(finalDay: chosen))
        ..remove('termsChosenByBorrower')
        ..remove('installmentCount')
        ..remove('finalRepaymentDate')
        ..['repaymentFrequency'] = 'monthly';
      final Map<String, dynamic> a = LoanPlans.agreement(Loan.fromMap(other, _d), _cfg(), now);
      expect((a['annualInterestPercent'], a['repaymentFrequency'], a['durationMonths']), (12.0, 'monthly', 3));
      // 12 % a year over 3 months, flat: 3 000.
      expect(a['totalRepayable'], 103000);
      expect((a['installments'] as List), hasLength(3));
    });
  });

  group('the schedule (the pay-out)', () {
    final DateTime chosen = DateTime(2027, 3, 1);
    final Loan loan = Loan.fromMap(_ownLoan(finalDay: chosen, status: 'agreement_pending', extra: {'fundedAmount': 100000}), _d);
    final Map<String, dynamic> agreement = LoanPlans.agreement(loan, _cfg(), now);
    List<DateTime> dues(List<Map<String, dynamic>> s) => [for (final i in s) (i['dueDate'] as Timestamp).toDate()];

    test('paid out the same day: the installments of the agreement, evenly to the day the borrower chose', () {
      final s = LoanPlans.schedule(agreement, loan.frequency, now, loan: loan);
      expect(dues(s), [DateTime(2027, 1, 2, 23, 59, 59, 999), DateTime(2027, 1, 31, 23, 59, 59, 999), DateTime(2027, 3, 1, 23, 59, 59, 999)]);
      expect(s.last['dueDate'], Timestamp.fromDate(loan.finalRepaymentDate!), reason: 'finalRepaymentDate itself');
      expect([for (final i in s) (i['number'], i['amount'], i['principal'], i['interest'])], [(1, 33968, 33333, 635), (2, 33968, 33333, 635), (3, 33971, 33334, 637)]);
      // The same shape as any other loan's installment.
      for (final i in s) {
        expect(i.keys.toSet(), _installmentKeys);
        expect((i['penalty'], i['paidAmount'], i['status'], i['amountDue']), (0, 0, 'upcoming', i['amount']));
      }
    });

    test('paid out later: the dates from the pay-out, the last one still the chosen day; the amounts stay the agreement\'s', () {
      // Accepted on 20 January: 40 days left, 13 and 26 days after the pay-out, then 1 March.
      final s = LoanPlans.schedule(agreement, loan.frequency, DateTime(2027, 1, 20, 9), loan: loan);
      expect(dues(s), [DateTime(2027, 2, 2, 23, 59, 59, 999), DateTime(2027, 2, 15, 23, 59, 59, 999), DateTime(2027, 3, 1, 23, 59, 59, 999)]);
      expect([for (final i in s) i['amount']], [33968, 33968, 33971]);
    });

    test('paid out too late for the region\'s days: that far apart from the pay-out, the last one later than chosen', () {
      // Accepted on 20 February: 9 days left for 3 installments 7 days apart.
      final s = LoanPlans.schedule(agreement, loan.frequency, DateTime(2027, 2, 20, 9), loan: loan);
      expect(dues(s), [DateTime(2027, 2, 27, 23, 59, 59, 999), DateTime(2027, 3, 6, 23, 59, 59, 999), DateTime(2027, 3, 13, 23, 59, 59, 999)]);
      expect(dues(s).last.isAfter(loan.finalRepaymentDate!), isTrue);
      expect([for (final i in s) i['amount']], [33968, 33968, 33971]);
      // The region's days as they are at the pay-out: 10.
      final wider = LoanPlans.schedule(agreement, loan.frequency, DateTime(2027, 2, 20, 9), loan: loan, minDaysBetween: 10);
      expect(dues(wider), [DateTime(2027, 3, 2, 23, 59, 59, 999), DateTime(2027, 3, 12, 23, 59, 59, 999), DateTime(2027, 3, 22, 23, 59, 59, 999)]);
      // Accepted after the chosen day itself.
      final past = LoanPlans.schedule(agreement, loan.frequency, DateTime(2027, 3, 10, 9), loan: loan);
      expect(dues(past), [DateTime(2027, 3, 17, 23, 59, 59, 999), DateTime(2027, 3, 24, 23, 59, 59, 999), DateTime(2027, 3, 31, 23, 59, 59, 999)]);
    });

    test('never a month apart because "custom" is no frequency', () {
      final s = LoanPlans.schedule(agreement, 'custom', now, loan: loan);
      // What a monthly loan would have: 4 January, 4 February, 4 March.
      expect(dues(s), isNot(contains(DateTime(2027, 1, 4, 10, 30))));
      expect(dues(s).last, DateTime(2027, 3, 1, 23, 59, 59, 999));
    });

    test('an agreement that lists no installment: worked out from the loan\'s own terms', () {
      final Map<String, dynamic> bare = Map.of(agreement)..remove('installments');
      final s = LoanPlans.schedule(bare, loan.frequency, now, loan: loan);
      expect([for (final i in s) i['amount']], [33968, 33968, 33971]);
      expect(dues(s).last, DateTime(2027, 3, 1, 23, 59, 59, 999));
    });

    test('the pay-out writes it with the loan\'s number of installments, and what is owed', () {
      final posting = LoanPlans.accept(loan: loan, agreement: agreement, uid: 'b', walletId: 'wallet_b_XAF', walletExists: true, now: DateTime(2027, 2, 20, 9), minDaysBetween: 7);
      final FinanceWrite schedule = posting.writes.singleWhere((w) => w.path == 'loan_schedules/l1');
      expect(schedule.data.keys.toSet(), {'loanId', 'borrowerId', 'currency', 'installments', 'createdAt', 'updatedAt'});
      final installments = (schedule.data['installments'] as List).cast<Map<String, dynamic>>();
      expect(installments, hasLength(loan.installmentCount));
      expect(dues(installments).last, DateTime(2027, 3, 13, 23, 59, 59, 999));
      final FinanceWrite update = posting.writes.singleWhere((w) => w.path == 'loan_applications/l1');
      expect((update.data['status'], update.data['outstandingAmount']), ('active', 101907));
    });

    test('any other loan: one period after the pay-out, as before', () {
      final Map<String, dynamic> raw = Map.of(_ownLoan(finalDay: chosen))
        ..remove('termsChosenByBorrower')
        ..remove('installmentCount')
        ..remove('finalRepaymentDate')
        ..['repaymentFrequency'] = 'monthly';
      final Loan other = Loan.fromMap(raw, _d);
      final Map<String, dynamic> a = LoanPlans.agreement(other, _cfg(), now);
      final List<DateTime> plain = dues(LoanPlans.schedule(a, 'monthly', now));
      expect(plain, [DateTime(2027, 1, 4, 10, 30), DateTime(2027, 2, 4, 10, 30), DateTime(2027, 3, 4, 10, 30)]);
      expect(dues(LoanPlans.schedule(a, 'monthly', now, loan: other, minDaysBetween: 30)), plain, reason: 'the region\'s days are for the borrower\'s terms only');
    });
  });

  group('against a database', () {
    late FakeFirebaseFirestore real;
    late _Db db;

    Future<Map<String, dynamic>?> read(String path) async {
      await pumpEventQueue();
      return (await real.doc(path).get()).data();
    }

    /// The signed-in user of the next steps.
    void signIn(String uid) {
      FinanceRegion.uidSource = () => uid;
      TransactionGuard.uid = () => uid;
      FinanceService.debugUid = uid;
      FinanceLendingService.debugUid = uid;
      Constant.userModel = UserModel(id: uid, regionIds: [_region]);
    }

    Future<void> settings(Map<String, dynamic> terms, [Map<String, dynamic> extra = const {}]) =>
        real.doc('finance_settings/${_region}_lending').set({..._settings(terms, extra), 'regionId': _region, 'module': 'lending'});

    /// A running tontine of [type] with the borrower and two other members.
    Future<void> tontine(String id, String type) => real.doc('tontines/$id').set({
          'id': id,
          'name': 'Entre associations',
          'type': type,
          if (type == 'association') 'sponsorId': 'sponsor_1',
          'currency': 'XAF',
          'status': 'active',
          'adminIds': ['a'],
          'memberIds': ['b', 'x', 'y'],
          'regionId': _region,
        });

    // Whatever the day the tests run on.
    final DateTime today = LoanCalculator.dayOf(DateTime.now());
    DateTime inDays(int days) => LoanCalculator.daysAfter(today, days);

    Future<void> apply(
      String loanId, {
      BorrowerLoanTerms? terms,
      LendingConfig? config,
      String groupId = 't1',
      String? guarantorUserId,
      int months = 0,
      String frequency = '',
    }) =>
        FinanceLendingService.apply(
          loanId: loanId,
          config: config ?? _cfg(),
          amount: 100000,
          currency: 'XAF',
          purpose: 'business',
          durationMonths: months,
          repaymentFrequency: frequency,
          groupId: groupId,
          description: '',
          guarantorUserId: guarantorUserId,
          terms: terms,
        );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      real = FakeFirebaseFirestore();
      db = _Db(real);
      FireStoreUtils.fireStore = real;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      FinanceService.debugDb = db;
      FinanceLendingService.debugDb = db;
      FinanceLendingService.debugPushed = (type, to, values) {};
      for (final u in ['b', 'g', 'x', 'y']) {
        await real.doc('users/$u').set({'id': u, 'firstName': u, 'lastName': 'Test', 'regionIds': [_region]});
        await real.doc('financial_accounts/wallet_${u}_XAF').set({'id': 'wallet_${u}_XAF', 'userId': u, 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 200000});
      }
      await real.doc('financial_accounts/platform_XAF').set({'id': 'platform_XAF', 'kind': 'platform', 'currency': 'XAF', 'status': 'active', 'balance': 0});
      signIn('b');
      await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await real.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose(_region);
      await settings(_choice);
      await tontine('t1', 'association');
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

    group('requesting', () {
      test('the request is written with the borrower\'s terms, and its copy carries them', () async {
        final DateTime chosen = inDays(90);
        await apply('loan1', terms: BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: chosen));
        final loan = (await read('loan_applications/loan1'))!;
        expect((loan['status'], loan['borrowerId'], loan['groupId'], loan['amount'], loan['regionId']), ('submitted', 'b', 't1', 100000, _region));
        expect(loan['termsChosenByBorrower'], true);
        expect(loan['installmentCount'], 3);
        expect(loan['finalRepaymentDate'], Timestamp.fromDate(_endOf(chosen)));
        expect(loan['interestPercent'], 8.0);
        expect(loan['repaymentFrequency'], 'custom');
        expect(loan['durationMonths'], LoanCalculator.monthsUntil(today, chosen));
        expect(loan['durationMonths'], inInclusiveRange(3, 4));
        expect(loan.keys.toSet().difference(_requestKeys), isEmpty);
        // The anonymous copy: what voters and lenders read.
        final copy = (await read('loan_offers/loan1'))!;
        expect((copy['termsChosenByBorrower'], copy['installmentCount'], copy['finalRepaymentDate'], copy['interestPercent']), (true, 3, loan['finalRepaymentDate'], 8.0));
        expect(copy.containsKey('borrowerId'), isFalse);
        expect(copy.keys.toSet().difference(_offerKeys), isEmpty);
      });

      test('a region that lists no duration and no frequency: the request is sent all the same', () async {
        const Map<String, dynamic> bare = {'durationsMonths': <int>[], 'repaymentFrequencies': <String>[]};
        await settings(_choice, bare);
        await apply('loan1', config: _cfg(_choice, bare), terms: BorrowerLoanTerms(interestPercent: 5, installmentCount: 1, finalDate: inDays(7)));
        final loan = (await read('loan_applications/loan1'))!;
        expect((loan['termsChosenByBorrower'], loan['installmentCount'], loan['interestPercent'], loan['durationMonths'], loan['repaymentFrequency']), (true, 1, 5.0, 1, 'custom'));
      });

      test('outside the limits: refused with its reason, and nothing is written', () async {
        for (final (BorrowerLoanTerms terms, String reason) in [
          (BorrowerLoanTerms(interestPercent: 13, installmentCount: 3, finalDate: inDays(90)), 'loan_rate_out_of_range'),
          (BorrowerLoanTerms(interestPercent: 4.5, installmentCount: 3, finalDate: inDays(90)), 'loan_rate_out_of_range'),
          (BorrowerLoanTerms(interestPercent: 8, installmentCount: 0, finalDate: inDays(90)), 'loan_installments_out_of_range'),
          (BorrowerLoanTerms(interestPercent: 8, installmentCount: 7, finalDate: inDays(90)), 'loan_installments_out_of_range'),
          // 3 x 7 days: day 21, and a day of grace for a request sent just
          // after midnight (as the rules allow): day 19 is too early.
          (BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: inDays(19)), 'loan_date_too_early'),
          (BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: today), 'loan_date_too_early'),
          (BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: inDays(400)), 'loan_date_too_late'),
        ]) {
          await expectLater(apply('loan1', terms: terms), _reason(reason));
          expect(await read('loan_applications/loan1'), isNull, reason: reason);
          expect(await read('loan_offers/loan1'), isNull, reason: reason);
        }
        // The earliest and the latest day themselves are fine.
        await apply('early', terms: BorrowerLoanTerms(interestPercent: 8, installmentCount: 3, finalDate: inDays(21)));
        expect((await read('loan_applications/early'))!['installmentCount'], 3);
        await apply('late', terms: BorrowerLoanTerms(interestPercent: 12, installmentCount: 6, finalDate: LoanCalculator.monthsAfter(today, 12)));
        expect((await read('loan_applications/late'))!['durationMonths'], 12);
      });

      test('the borrower\'s terms turned on, durations removed, while an older form is open: refused with a reason', () async {
        final LendingConfig opened = _cfg({..._choice, 'enabled': false});
        await settings(_choice, {'durationsMonths': <int>[], 'repaymentFrequencies': <String>[]});
        await expectLater(apply('loan1', config: opened, months: 3, frequency: 'monthly'), _reason('state_changed'));
        expect(await read('loan_applications/loan1'), isNull);
      });

      test('the admin changed the limits since the form was opened: the borrower hears which one', () async {
        final LendingConfig opened = _cfg();
        final terms = BorrowerLoanTerms(interestPercent: 11, installmentCount: 5, finalDate: inDays(200));
        // A lower highest rate.
        await settings({..._choice, 'maxInterestPercent': 10});
        await expectLater(apply('loan1', config: opened, terms: terms), _reason('loan_rate_out_of_range'));
        // Fewer installments.
        await settings({..._choice, 'maxInstallments': 4});
        await expectLater(apply('loan1', config: opened, terms: terms), _reason('loan_installments_out_of_range'));
        // Fewer months.
        await settings({..._choice, 'maxMonths': 3});
        await expectLater(apply('loan1', config: opened, terms: terms), _reason('loan_date_too_late'));
        // More days between installments.
        await settings({..._choice, 'minDaysBetween': 60});
        await expectLater(apply('loan1', config: opened, terms: terms), _reason('loan_date_too_early'));
        // The choice turned off.
        await settings({..._choice, 'enabled': false});
        await expectLater(apply('loan1', config: opened, terms: terms), _reason('loan_terms_unavailable'));
        expect(await read('loan_applications/loan1'), isNull);
        // Back as it was: sent.
        await settings(_choice);
        await apply('loan1', config: opened, terms: terms);
        expect((await read('loan_applications/loan1'))!['interestPercent'], 11.0);
      });

      test('an Association tontine asks for no guarantor; a Group tontine still does (client point 41)', () async {
        final terms = BorrowerLoanTerms(interestPercent: 8, installmentCount: 2, finalDate: inDays(60));
        await apply('loan1', terms: terms);
        final loan = (await read('loan_applications/loan1'))!;
        expect((loan['status'], loan.containsKey('guarantor')), ('submitted', false));
        await tontine('t2', 'group');
        await expectLater(apply('loan2', groupId: 't2', terms: terms), _reason('guarantor_required'));
        expect(await read('loan_applications/loan2'), isNull);
        await apply('loan2', groupId: 't2', terms: terms, guarantorUserId: 'g');
        final guaranteed = (await read('loan_applications/loan2'))!;
        expect((guaranteed['status'], (guaranteed['guarantor'] as Map)['userId'], guaranteed['installmentCount']), ('guarantor_pending', 'g', 2));
      });

      test('any other request: nothing of this is written, as before', () async {
        await settings({..._choice, 'enabled': false});
        await apply('loan1', config: LendingConfig.parse(_base)!, months: 6, frequency: 'monthly');
        final loan = (await read('loan_applications/loan1'))!;
        expect((loan['durationMonths'], loan['repaymentFrequency'], loan['interestPercent']), (6, 'monthly', 0.0));
        expect(loan.containsKey('termsChosenByBorrower'), isFalse);
        expect(loan.containsKey('installmentCount'), isFalse);
        expect(loan.containsKey('finalRepaymentDate'), isFalse);
        final copy = (await read('loan_offers/loan1'))!;
        expect(copy.containsKey('termsChosenByBorrower'), isFalse);
        expect(copy.containsKey('installmentCount'), isFalse);
        expect(copy.containsKey('finalRepaymentDate'), isFalse);
      });
    });

    group('funded, then paid out', () {
      /// The request of b as the admin published it, with its copy.
      Future<void> publish(Map<String, dynamic> loan) async {
        await real.doc('loan_applications/l1').set(loan);
        await real.doc('loan_offers/l1').set({
          'loanId': 'l1', 'visibility': 'public', 'groupId': '', 'status': 'funding', 'amount': 100000, 'currency': 'XAF', 'fundedAmount': 0, 'purpose': 'business', //
          'durationMonths': loan['durationMonths'], 'repaymentFrequency': loan['repaymentFrequency'], 'interestPercent': loan['interestPercent'],
          if (loan['termsChosenByBorrower'] == true) ...{
            'termsChosenByBorrower': true,
            'installmentCount': loan['installmentCount'],
            'finalRepaymentDate': loan['finalRepaymentDate'],
          },
          'regionId': _region,
        });
      }

      /// x lends 40 000, then y the 60 000 left: y issues the agreement.
      Future<Map<String, dynamic>> fund() async {
        signIn('x');
        await FinanceLendingService.fund('l1', 40000, const FinanceFunding.wallet(), 'k1', currency: 'XAF', regionId: _region);
        expect(await read('loan_agreements/l1'), isNull, reason: 'not before the last funder');
        signIn('y');
        await FinanceLendingService.fund('l1', 60000, const FinanceFunding.wallet(), 'k2', currency: 'XAF', regionId: _region);
        expect((await read('loan_applications/l1'))!['status'], 'agreement_pending');
        return (await read('loan_agreements/l1'))!;
      }

      Future<List<Map<String, dynamic>>> accept() async {
        signIn('b');
        await FinanceLendingService.acceptAgreement('l1', 1);
        return ((await read('loan_schedules/l1'))!['installments'] as List).map((i) => Map<String, dynamic>.from(i as Map)).toList();
      }

      List<int> daysOf(List<Map<String, dynamic>> schedule) => [for (final i in schedule) LoanCalculator.daysBetween(today, (i['dueDate'] as Timestamp).toDate())];

      test('the agreement: the borrower\'s rate, the region\'s method, its installments to the chosen day', () async {
        await publish(_ownLoan(finalDay: inDays(90)));
        final a = await fund();
        expect(a['annualInterestPercent'], 8, reason: 'the loan\'s, not the region\'s 12 %');
        expect((a['interestMethod'], a['repaymentFrequency'], a['durationMonths'], a['principal']), ('flat', 'custom', 3, 100000));
        // 90 days at 8 %: 100 000 x 8 % x 90 / 365 = 1 972.6.
        expect([for (final i in a['installments'] as List) ((i as Map)['amount'], i['principal'], i['interest'])], [(33990, 33333, 657), (33990, 33333, 657), (33993, 33334, 659)]);
        expect(a['totalRepayable'], 101973);
        expect(a.keys.toSet().difference(_agreementKeys), isEmpty);
        expect(a['acceptedAt'], isNull);
      });

      test('the schedule: as many installments as the borrower chose, evenly from the pay-out, the last on the chosen day', () async {
        final Map<String, dynamic> loan = _ownLoan(finalDay: inDays(90));
        await publish(loan);
        await fund();
        final schedule = await accept();
        expect(schedule, hasLength(3));
        expect(daysOf(schedule), [30, 60, 90]);
        expect(schedule.last['dueDate'], loan['finalRepaymentDate'], reason: 'finalRepaymentDate itself');
        expect([for (final i in schedule) (i['number'], i['amount'], i['principal'], i['interest'])], [(1, 33990, 33333, 657), (2, 33990, 33333, 657), (3, 33993, 33334, 659)]);
        for (final i in schedule) {
          expect(i.keys.toSet(), _installmentKeys);
          expect((i['penalty'], i['paidAmount'], i['status'], i['amountDue']), (0, 0, 'upcoming', i['amount']));
        }
        final paid = (await read('loan_applications/l1'))!;
        expect((paid['status'], paid['outstandingAmount']), ('active', 101973));
        expect((await read('financial_accounts/wallet_b_XAF'))!['balance'], 300000, reason: 'the 100 000 are paid out');
        expect((await read('loan_offers/l1'))!['status'], 'active');
      });

      test('in one go: one installment, on the chosen day', () async {
        final Map<String, dynamic> loan = _ownLoan(finalDay: inDays(45), count: 1, rate: 10, months: 2);
        await publish(loan);
        final a = await fund();
        // 100 000 x 10 % x 45 / 365 = 1 232.9.
        expect(a['installments'], [
          {'number': 1, 'amount': 101233, 'principal': 100000, 'interest': 1233},
        ]);
        final schedule = await accept();
        expect(schedule, hasLength(1));
        expect((schedule.single['dueDate'], schedule.single['amount']), (loan['finalRepaymentDate'], 101233));
      });

      test('the funding took long: the region\'s days apart from the pay-out, the last one later than chosen', () async {
        // The last day in 10 days, 3 installments, 7 days apart at least: 21 days.
        final Map<String, dynamic> loan = _ownLoan(finalDay: inDays(10), months: 1);
        await publish(loan);
        final a = await fund();
        expect(a['totalRepayable'], 100460, reason: 'the interest of the 21 days the schedule takes');
        final schedule = await accept();
        expect(daysOf(schedule), [7, 14, 21]);
        expect((schedule.last['dueDate'] as Timestamp).toDate().isAfter((loan['finalRepaymentDate'] as Timestamp).toDate()), isTrue);
        expect([for (final i in schedule) i['amount']], [33486, 33486, 33488]);
        expect((await read('loan_applications/l1'))!['outstandingAmount'], 100460);
      });

      test('the region\'s days are read as they are now, also once it no longer lets borrowers choose', () async {
        await settings({..._choice, 'enabled': false, 'minDaysBetween': 10});
        // The last day in 5 days, 2 installments, 10 days apart: 20 days.
        await publish(_ownLoan(finalDay: inDays(5), count: 2, months: 1));
        final a = await fund();
        // 100 000 x 8 % x 20 / 365 = 438.4.
        expect((a['annualInterestPercent'], a['repaymentFrequency'], a['totalRepayable']), (8, 'custom', 100438));
        final schedule = await accept();
        expect(daysOf(schedule), [10, 20]);
        expect([for (final i in schedule) i['amount']], [50219, 50219]);
      });

      test('any other loan: the region\'s rate and one period apart, as before', () async {
        final Map<String, dynamic> loan = Map.of(_ownLoan(finalDay: inDays(90)))
          ..remove('termsChosenByBorrower')
          ..remove('installmentCount')
          ..remove('finalRepaymentDate')
          ..['repaymentFrequency'] = 'monthly'
          ..['interestPercent'] = 0;
        await publish(loan);
        final a = await fund();
        expect((a['annualInterestPercent'], a['repaymentFrequency'], a['totalRepayable']), (12, 'monthly', 103000));
        final schedule = await accept();
        expect(schedule, hasLength(3));
        final DateTime first = (schedule.first['dueDate'] as Timestamp).toDate();
        expect((first.year * 12 + first.month) - (today.year * 12 + today.month), 1, reason: 'a month after the pay-out');
      });
    });
  });
}
