/// Spideli Finance: member-to-member lending, the pure rules and the write
/// plans the screens use (.claude/FINANCE-DIRECT-FIRESTORE.md section 3.8,
/// .claude/FINANCE-APP-CONTRACT.md section 11). Unit tested in
/// test/finance_lending_rules_test.dart and test/finance_loan_direct_test.dart.
///
/// The customer app writes every member step directly to Firestore (checked
/// by the security rules); money moves only as ledger postings
/// ([FinanceLedger]). The ADMIN reviews the request (`under_review`), writes
/// the credit assessment, opens the vote (`voting` with `votingEndsAt`) or
/// rejects it, applies penalties, decides defaults and restrictions. A Loan
/// Centre request has no vote (F25): the admin publishes it (`funding`).
///
/// The schedule estimated before applying is labelled an estimate; the
/// binding amounts are the agreement's (written by the last funder from
/// `finance_settings/{regionId}_lending`), the binding dates are set at the pay-out.
library;

import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue, Timestamp;
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_group_rules.dart';

int _int(dynamic v) => v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;

double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

List<String> _strings(dynamic v) => v is List ? v.map((e) => e.toString()).where((e) => e.isNotEmpty).toList() : const [];

/// `finance_settings/{regionId}_lending` (admin). Null when missing or invalid.
class LendingConfig {
  final List<String> currencies;
  final Map<String, int> minAmount;
  final Map<String, int> maxAmount;
  final List<int> durationsMonths;
  final List<String> repaymentFrequencies;
  final List<String> purposes;

  /// `flat` (interest on the original principal) or `declining` (on the
  /// remaining balance, equal installments).
  final String interestMethod;
  final double annualInterestPercent;
  final double feePercent;
  final double latePenaltyPercent;
  final int quorumPercent;
  final int approvalPercent;
  final int votingHours;
  final List<String> paymentMethods;

  /// The admin's agreement text (`agreementTerms`, optional), copied into
  /// each loan agreement.
  final String agreementTerms;

  /// Loan Centre settings (`loanCentre`: enabled, guarantorRequired, maxAmount).
  /// [loanCentreGuarantorRequired] is read but no longer followed: the Loan
  /// Centre always asks for a guarantor (F41, [LoanChecks.guarantorRequired]).
  final bool loanCentreEnabled;
  final bool loanCentreGuarantorRequired;
  final Map<String, int> loanCentreMaxAmount;

  /// Deadline extension settings (`extension`: enabled, extraInterestPercent, maxDays, maxPerLoan).
  final bool extensionEnabled;
  final double extensionExtraInterestPercent;
  final int extensionMaxDays;
  final int extensionMaxPerLoan;

  /// Blacklist settings (`blacklist`: afterDays, automatic).
  final int blacklistAfterDays;
  final bool blacklistAutomatic;

  /// Commission settings (`commission`: disbursementPercent).
  final double disbursementCommissionPercent;

  /// Whether group tontine loans require a guarantor (spec section 1 & 9).
  final bool groupGuarantorRequired;

  /// Spideli's fees on a loan (F18): the insurance premium (% of the
  /// principal) per risk band, the insurer's share of it, Spideli's
  /// commission on the lenders' interest, its share of the late fees and the
  /// cap of a loan's late fees (% of the principal; null = no cap).
  /// `feePercent` is the origination fee.
  final Map<String, double> insurancePremiumPercent;
  final double insurerSharePercent;
  final double lenderCommissionPercent;
  final double lateFeePlatformSharePercent;
  final double? lateFeeCapPercent;

  /// The note a guarantor reads and signs (F15: `guarantor.noteText`, with
  /// the placeholders {guarantor}, {borrower}, {amount} and, F35,
  /// {chargeRules}); empty: the default ([GuarantorNote.defaultText]).
  final String guarantorNoteText;

  /// When the admin's daily job takes a late instalment from the guarantor
  /// (F35: `guarantor.autoCharge`, `chargeAfterDays`, `warnDaysBefore`).
  final GuarantorCharge guarantorCharge;

  /// Whether, and within which limits, a borrower chooses a loan's terms
  /// themselves (F38: `borrowerTerms`). On: [durationsMonths] and
  /// [repaymentFrequencies] are not used, and may be empty.
  final BorrowerTerms borrowerTerms;

  const LendingConfig({
    required this.currencies,
    required this.minAmount,
    required this.maxAmount,
    required this.durationsMonths,
    required this.repaymentFrequencies,
    required this.purposes,
    required this.interestMethod,
    required this.annualInterestPercent,
    required this.feePercent,
    required this.latePenaltyPercent,
    required this.quorumPercent,
    required this.approvalPercent,
    required this.votingHours,
    required this.paymentMethods,
    this.agreementTerms = '',
    this.loanCentreEnabled = true,
    this.loanCentreGuarantorRequired = true,
    this.loanCentreMaxAmount = const {},
    this.groupGuarantorRequired = true,
    this.extensionEnabled = true,
    this.extensionExtraInterestPercent = 0.0,
    this.extensionMaxDays = 30,
    this.extensionMaxPerLoan = 2,
    this.blacklistAfterDays = 30,
    this.blacklistAutomatic = true,
    this.disbursementCommissionPercent = 0.0,
    this.insurancePremiumPercent = const {},
    this.insurerSharePercent = 0.0,
    this.lenderCommissionPercent = 0.0,
    this.lateFeePlatformSharePercent = 0.0,
    this.lateFeeCapPercent,
    this.guarantorNoteText = '',
    this.guarantorCharge = const GuarantorCharge(),
    this.borrowerTerms = BorrowerTerms.off,
  });

  static Map<String, int> _amounts(dynamic v) => v is Map ? {for (final e in v.entries) e.key.toString(): _int(e.value)} : const {};

  /// The region's settings, or null where no new request can be made.
  /// [underWay]: for the steps of a loan already requested (closing the vote,
  /// the agreement, the guarantor's note): the region's durations and
  /// frequencies are not needed then, so a region that stopped listing them
  /// (or turned the borrower's terms off: F38) does not stop its loans.
  static LendingConfig? parse(Map<String, dynamic>? raw, {bool underWay = false}) {
    if (raw == null) return null;
    final currencies = _strings(raw['currencies']).where((c) => RegExp(r'^[A-Z]{3}$').hasMatch(c)).toList();
    final durations = (raw['durationsMonths'] is List ? (raw['durationsMonths'] as List).map(_int).where((d) => d > 0).toList() : <int>[])..sort();
    final freqs = _strings(raw['repaymentFrequencies']).where(Frequency.all.contains).toList();
    final methods = _strings(raw['paymentMethods']);
    final interest = raw['interest'] is Map ? Map<String, dynamic>.from(raw['interest'] as Map) : const <String, dynamic>{};
    final voting = raw['voting'] is Map ? Map<String, dynamic>.from(raw['voting'] as Map) : const <String, dynamic>{};
    final lc = raw['loanCentre'] is Map ? Map<String, dynamic>.from(raw['loanCentre'] as Map) : const <String, dynamic>{};
    final ext = raw['extension'] is Map ? Map<String, dynamic>.from(raw['extension'] as Map) : const <String, dynamic>{};
    final bl = raw['blacklist'] is Map ? Map<String, dynamic>.from(raw['blacklist'] as Map) : const <String, dynamic>{};
    final com = raw['commission'] is Map ? Map<String, dynamic>.from(raw['commission'] as Map) : const <String, dynamic>{};
    final ins = raw['insurance'] is Map ? Map<String, dynamic>.from(raw['insurance'] as Map) : const <String, dynamic>{};
    final premiums = ins['premiumPercent'] is Map ? Map<String, dynamic>.from(ins['premiumPercent'] as Map) : const <String, dynamic>{};
    final late = raw['lateFee'] is Map ? Map<String, dynamic>.from(raw['lateFee'] as Map) : const <String, dynamic>{};
    final method = interest['method']?.toString();
    final quorum = _int(voting['quorumPercent']);
    final approval = _int(voting['approvalPercent']);
    final terms = BorrowerTerms.parse(raw['borrowerTerms']);
    if (currencies.isEmpty || methods.isEmpty) return null;
    // F38: where the borrower chooses the terms, the region's durations and
    // frequencies are not asked: it may have none.
    if (!underWay && !terms.enabled && (durations.isEmpty || freqs.isEmpty)) return null;
    if (method != 'flat' && method != 'declining') return null;
    if (quorum < 1 || quorum > 100 || approval < 1 || approval > 100 || _int(voting['durationHours']) < 1) return null;
    return LendingConfig(
      currencies: currencies,
      minAmount: _amounts(raw['minAmount']),
      maxAmount: _amounts(raw['maxAmount']),
      durationsMonths: durations,
      repaymentFrequencies: freqs,
      purposes: _strings(raw['purposes']).isEmpty ? const ['other'] : _strings(raw['purposes']),
      interestMethod: method!,
      annualInterestPercent: _num(interest['annualPercent']).clamp(0, 1000).toDouble(),
      feePercent: _num(raw['feePercent']).clamp(0, 100).toDouble(),
      latePenaltyPercent: _num(raw['latePenaltyPercent']).clamp(0, 100).toDouble(),
      quorumPercent: quorum,
      approvalPercent: approval,
      votingHours: _int(voting['durationHours']),
      paymentMethods: methods,
      agreementTerms: raw['agreementTerms']?.toString().trim() ?? '',
      loanCentreEnabled: lc['enabled'] != false,
      loanCentreGuarantorRequired: lc['guarantorRequired'] != false,
      loanCentreMaxAmount: _amounts(lc['maxAmount']),
      extensionEnabled: ext['enabled'] != false,
      extensionExtraInterestPercent: _num(ext['extraInterestPercent']),
      extensionMaxDays: _int(ext['maxDays']) > 0 ? _int(ext['maxDays']) : 30,
      extensionMaxPerLoan: _int(ext['maxPerLoan']) > 0 ? _int(ext['maxPerLoan']) : 2,
      blacklistAfterDays: _int(bl['afterDays']) > 0 ? _int(bl['afterDays']) : 30,
      blacklistAutomatic: bl['automatic'] != false,
      disbursementCommissionPercent: _num(com['disbursementPercent']),
      insurancePremiumPercent: {for (final b in LoanRisk.bands) b: LoanFees.percentOf(premiums[b])},
      insurerSharePercent: LoanFees.percentOf(ins['insurerSharePercent']),
      lenderCommissionPercent: LoanFees.percentOf(raw['lenderCommissionPercent']),
      lateFeePlatformSharePercent: LoanFees.percentOf(late['platformSharePercent']),
      lateFeeCapPercent: late['capPercent'] == null || '${late['capPercent']}'.trim().isEmpty ? null : LoanFees.percentOf(late['capPercent']),
      guarantorNoteText: (raw['guarantor'] is Map ? (raw['guarantor'] as Map)['noteText'] : null)?.toString().trim() ?? '',
      guarantorCharge: GuarantorCharge.parse(raw['guarantor']),
      borrowerTerms: terms,
    );
  }

  int minFor(String c) => minAmount[c] ?? 1;
  int? maxFor(String c) => maxAmount[c];
}

// ------------------------------- F38: the borrower chooses the loan's terms

/// The limits within which a borrower chooses a loan's terms themselves
/// (F38, APP-SPEC-F38-BORROWER-LOAN-TERMS section 2.1:
/// `finance_settings/{regionId}_lending.borrowerTerms`, the admin's): the
/// rate they propose, the number of installments and the date of the last
/// one. Off: the request form asks the region's durations and frequencies,
/// as before.
class BorrowerTerms {
  /// The region lets the borrower choose: `enabled` is true, the highest
  /// rate is a number and nothing stored is unusable ([parse]).
  final bool enabled;

  /// The lowest and the highest rate a borrower may propose, in % a year.
  final double minInterestPercent;
  final double maxInterestPercent;

  /// The most installments (1: repaid in one go).
  final int maxInstallments;

  /// The last installment is at most this many months after the request.
  final int maxMonths;

  /// The fewest days between two installments, and from the pay-out to the
  /// first one.
  final int minDaysBetween;

  /// F73 (APP-SPEC-F73 section 2.1, `durationMonths`): the durations the
  /// request form offers, in months, sorted (e.g. 1, 3, 6, 12). Empty: none,
  /// only a day on the calendar (F38 as before).
  final List<int> durationMonths;

  /// F73 (`durationsOnly`): only [durationMonths], no day on the calendar.
  final bool durationsOnly;

  /// F73 (`interestTypes`): how the borrower's rate may be charged, in the
  /// order [allInterestTypes]: [interestPerDuration] (a year over the loan's
  /// days, F38) and / or [interestOneTime] (once on the amount). Missing or
  /// empty: [interestPerDuration] only. Never empty.
  final List<String> interestTypes;

  /// F73 (`minOneTimePercent`, `maxOneTimePercent`): the limits of a rate
  /// charged once, in % of the amount ([minInterestPercent] and
  /// [maxInterestPercent] stay the yearly ones).
  final double minOneTimePercent;
  final double maxOneTimePercent;

  const BorrowerTerms({
    this.enabled = false,
    this.minInterestPercent = 0,
    this.maxInterestPercent = 0,
    this.maxInstallments = defaultMaxInstallments,
    this.maxMonths = defaultMaxMonths,
    this.minDaysBetween = defaultMinDaysBetween,
    this.durationMonths = const [],
    this.durationsOnly = false,
    this.interestTypes = const [interestPerDuration],
    this.minOneTimePercent = 0,
    this.maxOneTimePercent = 0,
  });

  /// A region that does not let the borrower choose.
  static const BorrowerTerms off = BorrowerTerms();

  /// What a limit the admin left out is (spec section 2.1).
  static const int defaultMaxInstallments = 12;
  static const int defaultMaxMonths = 12;
  static const int defaultMinDaysBetween = 7;

  /// `repaymentFrequency` of a loan with the borrower's terms: it has its
  /// own dates, never a period ([Frequency]).
  static const String frequency = 'custom';

  /// How the borrower's rate is charged (F73, APP-SPEC-F73 section 2.2),
  /// stored as `interestType` on the request, its Loan Centre copy and its
  /// agreement (in English, never translated): [interestPerDuration], the
  /// rate a year counted over the loan's days (F38; a loan without the
  /// field), or [interestOneTime], the rate charged once on the amount,
  /// whatever the duration. (The test builds of 22 Dec 2026 stored it as
  /// `interestMode`, 'duration' or 'one_time': still read, [interestTypeOf].)
  static const String interestPerDuration = 'per_duration';
  static const String interestOneTime = 'one_time';
  static const List<String> allInterestTypes = [interestPerDuration, interestOneTime];

  /// `durationChoice` of a request whose last day was picked on the
  /// calendar (F73); a listed duration is its months, a whole number.
  static const String durationCustom = 'custom';

  /// `interestType` of the stored map [m]: [interestOneTime] or
  /// [interestPerDuration] (missing, unknown, an older loan). Without
  /// `interestType`, the `interestMode` of the 22 Dec 2026 test builds.
  static String interestTypeOf(Map<String, dynamic> m) {
    final Object? v = m['interestType'] ?? m['interestMode'];
    return v == interestOneTime ? interestOneTime : interestPerDuration;
  }

  /// `durationChoice` of the stored map [m] (F73): the months of a listed
  /// duration (a whole number from 1), [durationCustom], or null (none
  /// stored: an older loan, or anything else).
  static Object? durationChoiceOf(Map<String, dynamic> m) {
    final Object? v = m['durationChoice'];
    if (v == durationCustom) return durationCustom;
    return v is num && v.isFinite && v >= 1 && v == v.roundToDouble() ? v.toInt() : null;
  }

  /// From the region's `borrowerTerms` map. A limit left out takes its
  /// default (no lowest rate: 0); one outside its range is brought into it
  /// when that only makes the app stricter (a lowest rate below 0: 0; a
  /// highest rate above 100: 100; more than 120 installments or months:
  /// 120). Anything else that cannot be used (a limit that is not a number,
  /// a highest rate below 0 or below the lowest, fewer than 1 installment or
  /// month, days between installments that are not a whole number from 1 to
  /// 90, or more of them than [maxMonths] months hold: no date would do)
  /// turns the choice off: the security rules read the limits as they are
  /// stored, and the app never asks for what they would refuse. The limits
  /// are read even when it is off: a loan requested with the borrower's
  /// terms keeps them, and is still worked out with [minDaysBetween].
  ///
  /// F73: the rate limits are needed only for the [interestTypes] offered:
  /// a type whose highest rate is missing or unusable is not offered, and
  /// with none left (or only types the app does not know listed) the choice
  /// is off. [durationMonths] keeps the whole numbers from 1 to 120; with
  /// [durationsOnly] and none of them within [maxMonths] the choice is off
  /// too (no duration would do).
  static BorrowerTerms parse(Object? raw) {
    if (raw is! Map) return off;
    // A limit as stored: null when left out, NaN when it is not a number.
    double? stored(String key) {
      final Object? v = raw[key];
      if (v == null) return null;
      return v is num && v.isFinite ? v.toDouble() : double.nan;
    }

    final double? lo = stored('minInterestPercent'), hi = stored('maxInterestPercent');
    final double? loOnce = stored('minOneTimePercent'), hiOnce = stored('maxOneTimePercent');
    final double? count = stored('maxInstallments'), months = stored('maxMonths'), gap = stored('minDaysBetween');
    // What a limit is used as; an unusable one as if it were left out.
    double used(double? v, double fallback) => v == null || v.isNaN ? fallback : v;
    // A lowest and a highest rate the rules can use: a highest one of 0 or
    // more, a lowest one (missing: 0) not above it.
    bool ratesUsable(double? low, double? high) => high != null && high >= 0 && (low == null || low <= 100) && used(low, 0) <= math.min(high, 100);
    final double minRate = used(lo, 0).clamp(0, 100).toDouble();
    final double maxRate = math.max(minRate, used(hi, 0).clamp(0, 100).toDouble());
    final double minOnce = used(loOnce, 0).clamp(0, 100).toDouble();
    final double maxOnce = math.max(minOnce, used(hiOnce, 0).clamp(0, 100).toDouble());
    final int maxMonths = used(months, defaultMaxMonths.toDouble()).clamp(1, 120).floor();
    final int minDays = used(gap, defaultMinDaysBetween.toDouble()).clamp(1, 90).floor();
    final bool usable = (count == null || count >= 1) &&
        (months == null || months >= 1) &&
        (gap == null || (gap >= 1 && gap <= 90 && gap == gap.roundToDouble())) &&
        minDays <= maxMonths * 31;
    // F73: the types listed (missing or empty: a rate a year only), those
    // whose limits can be used.
    final List<String> listed = raw['interestTypes'] is List ? _strings(raw['interestTypes']) : const [];
    final List<String> types = [
      for (final String t in allInterestTypes)
        if ((listed.isEmpty ? t == interestPerDuration : listed.contains(t)) && (t == interestOneTime ? ratesUsable(loOnce, hiOnce) : ratesUsable(lo, hi))) t,
    ];
    final List<int> durations = raw['durationMonths'] is List
        ? ((raw['durationMonths'] as List).whereType<num>().where((v) => v.isFinite && v >= 1 && v <= 120 && v == v.roundToDouble()).map((v) => v.toInt()).toSet().toList()..sort())
        : <int>[];
    final bool durationsOnly = raw['durationsOnly'] == true;
    final bool durationsUsable = !durationsOnly || durations.any((m) => m <= maxMonths);
    return BorrowerTerms(
      enabled: raw['enabled'] == true && usable && types.isNotEmpty && durationsUsable,
      minInterestPercent: minRate,
      maxInterestPercent: maxRate,
      maxInstallments: used(count, defaultMaxInstallments.toDouble()).clamp(1, 120).floor(),
      maxMonths: maxMonths,
      minDaysBetween: minDays,
      durationMonths: List.unmodifiable(durations),
      durationsOnly: durationsOnly,
      interestTypes: types.isEmpty ? const [interestPerDuration] : List.unmodifiable(types),
      minOneTimePercent: minOnce,
      maxOneTimePercent: maxOnce,
    );
  }

  /// F73: the lowest and the highest rate of [type] (a year, or once on the
  /// amount).
  double minPercentOf(String type) => type == interestOneTime ? minOneTimePercent : minInterestPercent;
  double maxPercentOf(String type) => type == interestOneTime ? maxOneTimePercent : maxInterestPercent;

  /// F73: a day may be picked on the calendar ("Custom"): unless only the
  /// listed durations are allowed.
  bool get customAllowed => !durationsOnly;

  /// F73: the region offers more than F38 did: a listed duration, or a rate
  /// that is not only a rate a year. Only then does a request keep
  /// `durationChoice` and `interestType` (F73-6, emulator 23 Dec 2026, spec
  /// section 5.5 "the F38 form as today"): without them it is F38's request
  /// as before, a day on the calendar and a rate a year being what their
  /// absence means, and security rules from before F73 still take it.
  bool get f73Choices => durationMonths.isNotEmpty || interestTypes.any((t) => t != interestPerDuration);

  /// The earliest day of the last installment of a request made on [now]
  /// in [count] installments: [count] x [minDaysBetween] days later.
  DateTime earliestFinalDay(DateTime now, int count) => LoanCalculator.daysAfter(now, math.max(1, count) * minDaysBetween);

  /// The latest one: [maxMonths] months after [now], and at most
  /// [maxMonths] x 31 - 1 days (the rules allow [maxMonths] x 31 days and one
  /// more from the time the request reaches them; the day kept here leaves
  /// room for a clock change or a phone clock a little ahead); never before
  /// the earliest day of a loan repaid in one go (a short month, with as
  /// many days between installments as a month has), so that one always has
  /// a day.
  DateTime latestFinalDay(DateTime now) {
    final DateTime calendar = LoanCalculator.monthsAfter(now, maxMonths), most = LoanCalculator.daysAfter(now, maxMonths * 31 - 1);
    final DateTime byMonths = calendar.isAfter(most) ? most : calendar, one = earliestFinalDay(now, 1);
    return one.isAfter(byMonths) ? one : byMonths;
  }

  /// The most installments a request made on [now] may ask for:
  /// [maxInstallments], or fewer when that many, [minDaysBetween] days
  /// apart, do not fit before [latestFinalDay]. At least 1.
  int mostInstallments(DateTime now) => mostInstallmentsUntil(now, latestFinalDay(now));

  /// The most installments a request made on [now] whose last one is on
  /// [finalDay] may ask for (client point 73): [maxInstallments], or fewer
  /// when that many, [minDaysBetween] days apart, do not fit before that
  /// day. At least 1.
  int mostInstallmentsUntil(DateTime now, DateTime finalDay) =>
      math.max(1, math.min(maxInstallments, LoanCalculator.daysBetween(now, finalDay) ~/ minDaysBetween));

  /// The day of the last installment of a request made on [now] for
  /// [months] months (client point 73): [months] months later, never past
  /// [latestFinalDay] (a 1-month request on 31 January with [maxMonths] 1).
  DateTime monthsDay(DateTime now, int months) {
    final DateTime day = LoanCalculator.monthsAfter(now, months), latest = latestFinalDay(now);
    return day.isAfter(latest) ? latest : day;
  }

  /// F73: the region's [durationMonths] a request made on [now] may use: at
  /// most [maxMonths] months, and long enough for one installment
  /// ([minDaysBetween] days). None listed: none (only the calendar).
  List<int> durationsOn(DateTime now) => [
        for (final int m in durationMonths)
          if (m <= maxMonths && !monthsDay(now, m).isBefore(earliestFinalDay(now, 1))) m,
      ];

  /// Why a request made on [now] cannot ask for [terms], as a
  /// `FinanceException` reason; null when they are within the limits.
  /// [sending]: the request is being sent, so the earliest day is the one of
  /// the day before (the form may have checked it just before midnight; the
  /// rules allow the same day).
  ///
  /// F73: the type must be one the region offers ([interestTypes]) and the
  /// rate within that type's limits; a listed duration must be one of
  /// [durationMonths] within [maxMonths], its last day at most that many
  /// months after [now] ([BorrowerLoanTerms.on] sets it); a day on the
  /// calendar is refused with [durationsOnly].
  String? problem(BorrowerLoanTerms terms, DateTime now, {bool sending = false}) {
    if (!enabled) return 'loan_terms_unavailable';
    if (!allInterestTypes.contains(terms.interestType)) return 'loan_terms_unavailable';
    if (!interestTypes.contains(terms.interestType)) return 'loan_interest_type_unavailable';
    final double rate = terms.interestPercent;
    if (!rate.isFinite || rate < minPercentOf(terms.interestType) || rate > maxPercentOf(terms.interestType)) return 'loan_rate_out_of_range';
    final int count = terms.installmentCount;
    if (count < 1 || count > maxInstallments) return 'loan_installments_out_of_range';
    final int? listed = terms.listedMonths;
    if (listed == null ? durationsOnly : (!durationMonths.contains(listed) || listed > maxMonths)) return 'loan_duration_unavailable';
    final DateTime day = LoanCalculator.dayOf(terms.finalDate);
    if (listed != null && day.isAfter(LoanCalculator.monthsAfter(now, listed))) return 'loan_date_too_late';
    if (day.isBefore(earliestFinalDay(sending ? now.subtract(const Duration(days: 1)) : now, count))) return 'loan_date_too_early';
    if (day.isAfter(latestFinalDay(now))) return 'loan_date_too_late';
    return null;
  }
}

/// The terms a borrower chose for a request (F38): the rate they propose,
/// in how many installments they repay, the day of the last one, and (F73)
/// how the rate is charged, a rate a year counted over the loan's days
/// ([BorrowerTerms.interestPerDuration], as before) or once on the amount
/// ([BorrowerTerms.interestOneTime]), and the duration picked: one of the
/// region's listed durations ([listedMonths]) or a day on the calendar.
class BorrowerLoanTerms {
  final double interestPercent;
  final int installmentCount;

  /// The day of the last installment, as picked on the borrower's phone
  /// (a listed duration: that many months after the request, [on]).
  final DateTime finalDate;

  /// [BorrowerTerms.interestPerDuration] or [BorrowerTerms.interestOneTime].
  final String interestType;

  /// F73: the months of the listed duration picked; null for a day picked
  /// on the calendar ("Custom").
  final int? listedMonths;

  /// F73-6: the request keeps `durationChoice` and `interestType`: the
  /// region offers F73's choices ([BorrowerTerms.f73Choices], set by [on]
  /// from its settings). False: neither, F38's request as before.
  final bool f73Fields;

  const BorrowerLoanTerms({
    required this.interestPercent,
    required this.installmentCount,
    required this.finalDate,
    this.interestType = BorrowerTerms.interestPerDuration,
    this.listedMonths,
    this.f73Fields = true,
  });

  /// The rate is charged once on the amount.
  bool get isOneTime => interestType == BorrowerTerms.interestOneTime;

  /// F73: `durationChoice` of the request: [listedMonths], or
  /// [BorrowerTerms.durationCustom]; null without [f73Fields] (none kept,
  /// none shown).
  Object? get durationChoice => f73Fields ? (listedMonths ?? BorrowerTerms.durationCustom) : null;

  /// F73: `interestType` of the request; null without [f73Fields] (a rate a
  /// year, as F38).
  String? get storedInterestType => f73Fields ? interestType : null;

  /// F73: these terms for a request made on [now]: a listed duration ends
  /// [listedMonths] months after [now] ([BorrowerTerms.monthsDay] of
  /// [limits]), whatever day the form was opened on; a day on the calendar
  /// stays the one picked. F73-6: whether the request keeps F73's fields
  /// follows [limits] ([BorrowerTerms.f73Choices]).
  BorrowerLoanTerms on(DateTime now, BorrowerTerms limits) => listedMonths == null && f73Fields == limits.f73Choices
      ? this
      : BorrowerLoanTerms(
          interestPercent: interestPercent,
          installmentCount: installmentCount,
          finalDate: listedMonths == null ? finalDate : limits.monthsDay(now, listedMonths!),
          interestType: interestType,
          listedMonths: listedMonths,
          f73Fields: limits.f73Choices,
        );

  /// `finalRepaymentDate` of the request: the end of that day, in the
  /// phone's local time.
  DateTime get finalRepaymentDate {
    final DateTime d = finalDate.toLocal();
    return DateTime(d.year, d.month, d.day, 23, 59, 59, 999);
  }
}

/// One installment of a schedule.
class Installment {
  final int number;
  final DateTime dueDate;
  final int principal;
  final int interest;

  const Installment(this.number, this.dueDate, this.principal, this.interest);

  int get total => principal + interest;
}

class LoanEstimate {
  final List<Installment> installments;
  final int fee;

  /// F38, a loan with the borrower's terms: the last installment comes later
  /// than the day the borrower chose ([LoanCalculator.customDates]).
  final bool movedLater;

  const LoanEstimate(this.installments, this.fee, {this.movedLater = false});

  int get totalInterest => installments.fold(0, (s, i) => s + i.interest);
  int get totalRepaid => installments.fold(0, (s, i) => s + i.total);
  int get installmentAmount => installments.isEmpty ? 0 : installments.first.total;
}

abstract final class LoanCalculator {
  /// Number of installments for [months] at [frequency].
  static int periods(int months, String frequency) => switch (frequency) {
        Frequency.weekly => math.max(1, (months * 52 / 12).round()),
        Frequency.biweekly => math.max(1, (months * 26 / 12).round()),
        _ => math.max(1, months),
      };

  static int periodsPerYear(String frequency) => switch (frequency) {
        Frequency.weekly => 52,
        Frequency.biweekly => 26,
        _ => 12,
      };

  /// The estimated schedule of [principal] (minor units). Amounts are whole
  /// minor units; rounding differences go to the LAST installment, so the
  /// principal parts always add up to exactly [principal].
  static LoanEstimate estimate({
    required int principal,
    required int months,
    required String frequency,
    required String method,
    required double annualPercent,
    double feePercent = 0,
    required DateTime firstDue,
  }) {
    final int n = periods(months, frequency);
    final double r = annualPercent / 100 / periodsPerYear(frequency);
    final dates = dueDates(firstDue, frequency, n);
    final List<Installment> out = [];
    if (method == 'flat') {
      final int totalInterest = (principal * r * n).round();
      final int p = principal ~/ n;
      final int i = totalInterest ~/ n;
      for (int k = 1; k <= n; k++) {
        final bool last = k == n;
        out.add(Installment(k, dates[k - 1], last ? principal - p * (n - 1) : p, last ? totalInterest - i * (n - 1) : i));
      }
    } else {
      // Declining balance, equal installments (annuity).
      final double payment = r == 0 ? principal / n : principal * r / (1 - math.pow(1 + r, -n));
      int balance = principal;
      for (int k = 1; k <= n; k++) {
        final int interest = (balance * r).round();
        int p = (payment - interest).round();
        if (k == n || p > balance) p = balance;
        balance -= p;
        out.add(Installment(k, dates[k - 1], p, interest));
      }
    }
    return LoanEstimate(out, (principal * feePercent / 100).round());
  }

  /// [n] due dates from [first], one period apart.
  static List<DateTime> dueDates(DateTime first, String frequency, int n) {
    final dates = <DateTime>[first];
    while (dates.length < n) {
      dates.add(Frequency.next(dates.last, frequency));
    }
    return dates;
  }

  // ---- F38: a loan whose borrower chose the terms (APP-SPEC-F38 section 2.3).
  // Its days are calendar days on the phone, never 24 hours.

  /// The day of [d] on the phone, without its time.
  static DateTime dayOf(DateTime d) {
    final DateTime l = d.toLocal();
    return DateTime(l.year, l.month, l.day);
  }

  /// The day [days] days after the day of [from].
  static DateTime daysAfter(DateTime from, int days) {
    final DateTime l = from.toLocal();
    return DateTime(l.year, l.month, l.day + days);
  }

  /// The days from the day of [from] to the day of [to] (below 0 when [to]
  /// is before).
  static int daysBetween(DateTime from, DateTime to) {
    final DateTime a = from.toLocal(), b = to.toLocal();
    return DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  }

  /// The day [months] months after the day of [from], kept in its month
  /// (31 January and 1 month: 28 or 29 February).
  static DateTime monthsAfter(DateTime from, int months) {
    final DateTime l = from.toLocal();
    final int index = l.year * 12 + (l.month - 1) + months;
    final int y = index ~/ 12, m = index % 12 + 1;
    return DateTime(y, m, math.min(l.day, DateTime(y, m + 1, 0).day));
  }

  /// The months from the day of [from] to the day of [to], a month begun
  /// counting as one, at least 1: `durationMonths` of a loan with the
  /// borrower's terms.
  static int monthsUntil(DateTime from, DateTime to) {
    final DateTime a = dayOf(from), b = dayOf(to);
    int months = (b.year - a.year) * 12 + b.month - a.month;
    if (monthsAfter(a, months).isBefore(b)) months++;
    return math.max(1, months);
  }

  /// The [count] due dates of a loan with the borrower's terms, from the day
  /// of [start] (the request for the estimate, the funding for the
  /// agreement, the pay-out for the schedule) to [finalDate]: evenly spaced
  /// in whole days, the last one [finalDate] itself. When that would leave
  /// fewer than [minDaysBetween] days between two of them, or before the
  /// first, they are [minDaysBetween] days apart from [start] instead: the
  /// last one then comes later than the borrower chose ([movedLater]), never
  /// earlier. Each is at [finalDate]'s time of day. [days]: the days from
  /// [start] to the last one, which the interest is counted on.
  static ({List<DateTime> dates, int days, bool movedLater}) customDates({
    required DateTime start,
    required DateTime finalDate,
    required int count,
    required int minDaysBetween,
  }) {
    final int n = math.max(1, count);
    final int gap = math.max(1, minDaysBetween);
    final DateTime s = start.toLocal(), f = finalDate.toLocal();
    final int span = daysBetween(s, f);
    final bool moved = span < n * gap;
    final int days = moved ? n * gap : span;
    return (
      dates: [
        for (int k = 1; k <= n; k++)
          k == n && !moved ? f : DateTime(s.year, s.month, s.day + (moved ? k * gap : (k * days) ~/ n), f.hour, f.minute, f.second, f.millisecond, f.microsecond),
      ],
      days: days,
      movedLater: moved,
    );
  }

  /// The schedule of [principal] (minor units) for a loan with the
  /// borrower's terms: [count] installments on the dates of [customDates],
  /// at [annualPercent] a year (the borrower's rate) over the real number of
  /// days to the last one, with the region's [method]. `flat`: the interest
  /// is `principal x rate x days / 365`, spread evenly. `declining`: equal
  /// installments (annuity) at `rate x (days / count) / 365` a period, the
  /// interest of each on what is left. Whole minor units; the last
  /// installment takes the rounding rest, so the principal parts add up to
  /// exactly [principal]. One installment: the principal and its interest in
  /// one payment, the same with both methods.
  ///
  /// [oneTime] (F73 section 2.3, `interestType` 'one_time'): [annualPercent]
  /// is charged once on the amount, whatever the days and the [method]:
  /// `principal x rate / 100` in whole minor units, spread evenly over the
  /// installments (the last takes the rounding rest), the principal too.
  /// 100 000 at 8 % in 3 installments: 8 000 of interest, 35 999, 35 999
  /// and 36 002, so 108 000 in all; 250 000 at 20 % in 3: 50 000, so
  /// 300 000. The dates are the same as without it.
  static LoanEstimate custom({
    required int principal,
    required int count,
    required DateTime start,
    required DateTime finalDate,
    required int minDaysBetween,
    required String method,
    required double annualPercent,
    double feePercent = 0,
    bool oneTime = false,
  }) {
    final plan = customDates(start: start, finalDate: finalDate, count: count, minDaysBetween: minDaysBetween);
    final int n = plan.dates.length;
    final double rate = annualPercent.isFinite && annualPercent > 0 ? annualPercent : 0;
    final List<Installment> out = [];
    if (oneTime || method == 'flat') {
      final int totalInterest = oneTime ? (principal * rate / 100).round() : (principal * rate / 100 * plan.days / 365).round();
      final int p = principal ~/ n;
      final int i = totalInterest ~/ n;
      for (int k = 1; k <= n; k++) {
        final bool last = k == n;
        out.add(Installment(k, plan.dates[k - 1], last ? principal - p * (n - 1) : p, last ? totalInterest - i * (n - 1) : i));
      }
    } else {
      final double r = rate / 100 * (plan.days / n) / 365;
      final double payment = r == 0 ? principal / n : principal * r / (1 - math.pow(1 + r, -n));
      int balance = principal;
      for (int k = 1; k <= n; k++) {
        final int interest = (balance * r).round();
        int p = (payment - interest).round();
        if (k == n || p > balance) p = balance;
        balance -= p;
        out.add(Installment(k, plan.dates[k - 1], p, interest));
      }
    }
    return LoanEstimate(out, (principal * feePercent / 100).round(), movedLater: plan.movedLater);
  }
}

/// A loan application (`loan_applications/{id}`).
class Loan {
  final String id;
  final String borrowerId;
  final String groupId;
  final String groupName;
  final String status;
  final String currency;
  final int amount;
  final int fundedAmount;
  final int outstandingAmount;

  /// What the borrower has repaid so far (the lenders' shares are worked
  /// out from it).
  final int repaidAmount;
  final int durationMonths;
  final String frequency;
  final String purpose;
  final String description;
  final List<String> eligibleVoterIds;
  final List<String> lenderIds;
  final int votesYes;
  final int votesNo;
  final DateTime? votingEndsAt;
  final String? reason;

  /// Visibility: "group" (within a tontine) | "public" (Loan Centre, spec section 4).
  final String visibility;

  /// Anonymity: true for tontine loans (lenders see loan_offers, not borrower uid).
  final bool anonymous;

  /// Offered / agreed interest rate percent.
  final double interestPercent;

  /// Professional tontine: 1/3 of confirmed salary cap at request time.
  final int? salaryCap;

  /// Guarantor details: { userId, status: "invited" | "accepted" | "declined", acceptedAt }.
  final Map<String, dynamic>? guarantor;

  /// Who pays an unpaid debt: the sponsor (professional / association) or guarantor.
  final String? liablePartyId;

  /// The member's credit score band ("good" | "fair" | "poor").
  final String? scoreBand;

  /// Spideli's fees, fixed when the request was made (F18). Null for a loan
  /// made before them: it costs nothing extra and pays its lenders in full.
  final LoanFees? fees;

  final DateTime? createdAt;

  /// The borrower's name when the loan keeps one (`borrowerName`), else ''.
  final String borrowerName;

  /// What the guarantor paid of the late instalments (F35,
  /// `guarantorPaidAmount`, the admin's only).
  final int guarantorPaidAmount;

  /// F38: the borrower chose the terms themselves (`termsChosenByBorrower`,
  /// true on such a loan only): [interestPercent] is the rate they proposed,
  /// a year; they repay in [installmentCount] installments, the last one on
  /// [finalRepaymentDate]; [frequency] is [BorrowerTerms.frequency], which
  /// is no period, and [durationMonths] is only the months to that date.
  final bool termsChosenByBorrower;
  final int installmentCount;
  final DateTime? finalRepaymentDate;

  /// F73: how [interestPercent] is charged on a loan with the borrower's
  /// terms (`interestType`; without it, the `interestMode` of the 22 Dec
  /// 2026 test builds): [BorrowerTerms.interestPerDuration], a year over the
  /// loan's days (also an older loan without the field, or one with a value
  /// the app does not know), or [BorrowerTerms.interestOneTime], once on the
  /// amount ([oneTimeInterest]).
  final String interestType;

  /// F73: the duration the borrower picked (`durationChoice`): the months of
  /// a listed one (an int), [BorrowerTerms.durationCustom] for a day on the
  /// calendar, or null when the loan has none (an older one).
  final Object? durationChoice;

  /// F49: the borrower's credit assessment as the members who vote see it
  /// (`voterAssessment`, the panel's, only while the vote is open); null
  /// without one. Shown only to them: [VoterAssessment.shownTo].
  final VoterAssessment? voterAssessment;

  const Loan({
    required this.id,
    required this.borrowerId,
    required this.groupId,
    required this.groupName,
    required this.status,
    required this.currency,
    required this.amount,
    this.fundedAmount = 0,
    this.outstandingAmount = 0,
    this.repaidAmount = 0,
    required this.durationMonths,
    required this.frequency,
    required this.purpose,
    this.description = '',
    this.eligibleVoterIds = const [],
    this.lenderIds = const [],
    this.votesYes = 0,
    this.votesNo = 0,
    this.votingEndsAt,
    this.reason,
    this.regionId = '',
    this.visibility = 'group',
    this.anonymous = true,
    this.interestPercent = 0.0,
    this.salaryCap,
    this.guarantor,
    this.liablePartyId,
    this.scoreBand,
    this.fees,
    this.createdAt,
    this.borrowerName = '',
    this.guarantorPaidAmount = 0,
    this.termsChosenByBorrower = false,
    this.installmentCount = 0,
    this.finalRepaymentDate,
    this.interestType = BorrowerTerms.interestPerDuration,
    this.durationChoice,
    this.voterAssessment,
  });

  /// The region it was requested in (`regionId`): its lending settings apply.
  final String regionId;

  static Loan fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) {
    final votes = m['votes'] is Map ? Map<String, dynamic>.from(m['votes'] as Map) : const <String, dynamic>{};
    return Loan(
      id: m['id']?.toString() ?? '',
      borrowerId: m['borrowerId']?.toString() ?? '',
      groupId: m['groupId']?.toString() ?? '',
      groupName: m['groupName']?.toString() ?? '',
      status: m['status']?.toString() ?? 'submitted',
      currency: m['currency']?.toString() ?? '',
      amount: _int(m['amount']),
      fundedAmount: _int(m['fundedAmount']),
      outstandingAmount: _int(m['outstandingAmount']),
      repaidAmount: _int(m['repaidAmount']),
      durationMonths: _int(m['durationMonths']),
      frequency: m['repaymentFrequency']?.toString() ?? Frequency.monthly,
      purpose: m['purpose']?.toString() ?? 'other',
      description: m['description']?.toString() ?? '',
      eligibleVoterIds: _strings(m['eligibleVoterIds']),
      lenderIds: _strings(m['lenderIds']),
      votesYes: _int(votes['yes']),
      votesNo: _int(votes['no']),
      votingEndsAt: toDate(m['votingEndsAt']),
      reason: m['reason']?.toString(),
      regionId: m['regionId']?.toString() ?? '',
      visibility: _visibilityOf(m),
      anonymous: m['anonymous'] != false,
      interestPercent: _num(m['interestPercent']),
      salaryCap: m['salaryCap'] != null ? _int(m['salaryCap']) : null,
      guarantor: m['guarantor'] is Map ? Map<String, dynamic>.from(m['guarantor'] as Map) : null,
      liablePartyId: m['liablePartyId']?.toString(),
      scoreBand: m['scoreBand']?.toString(),
      fees: LoanFees.fromMap(m['fees']),
      createdAt: toDate(m['createdAt']),
      borrowerName: m['borrowerName']?.toString().trim() ?? '',
      guarantorPaidAmount: math.max(0, _int(m['guarantorPaidAmount'])),
      termsChosenByBorrower: m['termsChosenByBorrower'] == true,
      installmentCount: math.max(0, _int(m['installmentCount'])),
      finalRepaymentDate: toDate(m['finalRepaymentDate']),
      interestType: BorrowerTerms.interestTypeOf(m),
      durationChoice: BorrowerTerms.durationChoiceOf(m),
      voterAssessment: VoterAssessment.fromMap(m['voterAssessment'], toDate),
    );
  }

  /// An older loan without `visibility` is its group's; one without a group
  /// or voters either belongs to the Loan Centre.
  static String _visibilityOf(Map<String, dynamic> m) {
    final String stored = m['visibility']?.toString() ?? '';
    if (stored.isNotEmpty) return stored;
    final bool grouped = (m['groupId']?.toString() ?? '').isNotEmpty || _strings(m['eligibleVoterIds']).isNotEmpty;
    return grouped ? 'group' : 'public';
  }

  bool get isPublic => visibility == 'public';
  bool get isGroup => visibility == 'group';

  /// A Loan Centre request (F25, APP-SPEC-F25-LOAN-CENTRE-NO-VOTE, as the
  /// admin panel decides it): public, or without a group and not a group's.
  /// The admin approves and publishes it; nobody votes on it.
  bool get isLoanCentre => isPublic || (groupId.isEmpty && !isGroup);
  String? get guarantorUserId => guarantor?['userId']?.toString();
  String? get guarantorStatus => guarantor?['status']?.toString();
  bool get hasGuarantor => guarantorUserId != null && guarantorUserId!.isNotEmpty;
  bool get isGuarantorAccepted => guarantorStatus == 'accepted';
  bool get isGuarantorPending => guarantorStatus == 'invited';

  int get fundingRemaining => amount - fundedAmount > 0 ? amount - fundedAmount : 0;
  double get fundingProgress => amount <= 0 ? 0 : (fundedAmount / amount).clamp(0, 1).toDouble();

  /// The yearly interest its agreement will use, from [cfg], the lending
  /// settings of its own region; null when it is not known. F38: with the
  /// borrower's terms it is the rate they proposed, whatever the region's.
  double? annualInterest(LendingConfig? cfg) => termsChosenByBorrower ? interestPercent : _regionInterest(cfg, regionId, currency);

  /// F38: the installments of a loan with the borrower's terms (at least 1,
  /// whatever is stored).
  int get borrowerInstallments => math.max(1, installmentCount);

  /// F73: the borrower's rate is charged once on the amount.
  bool get oneTimeInterest => termsChosenByBorrower && interestType == BorrowerTerms.interestOneTime;
}

/// The yearly interest of [cfg], the lending settings of [regionId], for a loan
/// in [currency]; null unless the region and the currency are known and
/// covered: never another region's rate.
double? _regionInterest(LendingConfig? cfg, String regionId, String currency) =>
    cfg != null && regionId.isNotEmpty && currency.isNotEmpty && cfg.currencies.contains(currency) ? cfg.annualInterestPercent : null;

/// The risk band of a credit score (F18): Excellent >= 750, Good >= 670,
/// Fair >= 580, Poor below; an unknown band is Poor.
abstract final class LoanRisk {
  static const List<String> bands = ['excellent', 'good', 'fair', 'poor'];

  static String bandOfScore(int score) => score >= 750
      ? 'excellent'
      : score >= 670
          ? 'good'
          : score >= 580
              ? 'fair'
              : 'poor';

  /// The band of a `credit_assessments/{loanId}` or `credit_scores/{uid}`
  /// document: its `band`, else from its `score`, else Poor.
  static String bandOf(Map<String, dynamic>? doc) {
    final String band = (doc?['band'] ?? '').toString().trim().toLowerCase();
    if (bands.contains(band)) return band;
    final dynamic score = doc?['score'];
    if (score is num && score > 0) return bandOfScore(score.round());
    return 'poor';
  }

  static String label(String band) => switch (band) {
        'excellent' => 'Excellent',
        'good' => 'Good',
        'fair' => 'Fair',
        _ => 'Poor',
      };

  /// The translation key of a credit band shown on its own (F49): not the
  /// bare "Good" or "Poor", which are product ratings in the language files.
  static String key(String band) => 'credit_band_${bands.contains(band) ? band : 'poor'}';
}

/// F49 (APP-SPEC-F49-VOTERS-SEE-ASSESSMENT): what the members voting on a
/// group loan see of its borrower's credit assessment before they vote,
/// `loan_applications/{id}.voterAssessment`. The panel writes it when the
/// admin opens the vote (the admin's assessment of the loan, else the
/// borrower's credit score), updates it during the vote and deletes it when
/// the loan leaves `voting`; the app never writes it. The score, the band
/// and the reasons: never a reason's detail line nor a count.
class VoterAssessment {
  final int score;

  /// One of [LoanRisk.bands].
  final String band;

  /// The reasons in the panel's order, each 'positive', 'negative' or
  /// 'neutral' (no detail line).
  final List<CreditFactor> factors;

  /// 'review' (the admin's assessment of the loan) or 'score' (the
  /// borrower's credit score).
  final String source;

  /// When that assessment or score was made; null when the panel has none.
  final DateTime? assessedAt;

  const VoterAssessment({required this.score, required this.band, this.factors = const [], this.source = 'review', this.assessedAt});

  static const int minScore = 300;
  static const int maxScore = 850;

  /// From the borrower's credit score rather than the admin's review.
  bool get fromCreditScore => source == 'score';

  /// Null when [value] is not one: no map, or no score from 300 to 850 (a
  /// figure out of the scale is not shown). The band is the stored one in
  /// any case, else the score's ([LoanRisk.bandOf]).
  static VoterAssessment? fromMap(dynamic value, DateTime? Function(dynamic) toDate) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(value);
    final dynamic raw = m['score'];
    final num? s = raw is num ? raw : num.tryParse('${raw ?? ''}'.trim());
    if (s == null || !s.isFinite || s < minScore || s > maxScore) return null;
    final int score = s.round();
    return VoterAssessment(
      score: score,
      band: LoanRisk.bandOf({'band': m['band'], 'score': score}),
      factors: [
        if (m['factors'] is List)
          for (final f in (m['factors'] as List).whereType<Map>())
            if ((f['label']?.toString().trim() ?? '').isNotEmpty)
              CreditFactor(label: f['label'].toString().trim(), impact: _impact(f['impact']), detail: ''),
      ],
      source: m['source']?.toString().trim() == 'score' ? 'score' : 'review',
      assessedAt: toDate(m['assessedAt']),
    );
  }

  static String _impact(dynamic v) {
    final String impact = (v ?? '').toString().trim().toLowerCase();
    return impact == 'positive' || impact == 'negative' ? impact : 'neutral';
  }

  /// Whether [uid] is shown the credit assessment of [l] (the card, or "not
  /// available" without one): while its group votes on it, to a member who
  /// votes, its guarantor included when they belong to the group. Never its
  /// borrower, a guarantor from outside the group, a lender or anyone else,
  /// never a Loan Centre loan (nobody votes on it), never once the vote is
  /// over.
  static bool shownTo(Loan l, String uid) => LoanActions.hasVote(l) && uid.isNotEmpty && uid != l.borrowerId && l.eligibleVoterIds.contains(uid);

  /// The reasons the panel writes in English that the app translates (spec
  /// F49 section 3.4); any other is shown as written.
  static const List<String> knownReasons = [
    'Identity verified',
    'Identity not verified',
    'Contributions on time',
    'Contributions paid late',
    'Contributions missed',
  ];

  static bool isKnownReason(String label) => knownReasons.contains(label);
}

/// What a loan's pay-out leaves the borrower (F18, spec section 3), in minor
/// units: the origination fee and the insurance premium (the insurer's share
/// and Spideli's brokerage) are kept from the principal.
class LoanDisbursementSplit {
  final int principal;
  final int origination;
  final int premium;
  final int insurer;
  final int brokerage;

  const LoanDisbursementSplit({required this.principal, required this.origination, required this.premium, required this.insurer, required this.brokerage});

  /// What the borrower receives: always at least 1.
  int get toBorrower => principal - origination - premium;

  /// What stays in the loan account for the fee postings.
  int get retained => origination + premium;
}

/// Spideli's fees on a loan (F18), copied from the region's lending settings
/// onto `loan_applications/{id}.fees` when the request is made, so a later
/// change never alters a loan.
class LoanFees {
  final double originationPercent;
  final String riskBand;
  final double insurancePremiumPercent;
  final double insurerSharePercent;
  final double lenderCommissionPercent;
  final double lateFeePlatformSharePercent;

  const LoanFees({
    required this.originationPercent,
    required this.riskBand,
    required this.insurancePremiumPercent,
    required this.insurerSharePercent,
    required this.lenderCommissionPercent,
    required this.lateFeePlatformSharePercent,
  });

  /// A stored percentage: a number (or numeric text) from 0 to 100; anything
  /// else, blank or absent, is 0.
  static double percentOf(dynamic v) {
    final double? d = v is num ? v.toDouble() : double.tryParse('${v ?? ''}'.trim());
    if (d == null || !d.isFinite || d <= 0) return 0.0;
    return d > 100 ? 100.0 : d;
  }

  /// The fees of a new request in [config], for a borrower of [riskBand].
  static LoanFees fromConfig(LendingConfig config, String riskBand) {
    final String band = LoanRisk.bands.contains(riskBand) ? riskBand : 'poor';
    return LoanFees(
      originationPercent: percentOf(config.feePercent),
      riskBand: band,
      insurancePremiumPercent: config.insurancePremiumPercent[band] ?? 0.0,
      insurerSharePercent: config.insurerSharePercent,
      lenderCommissionPercent: config.lenderCommissionPercent,
      lateFeePlatformSharePercent: config.lateFeePlatformSharePercent,
    );
  }

  /// `loan_applications/{id}.fees`, or null when the loan has none.
  static LoanFees? fromMap(dynamic v) {
    if (v is! Map) return null;
    final String band = (v['riskBand'] ?? '').toString();
    return LoanFees(
      originationPercent: percentOf(v['originationPercent']),
      riskBand: LoanRisk.bands.contains(band) ? band : 'poor',
      insurancePremiumPercent: percentOf(v['insurancePremiumPercent']),
      insurerSharePercent: percentOf(v['insurerSharePercent']),
      lenderCommissionPercent: percentOf(v['lenderCommissionPercent']),
      lateFeePlatformSharePercent: percentOf(v['lateFeePlatformSharePercent']),
    );
  }

  Map<String, dynamic> toMap() => {
        'originationPercent': originationPercent,
        'riskBand': riskBand,
        'insurancePremiumPercent': insurancePremiumPercent,
        'insurerSharePercent': insurerSharePercent,
        'lenderCommissionPercent': lenderCommissionPercent,
        'lateFeePlatformSharePercent': lateFeePlatformSharePercent,
      };

  static int _pct(int amount, double percent) => percent <= 0 || amount <= 0 ? 0 : (amount * percent / 100).round();

  /// The pay-out of [principal]: origination = round(principal x % / 100),
  /// premium = round(principal x % / 100), insurer = round(premium x share /
  /// 100), brokerage = premium - insurer; the borrower always receives at
  /// least 1 (the fees are cut, origination first kept).
  LoanDisbursementSplit disbursement(int principal) {
    final int origination = math.min(_pct(principal, originationPercent), math.max(0, principal - 1));
    final int premium = math.min(_pct(principal, insurancePremiumPercent), math.max(0, principal - 1 - origination));
    final int insurer = math.min(_pct(premium, insurerSharePercent), premium);
    return LoanDisbursementSplit(principal: principal, origination: origination, premium: premium, insurer: insurer, brokerage: premium - insurer);
  }

  /// "2", "2.5", "0.125": a percentage without trailing zeros.
  static String label(double percent) {
    final String s = percentOf(percent).toStringAsFixed(4);
    return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
  }
}

/// What a guarantor reads, signs and agrees to (F15,
/// APP-SPEC-F15-LOAN-GUARANTOR).
abstract final class GuarantorNote {
  /// The note when the region's setting is empty (the admin form fills in
  /// the same text).
  static const String defaultText =
      'I, {guarantor}, agree to be the guarantor of the loan of {amount} requested by {borrower} on Spideli Finance. '
      'I understand that if {borrower} does not repay this loan as agreed, Spideli may debit my Spideli Finance wallet to '
      'repay what is still due on it. I have read this note and I sign it freely.';

  /// The note shown and kept (`guarantor.noteText`): [template] (the
  /// region's, else [defaultText]) with its placeholders replaced. F35: the
  /// guarantor signs the region's charge rule too ([chargeRule]): where the
  /// admin's text has `{chargeRules}`, else after the text, a blank line
  /// between.
  static String fill(String template, {required String guarantor, required String borrower, required String amount, String chargeRule = ''}) {
    final String text = (template.trim().isEmpty ? defaultText : template.trim())
        .replaceAll('{guarantor}', guarantor.trim())
        .replaceAll('{borrower}', borrower.trim())
        .replaceAll('{amount}', amount);
    final String rule = chargeRule.trim();
    if (text.contains(rulesPlaceholder)) return text.replaceAll(rulesPlaceholder, rule).trim();
    return rule.isEmpty ? text : '$text\n\n$rule';
  }

  /// Where the admin's note puts the charge rule (F35).
  static const String rulesPlaceholder = '{chargeRules}';

  /// The charge rule's sentences (translation keys; @borrower, @days and
  /// @currency are replaced).
  static const String ruleAutomatic =
      'If @borrower does not pay an instalment within @days days of its due date, Spideli takes it, with its late penalty, from your Finance wallet in @currency.';
  static const String ruleWarnedOneDay = 'You are warned 1 day before.';
  static const String ruleWarnedDays = 'You are warned @days days before.';
  static const String ruleManual = 'If @borrower does not pay an instalment, Spideli may take it, with its late penalty, from your Finance wallet in @currency.';

  /// What the guarantor of [borrower]'s loan in [currency] agrees to (F35):
  /// when [charge] says the admin's daily job takes a late instalment, and
  /// whether they are warned first. Each sentence goes through [tr] (the
  /// app's translation with its parameters); without it, as written.
  static String chargeRule(GuarantorCharge charge, {required String borrower, required String currency, String Function(String key, Map<String, String> params)? tr}) {
    String say(String key, Map<String, String> params) => tr != null ? tr(key, params) : params.entries.fold(key, (s, e) => s.replaceAll('@${e.key}', e.value));
    final String who = borrower.trim();
    if (!charge.autoCharge) return say(ruleManual, {'borrower': who, 'currency': currency});
    final String rule = say(ruleAutomatic, {'borrower': who, 'days': '${charge.chargeAfterDays}', 'currency': currency});
    if (charge.warnDaysBefore <= 0) return rule;
    final String warned = charge.warnDaysBefore == 1 ? say(ruleWarnedOneDay, const {}) : say(ruleWarnedDays, {'days': '${charge.warnDaysBefore}'});
    return '$rule $warned';
  }

  /// A name with its case and extra spaces ignored.
  static String normalized(String name) => name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  /// The typed full name matches the account's ([accountName]), ignoring
  /// case and extra spaces. An account without a name never matches.
  static bool nameMatches(String typed, String accountName) {
    final String account = normalized(accountName);
    return account.isNotEmpty && normalized(typed) == account;
  }

  /// Where the drawn signature is stored.
  static String signaturePath(String loanId, String uid) => 'loan_guarantors/$loanId/$uid/signature.png';
}

// ----------------------------------------------- F35: the guarantor pays

/// When the admin's daily job takes a late instalment from the guarantor's
/// Finance wallet (F35, APP-SPEC-F35-GUARANTOR-PAYS section 2.1:
/// `finance_settings/{regionId}_lending.guarantor`). Off: the job takes
/// nothing (the admin may still charge the guarantor from the loan).
class GuarantorCharge {
  final bool autoCharge;

  /// Days after the due date (an instalment is late [graceDays] after it:
  /// never fewer; 7 when the admin left it blank, 90 at most).
  final int chargeAfterDays;

  /// Days before the charge the guarantor and the borrower are warned
  /// (3 when blank, 0: no warning, 30 at most).
  final int warnDaysBefore;

  const GuarantorCharge({this.autoCharge = false, this.chargeAfterDays = 7, this.warnDaysBefore = 3});

  /// An instalment is late this many days after its due date.
  static const int graceDays = 3;

  /// From the region's `guarantor` map; anything missing or malformed takes
  /// its default.
  static GuarantorCharge parse(Object? raw) {
    final Map m = raw is Map ? raw : const {};
    int? days(Object? v) {
      if (v is num) return v.round();
      final String s = '${v ?? ''}'.trim();
      return s.isEmpty ? null : (int.tryParse(s) ?? double.tryParse(s)?.round());
    }

    return GuarantorCharge(
      autoCharge: m['autoCharge'] == true || '${m['autoCharge']}'.trim().toLowerCase() == 'true',
      chargeAfterDays: (days(m['chargeAfterDays']) ?? 7).clamp(graceDays, 90),
      warnDaysBefore: (days(m['warnDaysBefore']) ?? 3).clamp(0, 30),
    );
  }
}

/// What a borrower owes their guarantor (F35, `loan_guarantor_debts/{loanId}`,
/// written by the admin when the guarantor paid a late instalment): the
/// borrower pays it back; nothing else of it is the app's.
class GuarantorDebt {
  /// The loan's id (the document's).
  final String id;
  final String borrowerId;
  final String guarantorId;
  final String currency;
  final String regionId;

  /// Everything the guarantor paid for the loan.
  final int amount;
  final int repaidAmount;

  /// `owed` or `repaid`.
  final String status;

  /// The posting of the borrower's last payment back (the app's).
  final String lastReimbursementTxId;

  const GuarantorDebt({
    required this.id,
    required this.borrowerId,
    required this.guarantorId,
    required this.currency,
    this.regionId = '',
    required this.amount,
    this.repaidAmount = 0,
    required this.status,
    this.lastReimbursementTxId = '',
  });

  /// Null when there is none.
  static GuarantorDebt? fromMap(Map<String, dynamic>? m, String id) => m == null
      ? null
      : GuarantorDebt(
          id: id,
          borrowerId: m['borrowerId']?.toString() ?? '',
          guarantorId: m['guarantorId']?.toString() ?? '',
          currency: m['currency']?.toString() ?? '',
          regionId: m['regionId']?.toString() ?? '',
          amount: math.max(0, _int(m['amount'])),
          repaidAmount: math.max(0, _int(m['repaidAmount'])),
          status: m['status']?.toString() ?? '',
          lastReimbursementTxId: m['lastReimbursementTxId']?.toString() ?? '',
        );

  bool get isOwed => status == 'owed';
  bool get isRepaid => status == 'repaid';

  /// What is still to pay back (0 once repaid).
  int get owed => isOwed ? math.max(0, amount - repaidAmount) : 0;

  /// The debt as a payment back of [paid] leaves it: `repaid` once it
  /// reaches [amount].
  GuarantorDebt after(int paid) {
    final int repaid = repaidAmount + paid;
    return GuarantorDebt(
      id: id,
      borrowerId: borrowerId,
      guarantorId: guarantorId,
      currency: currency,
      regionId: regionId,
      amount: amount,
      repaidAmount: repaid,
      status: repaid >= amount ? 'repaid' : 'owed',
      lastReimbursementTxId: lastReimbursementTxId,
    );
  }

  /// What [debts] still owe, per currency (nothing for one paid back).
  static Map<String, int> owedByCurrency(Iterable<GuarantorDebt> debts) {
    final out = <String, int>{};
    for (final d in debts) {
      if (d.owed > 0) out[d.currency] = (out[d.currency] ?? 0) + d.owed;
    }
    return out;
  }
}

/// What is late on a loan as the admin's daily job sees it (F35): an
/// instalment is late from the [GuarantorCharge.graceDays]th day after its
/// due date (or once the admin marked it `overdue`), for its unpaid rest
/// with its late penalty. Days are calendar days on the phone, never hours.
abstract final class GuarantorLate {
  /// The day, on the phone, of a schedule date: a Timestamp, a DateTime, ISO
  /// text or milliseconds since 1970; null when it is none of them.
  static DateTime? dayOf(Object? v) {
    final DateTime? at = switch (v) {
      Timestamp t => t.toDate(),
      DateTime d => d,
      num ms when ms.isFinite && ms.abs() <= 8.64e15 => DateTime.fromMillisecondsSinceEpoch(ms.round()),
      String text => DateTime.tryParse(text.trim()),
      _ => null,
    };
    return at == null ? null : _day(at.toLocal());
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// [days] calendar days after the day [d].
  static DateTime _plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

  static bool isLate(Map<String, dynamic> installment, DateTime now) {
    if (installment['status'] == 'paid' || installmentRemaining(installment) <= 0) return false;
    if (installment['status'] == 'overdue') return true;
    final DateTime? due = dayOf(installment['dueDate']);
    return due != null && !_day(now).isBefore(_plus(due, GuarantorCharge.graceDays));
  }

  /// What is overdue now on the schedule [installments].
  static int overdue(List<Map<String, dynamic>> installments, DateTime now) =>
      installments.where((i) => isLate(i, now)).fold(0, (s, i) => s + installmentRemaining(i));

  /// The day the oldest late instalment may be taken from the guarantor:
  /// [charge]'s days after its due date, today once that day has passed (the
  /// job tries again each day). Null when nothing dated is late or when the
  /// region does not charge automatically.
  static DateTime? nextCharge(List<Map<String, dynamic>> installments, GuarantorCharge charge, DateTime now) {
    if (!charge.autoCharge) return null;
    DateTime? oldest;
    for (final i in installments) {
      final DateTime? due = isLate(i, now) ? dayOf(i['dueDate']) : null;
      if (due != null && (oldest == null || due.isBefore(oldest))) oldest = due;
    }
    if (oldest == null) return null;
    final DateTime at = _plus(oldest, charge.chargeAfterDays);
    final DateTime today = _day(now);
    return at.isBefore(today) ? today : at;
  }
}

/// A member's credit score (`credit_scores/{uid}`, spec section 5).
class CreditScore {
  final String userId;
  final int score;
  final String band; // "good" | "fair" | "poor"
  final List<CreditFactor> factors;
  final DateTime? updatedAt;

  const CreditScore({
    required this.userId,
    required this.score,
    required this.band,
    required this.factors,
    this.updatedAt,
  });

  bool get isGood => band == 'good';
  bool get isFair => band == 'fair';
  String get bandLabel => band.isNotEmpty ? '${band[0].toUpperCase()}${band.substring(1)}' : 'Fair';

  static CreditScore fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) => CreditScore(
        userId: m['userId']?.toString() ?? '',
        score: _int(m['score']),
        band: m['band']?.toString() ?? 'fair',
        factors: m['factors'] is List ? (m['factors'] as List).whereType<Map>().map((x) => CreditFactor.fromMap(Map<String, dynamic>.from(x))).toList() : const [],
        updatedAt: toDate(m['updatedAt']),
      );
}

class CreditFactor {
  final String label;
  final String impact; // "positive" | "negative" | "neutral"
  final String detail;

  const CreditFactor({required this.label, required this.impact, required this.detail});

  bool get isPositive => impact == 'positive';

  static CreditFactor fromMap(Map<String, dynamic> m) => CreditFactor(
        label: m['label']?.toString() ?? '',
        impact: m['impact']?.toString() ?? 'neutral',
        detail: m['detail']?.toString() ?? '',
      );
}

/// A request to extend an installment's due date (`loan_extension_requests/{id}`, spec section 8).
class LoanExtensionRequest {
  final String id;
  final String loanId;
  final String borrowerId;
  final int installmentNumber;
  final int requestedDays;
  final String reason;
  final String status; // "requested" | "approved" | "rejected"
  final double extraInterestPercent;
  final DateTime? newDueDate;
  final String? decidedBy;
  final DateTime? decidedAt;
  final DateTime? createdAt;

  const LoanExtensionRequest({
    required this.id,
    required this.loanId,
    required this.borrowerId,
    required this.installmentNumber,
    required this.requestedDays,
    required this.reason,
    required this.status,
    required this.extraInterestPercent,
    required this.newDueDate,
    required this.decidedBy,
    required this.decidedAt,
    required this.createdAt,
  });

  static LoanExtensionRequest fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) => LoanExtensionRequest(
        id: m['id']?.toString() ?? '',
        loanId: m['loanId']?.toString() ?? '',
        borrowerId: m['borrowerId']?.toString() ?? '',
        installmentNumber: _int(m['installmentNumber']),
        requestedDays: _int(m['requestedDays']),
        reason: m['reason']?.toString() ?? '',
        status: m['status']?.toString() ?? 'requested',
        extraInterestPercent: _num(m['extraInterestPercent']),
        newDueDate: toDate(m['newDueDate']),
        decidedBy: m['decidedBy']?.toString(),
        decidedAt: toDate(m['decidedAt']),
        createdAt: toDate(m['createdAt']),
      );
}

/// The vote as it is counted when it closes (and shown while it is open),
/// in whole numbers as the security rules count it: quorum when
/// `cast × 100 ≥ eligible × quorumPercent`, approved when
/// `yes × 100 ≥ cast × approvalPercent`.
class VoteTally {
  final int eligible;
  final int yes;
  final int no;
  final int quorumPercent;
  final int approvalPercent;

  const VoteTally({required this.eligible, required this.yes, required this.no, required this.quorumPercent, required this.approvalPercent});

  int get cast => yes + no;
  int get needed => (eligible * quorumPercent / 100).ceil();
  bool get quorumReached => eligible > 0 && cast * 100 >= eligible * quorumPercent;
  double get approvalShare => cast == 0 ? 0 : yes / cast;
  bool get wouldApprove => quorumReached && yes * 100 >= cast * approvalPercent;

  /// Every eligible member has voted: the vote can close before its end.
  bool get everyoneVoted => eligible > 0 && cast >= eligible;
}

/// One published request of the Loan Centre (`loan_offers/{id}`, F25): the
/// anonymous copy of a loan, which says nothing of its borrower.
class LoanOffer {
  final String id;
  final String visibility;
  final String status;
  final String currency;
  final int amount;
  final int fundedAmount;
  final int durationMonths;
  final String frequency;
  final double interestPercent;
  final String purpose;

  /// The borrower's risk band, '' when the copy has none.
  final String scoreBand;

  /// The region of the loan, whose lending settings apply; '' on a copy made
  /// before it was kept.
  final String regionId;

  /// When the admin published it; null on a copy published before F25.
  final DateTime? publishedAt;
  final DateTime? createdAt;

  /// F38: the terms are the borrower's own, as on the loan ([Loan]):
  /// [interestPercent] is the rate they proposed, a year or, F73, once on
  /// the amount ([interestType], as [Loan.interestType]); [durationChoice]
  /// as [Loan.durationChoice].
  final bool termsChosenByBorrower;
  final int installmentCount;
  final DateTime? finalRepaymentDate;
  final String interestType;
  final Object? durationChoice;

  const LoanOffer({
    required this.id,
    required this.visibility,
    required this.status,
    required this.currency,
    required this.amount,
    required this.durationMonths,
    required this.frequency,
    required this.purpose,
    this.fundedAmount = 0,
    this.interestPercent = 0,
    this.scoreBand = '',
    this.regionId = '',
    this.publishedAt,
    this.createdAt,
    this.termsChosenByBorrower = false,
    this.installmentCount = 0,
    this.finalRepaymentDate,
    this.interestType = BorrowerTerms.interestPerDuration,
    this.durationChoice,
  });

  static LoanOffer fromMap(Map<String, dynamic> m, DateTime? Function(dynamic) toDate) => LoanOffer(
        id: (m['id'] ?? m['loanId'] ?? '').toString(),
        visibility: m['visibility']?.toString() ?? '',
        status: m['status']?.toString() ?? '',
        currency: m['currency']?.toString() ?? '',
        amount: _int(m['amount']),
        fundedAmount: _int(m['fundedAmount']),
        durationMonths: _int(m['durationMonths']),
        frequency: m['repaymentFrequency']?.toString() ?? Frequency.monthly,
        interestPercent: _num(m['interestPercent']),
        purpose: m['purpose']?.toString() ?? 'other',
        scoreBand: m['scoreBand']?.toString().trim().toLowerCase() ?? '',
        regionId: m['regionId']?.toString() ?? '',
        publishedAt: toDate(m['publishedAt']),
        createdAt: toDate(m['createdAt']),
        termsChosenByBorrower: m['termsChosenByBorrower'] == true,
        installmentCount: math.max(0, _int(m['installmentCount'])),
        finalRepaymentDate: toDate(m['finalRepaymentDate']),
        interestType: BorrowerTerms.interestTypeOf(m),
        durationChoice: BorrowerTerms.durationChoiceOf(m),
      );

  bool get isPublished => visibility == 'public' && status == 'funding';

  double get fundingProgress => amount <= 0 ? 0 : (fundedAmount / amount).clamp(0, 1).toDouble();

  /// What the list sorts by.
  DateTime? get listedAt => publishedAt ?? createdAt;

  /// The yearly interest to show: the offer's own, else the one of [cfg], the
  /// lending settings of the offer's own region (what the agreement will use),
  /// when they cover its currency; null when neither is known. F38: the
  /// rate the borrower proposed is the offer's own, 0 included.
  double? annualInterest(LendingConfig? cfg) {
    if (termsChosenByBorrower || interestPercent > 0) return interestPercent;
    return _regionInterest(cfg, regionId, currency);
  }

  /// F38: the installments of an offer with the borrower's terms (at least 1,
  /// whatever is stored).
  int get borrowerInstallments => math.max(1, installmentCount);

  /// F73: the borrower's rate is charged once on the amount.
  bool get oneTimeInterest => termsChosenByBorrower && interestType == BorrowerTerms.interestOneTime;

  /// The Loan Centre's list: the published ones only, the last published
  /// first (a copy without `publishedAt` by its `createdAt`, one without
  /// either last).
  static List<LoanOffer> published(Iterable<LoanOffer> offers) {
    int at(LoanOffer o) => o.listedAt?.microsecondsSinceEpoch ?? -(1 << 52);
    return offers.where((o) => o.isPublished).toList()..sort((a, b) => at(b).compareTo(at(a)));
  }
}

/// What the app offers (the security rules check every one again).
abstract final class LoanActions {
  /// The group is voting on the request. Never a Loan Centre request (F25):
  /// it has no group, so nobody to vote.
  static bool hasVote(Loan l) => l.status == 'voting' && !l.isLoanCentre;

  /// Who may see [l] (F25): a Loan Centre request is its borrower's and its
  /// guarantor's until the admin publishes it, everyone's while it is being
  /// funded, and theirs and its lenders' afterwards. A group's loan is seen
  /// as before (the security rules decide).
  static bool canSee(Loan l, String uid) {
    if (!l.isLoanCentre || l.status == 'funding') return true;
    return uid.isNotEmpty && (uid == l.borrowerId || uid == l.guarantorUserId || l.lenderIds.contains(uid));
  }

  /// The guarantor of a Loan Centre request cannot lend on it (F25): they
  /// would carry the same loan twice. A group's loan is unchanged.
  static bool isBarredGuarantor(Loan l, String uid) => l.isLoanCentre && uid.isNotEmpty && uid == l.guarantorUserId;

  /// [uid] guarantees [l] (they accepted): the admin may take its late
  /// instalments from their Finance wallet (F35). Never its borrower.
  static bool isAcceptedGuarantor(Loan l, String uid) => uid.isNotEmpty && uid != l.borrowerId && uid == l.guarantorUserId && l.isGuarantorAccepted;

  static bool canVote(Loan l, String uid, {required bool alreadyVoted, required DateTime now}) =>
      hasVote(l) &&
      uid != l.borrowerId &&
      l.eligibleVoterIds.contains(uid) &&
      !alreadyVoted &&
      (l.votingEndsAt == null || now.isBefore(l.votingEndsAt!));

  /// The group's voters lend to a group's request; a Loan Centre request has no
  /// voters and is open to every member but the borrower and the guarantor (F25).
  static bool canFund(Loan l, String uid) =>
      l.status == 'funding' &&
      uid.isNotEmpty &&
      uid != l.borrowerId &&
      !isBarredGuarantor(l, uid) &&
      (l.isLoanCentre || l.eligibleVoterIds.contains(uid)) &&
      l.fundingRemaining > 0;

  static bool canAcceptAgreement(Loan l, String uid) => l.status == 'agreement_pending' && uid == l.borrowerId;

  static bool canRepay(Loan l, String uid) => (l.status == 'active' || l.status == 'overdue') && uid == l.borrowerId && l.outstandingAmount > 0;

  /// The borrower may withdraw the request until money is committed, also
  /// while a guarantor has not answered (they may never answer).
  static bool canCancel(Loan l, String uid) => uid == l.borrowerId && const ['guarantor_pending', 'submitted', 'under_review', 'voting'].contains(l.status);

  /// Newest first; a request still being written (no date yet) on top.
  static List<Loan> newestFirst(Iterable<Loan> loans) {
    int at(Loan l) => l.createdAt?.millisecondsSinceEpoch ?? (1 << 62);
    return loans.toList()..sort((a, b) => at(b).compareTo(at(a)));
  }

  /// The voting period is over (a vote without an end date closes when
  /// every eligible member has voted).
  static bool votingEnded(Loan l, DateTime now) => l.votingEndsAt != null && !now.isBefore(l.votingEndsAt!);

  /// Any participant (the borrower or an eligible voter) may close the vote
  /// once it ended or everyone voted: funding or rejected per [VoteTally].
  static bool canCloseVote(Loan l, String uid, {required DateTime now}) {
    if (!hasVote(l) || uid.isEmpty) return false;
    if (uid != l.borrowerId && !l.eligibleVoterIds.contains(uid)) return false;
    final bool all = l.eligibleVoterIds.isNotEmpty && l.votesYes + l.votesNo >= l.eligibleVoterIds.length;
    return votingEnded(l, now) || all;
  }

  /// A lender with a share of the repayments still to collect.
  static bool canCollect(Loan l, String uid, int available) => uid.isNotEmpty && uid != l.borrowerId && l.lenderIds.contains(uid) && available > 0;

  /// What the borrower sees of their guarantor (F15): their answer and, for
  /// a refusal, the reason they gave. Null when the loan has no guarantor.
  static ({String statusLabel, String? declineReason, DateTime? at})? guarantorView(Loan l, DateTime? Function(dynamic) toDate) {
    final g = l.guarantor;
    if (!l.hasGuarantor || g == null) return null;
    final String status = (g['status'] ?? '').toString();
    final String reason = (g['declineReason'] ?? '').toString().trim();
    return (
      statusLabel: switch (status) {
        'accepted' => 'Accepted',
        'declined' => 'Declined',
        _ => 'Waiting for their answer',
      },
      declineReason: status == 'declined' && reason.isNotEmpty ? reason : null,
      at: toDate(g['respondedAt'] ?? g['acceptedAt']),
    );
  }

  static String statusLabel(String? s) => const {
        'guarantor_pending': 'Waiting for the guarantor',
        'submitted': 'Submitted',
        'under_review': 'Under review',
        'voting': 'Members are voting',
        'funding': 'Being funded',
        'agreement_pending': 'Agreement to accept',
        'disbursing': 'Being paid out',
        'active': 'Active',
        'overdue': 'Overdue',
        'repaid': 'Repaid',
        'rejected': 'Not approved',
        'cancelled': 'Cancelled',
        'defaulted': 'In default',
      }[s] ??
      (s ?? '-');

  /// The label of [l]'s status. A Loan Centre request the panel put to the
  /// vote before F25 is under review: nobody votes on it.
  static String labelOf(Loan l) => statusLabel(l.status == 'voting' && l.isLoanCentre ? 'under_review' : l.status);

  /// The steps of a group's loan, for the timeline (rejected / cancelled end it early).
  static const List<String> steps = ['submitted', 'under_review', 'voting', 'funding', 'agreement_pending', 'disbursing', 'active', 'repaid'];

  /// The steps of a Loan Centre loan (F25): no vote. "Loan review" reads
  /// "Review" ("Review" alone is a customer's review of a store).
  static const List<String> loanCentreSteps = ['Guarantor', 'Loan review', 'Published', 'Funded', 'Active'];

  /// The step of [loanCentreSteps] a status is at; -1 for one that ended the
  /// request (rejected, cancelled).
  static int loanCentreStep(String status) => switch (status) {
        'guarantor_pending' => 0,
        'submitted' || 'under_review' || 'voting' => 1,
        'funding' => 2,
        'agreement_pending' || 'disbursing' => 3,
        'active' || 'overdue' || 'defaulted' || 'repaid' => 4,
        _ => -1,
      };

  /// The timeline of [l]: the labels of its steps (translation keys) and
  /// the one it is at. "overdue" is the active step running late;
  /// "defaulted" ended after the pay-out.
  static ({List<String> labels, int current}) timeline(Loan l) => l.isLoanCentre
      ? (labels: loanCentreSteps, current: loanCentreStep(l.status))
      : (
          labels: [for (final s in steps) statusLabel(s)],
          current: steps.indexOf(l.status == 'overdue' || l.status == 'defaulted' ? 'active' : l.status),
        );

  static String installmentLabel(String? s) => const {
        'upcoming': 'Upcoming',
        'due': 'Due',
        'paid': 'Paid',
        'partially_paid': 'Partly paid',
        'overdue': 'Overdue',
      }[s] ??
      (s ?? '-');
}

/// The next unpaid installment of the schedule (`loan_schedules/{loanId}.installments`).
Map<String, dynamic>? nextInstallment(List<Map<String, dynamic>> installments) {
  for (final i in installments) {
    if (i['status'] != 'paid') return i;
  }
  return null;
}

/// An installment's amount due: its amount with any penalty the admin added.
int installmentDue(Map<String, dynamic> i) => i['amountDue'] != null ? _int(i['amountDue']) : _int(i['amount']) + _int(i['penalty']);

/// What is left to pay on an installment: its amount due (with any
/// penalty the admin added) less what was already paid on it.
int installmentRemaining(Map<String, dynamic> i) => math.max(0, installmentDue(i) - _int(i['paidAmount']));

// --------------------------------------------------------------- lenders

/// A lender's share of the repayments: each of their fundings
/// (`loan_fundings/{loanId}_{uid}_{n}`) entitles them to
/// `floor(repaid × lent / amount) − collected`, collected by the lender
/// into their wallet (`loan_lender_payout`).
abstract final class LenderShare {
  /// What one funding of [lent] can collect now. Integer arithmetic on big
  /// numbers, rounded down: the loan account never pays out more than it
  /// received.
  static int due({required int repaid, required int lent, required int loanAmount, required int collected}) {
    if (loanAmount <= 0 || lent <= 0 || repaid <= 0) return 0;
    final int share = (BigInt.from(repaid) * BigInt.from(lent) ~/ BigInt.from(loanAmount)).toInt();
    return math.max(0, share - math.max(0, collected));
  }

  static bool _counts(Map<String, dynamic> f) => (f['status'] ?? 'succeeded') == 'succeeded';

  static int _floorShare(int value, int lent, int principal) =>
      principal <= 0 || lent <= 0 || value <= 0 ? 0 : (BigInt.from(value) * BigInt.from(lent) ~/ BigInt.from(principal)).toInt();

  static int _floorPct(int value, double percent) => percent <= 0 || value <= 0 ? 0 : (value * percent / 100).floor();

  /// Whether collecting on [l] withholds anything (F18): it needs the
  /// schedule to know the interest and late fees repaid so far.
  static bool withholds(Loan l) => (l.fees?.lenderCommissionPercent ?? 0) > 0 || (l.fees?.lateFeePlatformSharePercent ?? 0) > 0;

  /// One funding's share of the repayments so far (F18, spec section 4),
  /// cumulative, and what is new: Spideli's commission on the interest and
  /// its share of the late fees are withheld; a loan without fees pays the
  /// whole share ([LenderParts.gross]) as before. [installments] is the
  /// loan's schedule (needed only when [withholds]).
  static LenderParts parts(Loan l, Map<String, dynamic> funding, {List<Map<String, dynamic>>? installments}) {
    final int lent = _int(funding['amount']);
    final int gross = _floorShare(l.repaidAmount, lent, l.amount);
    final fees = l.fees;
    int interest = 0, penalty = 0, commission = 0, lateShare = 0;
    if (fees != null && withholds(l)) {
      final covered = LoanCoverage.covered(installments ?? const [], l.repaidAmount);
      interest = _floorShare(covered.interest, lent, l.amount);
      penalty = _floorShare(covered.penalty, lent, l.amount);
      commission = _floorPct(interest, fees.lenderCommissionPercent);
      lateShare = _floorPct(penalty, fees.lateFeePlatformSharePercent);
    }
    return LenderParts(
      gross: gross,
      interest: interest,
      penalty: penalty,
      commission: commission,
      lateShare: lateShare,
      collected: _int(funding['collected']),
      commissionWithheld: _int(funding['commissionWithheld']),
      lateFeeWithheld: _int(funding['lateFeeWithheld']),
    );
  }

  /// (funding id, amount) of each funding with something to collect (what
  /// the lender receives, after what Spideli withholds).
  static List<(String, int)> collectable(Loan l, List<Map<String, dynamic>> fundings, {List<Map<String, dynamic>>? installments}) => [
        for (final f in fundings)
          if (_counts(f) && (f['id'] ?? '').toString().isNotEmpty)
            if (parts(l, f, installments: installments).payNow case final int d when d > 0) (f['id'].toString(), d),
      ];

  static int available(Loan l, List<Map<String, dynamic>> fundings, {List<Map<String, dynamic>>? installments}) =>
      collectable(l, fundings, installments: installments).fold(0, (s, c) => s + c.$2);

  /// What Spideli has withheld from these fundings so far (commission and
  /// late fee share).
  static int withheld(List<Map<String, dynamic>> fundings) =>
      fundings.where(_counts).fold(0, (s, f) => s + _int(f['commissionWithheld']) + _int(f['lateFeeWithheld']));

  static int lent(List<Map<String, dynamic>> fundings) => fundings.where(_counts).fold(0, (s, f) => s + _int(f['amount']));

  static int collected(List<Map<String, dynamic>> fundings) => fundings.where(_counts).fold(0, (s, f) => s + _int(f['collected']));
}

/// A funding's cumulative share of a loan's repayments (F18, spec section 4)
/// and what is new since the last collect.
class LenderParts {
  /// floor(repaid x lent / principal): the whole share.
  final int gross;

  /// The interest and late fees in it.
  final int interest;
  final int penalty;

  /// Spideli's commission on [interest] and its share of [penalty].
  final int commission;
  final int lateShare;

  /// What was paid / withheld so far (`loan_fundings` fields).
  final int collected;
  final int commissionWithheld;
  final int lateFeeWithheld;

  const LenderParts({
    required this.gross,
    required this.interest,
    required this.penalty,
    required this.commission,
    required this.lateShare,
    required this.collected,
    required this.commissionWithheld,
    required this.lateFeeWithheld,
  });

  /// What Spideli takes, counting what it already withheld: a late fee added
  /// later to a part-paid installment turns repaid interest into late fee,
  /// so the commission due can fall below what was withheld; that is never
  /// handed back here, and never paid out twice.
  int get _commissionTaken => math.max(commission, commissionWithheld);
  int get _lateTaken => math.max(lateShare, lateFeeWithheld);

  /// What is left of the share to pay or withhold: everything planned stays
  /// within [gross] (the security rules refuse anything beyond it).
  int get _room => math.max(0, gross - collected - commissionWithheld - lateFeeWithheld);

  /// What the lender receives in all: the share less what Spideli withholds.
  int get net => math.max(0, gross - _commissionTaken - _lateTaken);

  int get commissionNow => math.min(math.max(0, commission - commissionWithheld), _room);
  int get lateNow => math.min(math.max(0, lateShare - lateFeeWithheld), _room - commissionNow);
  int get payNow => math.min(math.max(0, net - collected), _room - commissionNow - lateNow);

  /// Settled: everything of the share is paid or withheld.
  bool get settled => collected + commissionWithheld + lateFeeWithheld >= gross;
}

/// The interest and late fees the repayments have covered (F18, spec
/// section 4): repayments fill the installments in order, and inside each
/// its late fee first, then its interest, then its principal.
abstract final class LoanCoverage {
  static ({int interest, int penalty}) covered(List<Map<String, dynamic>> installments, int repaid) {
    final sorted = [...installments]..sort((a, b) => _int(a['number']).compareTo(_int(b['number'])));
    int left = math.max(0, repaid), interest = 0, penalty = 0;
    for (final i in sorted) {
      if (left <= 0) break;
      final int p = math.min(left, math.max(0, _int(i['penalty'])));
      left -= p;
      penalty += p;
      final int n = math.min(left, math.max(0, _int(i['interest'])));
      left -= n;
      interest += n;
      left -= math.min(left, math.max(0, _int(i['principal'])));
    }
    return (interest: interest, penalty: penalty);
  }
}

// ---------------------------------------------------------------- checks

/// Why a step cannot be written, as a `FinanceException` reason (null when
/// it can). Mirrors the security rules so the user hears why.
abstract final class LoanChecks {
  /// Whether a new request must name a guarantor (client point 41, F41). In
  /// the Loan Centre ([isPublic]): always (F41 §1, re-sent 23 Dec 2026: the
  /// admin approves a Loan Centre loan only once its guarantor has accepted,
  /// so a request without one could never be approved), whatever the
  /// region's `loanCentre.guarantorRequired` says. In a Professional or an
  /// Association tontine: never ([sponsorAnswers]). In a Group tontine (any
  /// other type, or none on an older tontine): [groupSetting], the tontine's
  /// region's `finance_settings/{region}_tontines` `group.guarantorRequired`
  /// (missing = true) once read, else required. The form and the request
  /// both ask here, so the form never hides a field the request then misses.
  static bool guarantorRequired(LendingConfig config, {required bool isPublic, String? tontineType, bool? groupSetting}) {
    if (isPublic) return true;
    if (sponsorAnswers(tontineType)) return false;
    // A type this app does not know asks for one, as a Group tontine does.
    return groupSetting ?? config.groupGuarantorRequired;
  }

  /// F41: a Professional or an Association tontine asks for no guarantor:
  /// its sponsor (the company, the association) answers for its loans.
  static bool sponsorAnswers(String? tontineType) {
    final String type = (tontineType ?? '').trim();
    return type == 'professional' || type == 'association';
  }

  /// Client point 41: why a request in a Professional tontine is refused
  /// because of the member's [salary] (`member_salaries`): none, or not
  /// confirmed yet by the tontine's administrator, or in another currency
  /// than the request's. Null: the cap is [MemberSalary.loanCap].
  static String? salaryProblem(MemberSalary? salary, String currency) {
    if (salary == null || !salary.isConfirmed || salary.monthlySalary <= 0) return 'salary_not_confirmed';
    if (salary.currency != currency) return 'salary_currency_mismatch';
    return null;
  }

  /// F38: with [terms] (the borrower chose them) the request is checked
  /// against the region's limits ([BorrowerTerms.problem], on [now]) and
  /// [durationMonths] and [frequency] are not asked; without, they are one
  /// of the region's durations and frequencies, as before.
  static String? apply({
    required LendingConfig config,
    required String uid,
    required List<String> memberIds,
    required int amount,
    required String currency,
    int durationMonths = 0,
    String frequency = '',
    required bool restricted,
    int? salaryCap,
    bool guarantorRequired = false,
    String? guarantorUserId,
    bool isPublic = false,
    bool owesGuarantor = false,
    BorrowerLoanTerms? terms,
    DateTime? now,
  }) {
    if (restricted) return restriction(owesGuarantor: owesGuarantor);
    if (!isPublic) {
      if (uid.isEmpty || !memberIds.contains(uid)) return 'permission_denied';
      if (LoanPlans.voters(memberIds, uid).isEmpty) return 'loan_no_voters';
    }
    if (!config.currencies.contains(currency)) return 'state_changed';
    if (terms != null) {
      final String? problem = config.borrowerTerms.problem(terms, now ?? DateTime.now(), sending: true);
      if (problem != null) return problem;
    } else if (!config.durationsMonths.contains(durationMonths) || !config.repaymentFrequencies.contains(frequency)) {
      return 'state_changed';
    }
    final int? max = isPublic && config.loanCentreMaxAmount.containsKey(currency) ? config.loanCentreMaxAmount[currency] : config.maxFor(currency);
    if (amount < config.minFor(currency) || (max != null && amount > max)) return 'amount_out_of_range';
    if (salaryCap != null && salaryCap > 0 && amount > salaryCap) return 'salary_cap_exceeded';
    if (guarantorRequired && (guarantorUserId == null || guarantorUserId.trim().isEmpty)) return 'guarantor_required';
    if (guarantorUserId != null && guarantorUserId == uid) return 'invite_self';
    return null;
  }

  /// Why the admin's restriction refuses a loan step (apply, vote, lend,
  /// accept the agreement). F35: set because a guarantor paid for the user
  /// ([owesGuarantor]), they pay them back first.
  static String restriction({bool owesGuarantor = false}) => owesGuarantor ? 'guarantor_debt_owed' : 'finance_restricted';

  static String? vote(Loan l, String uid, {required DateTime now, required bool restricted, bool owesGuarantor = false}) {
    if (restricted) return restriction(owesGuarantor: owesGuarantor);
    return LoanActions.canVote(l, uid, alreadyVoted: false, now: now) ? null : 'state_changed';
  }

  static String? closeVote(Loan l, String uid, {required DateTime now}) => LoanActions.canCloseVote(l, uid, now: now) ? null : 'state_changed';

  /// [walletBalance] is null for a gateway payment.
  static String? fund(Loan l, String uid, int amount, {required bool restricted, bool owesGuarantor = false, int? walletBalance}) {
    if (restricted) return restriction(owesGuarantor: owesGuarantor);
    if (l.status == 'funding' && LoanActions.isBarredGuarantor(l, uid)) return 'guarantor_cannot_lend';
    if (!LoanActions.canFund(l, uid)) return 'state_changed';
    if (amount <= 0 || amount > l.fundingRemaining) return 'amount_out_of_range';
    if (walletBalance != null && walletBalance < amount) return 'insufficient_funds';
    return null;
  }

  static String? accept(Loan l, String uid, Map<String, dynamic>? agreement, int version, {required bool restricted, bool owesGuarantor = false, required int loanBalance}) {
    if (restricted) return restriction(owesGuarantor: owesGuarantor);
    if (!LoanActions.canAcceptAgreement(l, uid) || agreement == null || agreement['acceptedAt'] != null) return 'state_changed';
    if (_int(agreement['version']) != version) return 'agreement_outdated';
    if (l.fundedAmount <= 0 || l.fundedAmount < l.amount || loanBalance < l.fundedAmount) return 'state_changed';
    return null;
  }

  /// [walletBalance] is null for a gateway payment.
  static String? repay(Loan l, String uid, int amount, {int? walletBalance}) {
    if (!LoanActions.canRepay(l, uid)) return 'state_changed';
    if (amount <= 0 || amount > l.outstandingAmount) return 'amount_out_of_range';
    if (walletBalance != null && walletBalance < amount) return 'insufficient_funds';
    return null;
  }

  static String? cancel(Loan l, String uid) => LoanActions.canCancel(l, uid) ? null : 'state_changed';

  /// The borrower pays their guarantor back [amount] of [debt] (F35): their
  /// own debt, while it is owed, more than 0 and at most what is owed. The
  /// wallet is checked apart ([reimbursementWallet]).
  static String? reimburseGuarantor(GuarantorDebt? debt, String uid, int amount) {
    if (debt == null) return 'state_changed';
    if (uid.isEmpty || debt.borrowerId != uid) return 'permission_denied';
    if (!debt.isOwed || debt.owed <= 0) return 'guarantor_debt_repaid';
    if (amount <= 0 || amount > debt.owed) return 'amount_out_of_range';
    return null;
  }

  /// The wallet that pays a guarantor back (F35, `wallet_{uid}_{CUR}`): the
  /// borrower's own, active, in the debt's [currency], holding [amount].
  static String? reimbursementWallet(Map<String, dynamic>? wallet, {required String uid, required String currency, required int amount}) =>
      TontineWrites.penaltyWalletBlocker(wallet, uid: uid, currency: currency, amount: amount);

  /// Only the invited guarantor answers, once, while the request waits for them
  /// (the borrower may have withdrawn it since).
  static String? respondGuarantor(Loan l, String uid) {
    if (l.guarantorUserId != uid) return 'permission_denied';
    return l.status == 'guarantor_pending' && l.isGuarantorPending ? null : 'state_changed';
  }
}

// ----------------------------------------------------------------- plans

/// The writes of each member step, as data (pure; applied in one batch or
/// transaction by FinanceLendingService). Ids are deterministic so a retry
/// can never write twice: `loan_votes/{loanId}_{uid}`,
/// `loan_fundings/{loanId}_{uid}_{n}`, `loan_repayments/{loanId}_{requestKey}`,
/// `loan_disbursements/{loanId}`, `loan_agreements/{loanId}`,
/// `loan_schedules/{loanId}`, `loan_extension_requests/{id}`; the loan's
/// money sits in `loan_{loanId}`.
abstract final class LoanPlans {
  static Object get _now => FieldValue.serverTimestamp();

  static String _loan(String id) => 'loan_applications/$id';

  /// Who votes on (and may fund) a request: the group's members but the borrower.
  static List<String> voters(List<String> memberIds, String borrowerId) => [
        for (final m in memberIds.toSet())
          if (m.isNotEmpty && m != borrowerId) m,
      ];

  static String voteId(String loanId, String uid) => '${loanId}_$uid';

  static String fundingId(String loanId, String uid, int n) => '${loanId}_${uid}_$n';

  static String repaymentId(String loanId, String requestKey) => '${loanId}_$requestKey';

  static String extensionId(String loanId, int installmentNumber) => '${loanId}_$installmentNumber';

  /// A new request in [groupId] (a tontine the borrower belongs to) or Loan Centre (visibility: "public").
  ///
  /// F38: with [terms] (the borrower chose them, where the region allows it)
  /// the request carries `termsChosenByBorrower`, `installmentCount` and
  /// `finalRepaymentDate` (the end of the chosen day on the phone), its
  /// `interestPercent` is the rate they proposed, its `repaymentFrequency`
  /// is [BorrowerTerms.frequency] and its `durationMonths` the months from
  /// [now] to that day, a month begun counting as one; F73: its
  /// `interestType` and `durationChoice` are the terms'
  /// ([BorrowerLoanTerms.interestType], [BorrowerLoanTerms.durationChoice];
  /// a listed duration ends that many months after [now]). Without [terms],
  /// nothing of this is written: [durationMonths] and [repaymentFrequency]
  /// are the region's, as before.
  static List<FinanceWrite> apply({
    required String loanId,
    required String uid,
    required String groupId,
    required String groupName,
    required List<String> memberIds,
    required int amount,
    required String currency,
    required String purpose,
    int durationMonths = 0,
    String repaymentFrequency = '',
    required String description,
    String visibility = 'group',
    bool anonymous = true,
    double interestPercent = 0.0,
    int? salaryCap,
    String? guarantorUserId,
    String? liablePartyId,
    String? scoreBand,
    LoanFees? fees,
    BorrowerLoanTerms? terms,
    DateTime? now,
  }) {
    final bool hasGuarantor = guarantorUserId != null && guarantorUserId.isNotEmpty;
    final String initialStatus = hasGuarantor ? 'guarantor_pending' : 'submitted';
    return [
      FinanceWrite(_loan(loanId), 'create', {
        'id': loanId,
        'borrowerId': uid,
        'groupId': groupId,
        'groupName': groupName,
        'visibility': visibility,
        'anonymous': anonymous,
        'interestPercent': terms?.interestPercent ?? interestPercent,
        if (salaryCap != null) 'salaryCap': salaryCap,
        if (hasGuarantor)
          'guarantor': {
            'userId': guarantorUserId,
            'status': 'invited',
            'invitedAt': _now,
          },
        if (liablePartyId != null && liablePartyId.isNotEmpty) 'liablePartyId': liablePartyId,
        if (scoreBand != null && scoreBand.isNotEmpty) 'scoreBand': scoreBand,
        // Spideli's fees, fixed for the loan's life (F18).
        'fees': ?fees?.toMap(),
        'status': initialStatus,
        'currency': currency,
        'amount': amount,
        'fundedAmount': 0,
        'outstandingAmount': 0,
        'repaidAmount': 0,
        'durationMonths': terms == null ? durationMonths : LoanCalculator.monthsUntil(now ?? DateTime.now(), terms.finalDate),
        'repaymentFrequency': terms == null ? repaymentFrequency : BorrowerTerms.frequency,
        if (terms != null) ...{
          'termsChosenByBorrower': true,
          'installmentCount': terms.installmentCount,
          'finalRepaymentDate': Timestamp.fromDate(terms.finalRepaymentDate),
          // F73: how the rate is charged and the duration picked, in
          // English (the months of a listed one, or 'custom'); F73-6:
          // neither where the region offers only F38's terms.
          'interestType': ?terms.storedInterestType,
          'durationChoice': ?terms.durationChoice,
        },
        'purpose': purpose,
        'description': description,
        'eligibleVoterIds': voters(memberIds, uid),
        'lenderIds': <String>[],
        'votes': {'yes': 0, 'no': 0},
        'documents': <Map<String, dynamic>>[],
        'createdAt': _now,
        'updatedAt': _now,
      }),
    ];
  }

  /// The anonymous copy of [l] (`loan_offers/{id}`, spec section 4): no
  /// borrower id or name. It is written apart from the loan's
  /// steps, whole, from the loan as it now is: only for display, so a loan
  /// without a copy (requested before copies existed) never stops a vote or
  /// a payment, and each step repairs it.
  static Map<String, dynamic> offerCopy(Loan l) => {
        'loanId': l.id,
        'groupId': l.groupId,
        'visibility': l.visibility,
        ..._offerRegion(l),
        'amount': l.amount,
        'currency': l.currency,
        'durationMonths': l.durationMonths,
        'repaymentFrequency': l.frequency,
        'interestPercent': l.interestPercent,
        // F38: the borrower's own terms, as on the loan, so that voters and
        // lenders see them; nothing on any other loan.
        if (l.termsChosenByBorrower) ...{
          'termsChosenByBorrower': true,
          'installmentCount': l.installmentCount,
          if (l.finalRepaymentDate != null) 'finalRepaymentDate': Timestamp.fromDate(l.finalRepaymentDate!),
          // F73: as on the loan (a loan of the 22 Dec 2026 test builds:
          // its interestMode, as interestType; no duration picked). F73-6:
          // a request that keeps neither (F38 alone) gets neither here.
          if (l.durationChoice != null || l.oneTimeInterest) 'interestType': l.interestType,
          'durationChoice': ?l.durationChoice,
        },
        'purpose': l.purpose,
        // A Loan Centre lender is shown the band the request was made with (F18).
        'scoreBand': l.scoreBand ?? (l.isLoanCentre ? l.fees?.riskBand : null) ?? 'fair',
        'status': l.status,
        'fundedAmount': l.fundedAmount,
        'votes': {'yes': l.votesYes, 'no': l.votesNo},
        'votingEndsAt': l.votingEndsAt == null ? null : Timestamp.fromDate(l.votingEndsAt!),
        'createdAt': l.createdAt == null ? _now : Timestamp.fromDate(l.createdAt!),
        'updatedAt': _now,
      };

  /// The loan's own region on its copy: its lending settings give the interest
  /// shown. A loan that names none (an older one) leaves the copy without it.
  static Map<String, dynamic> _offerRegion(Loan l) => {if (l.regionId.isNotEmpty) 'regionId': l.regionId};

  /// The write that brings `loan_offers/{id}` up to date with [l] after one of
  /// the app's steps. A group's loan, or a Loan Centre request the admin has
  /// not published: the whole copy, merged. Once published (F25) the copy is the
  /// admin's: only what the app's own steps change is updated, so the app
  /// never sets `funding` (a lender's step never changes it) nor
  /// `publishedAt`, and a copy that is not there is not made again. Each of
  /// them carries the loan's region, which a copy the panel made may lack.
  static FinanceWrite offerSync(Loan l) {
    final String path = 'loan_offers/${l.id}';
    if (!l.isLoanCentre) return FinanceWrite(path, 'merge', offerCopy(l));
    if (l.status == 'funding') return FinanceWrite(path, 'update', {..._offerRegion(l), 'fundedAmount': l.fundedAmount, 'updatedAt': _now});
    if (LoanActions.loanCentreStep(l.status) > LoanActions.loanCentreStep('funding')) {
      return FinanceWrite(path, 'update', {..._offerRegion(l), 'status': l.status, 'fundedAmount': l.fundedAmount, 'updatedAt': _now});
    }
    return FinanceWrite(path, 'merge', offerCopy(l));
  }

  /// A supporting document already uploaded to [storagePath]
  /// (`loan_documents/{uid}/{loanId}/…`).
  static List<FinanceWrite> addDocument(String loanId, {required String name, required String storagePath}) => [
        FinanceWrite(_loan(loanId), 'update', {
          'documents': FieldValue.arrayUnion([
            {'name': name, 'storagePath': storagePath},
          ]),
          'updatedAt': _now,
        }),
      ];

  /// One vote (create-only) and its count in both application and anonymous offer.
  static List<FinanceWrite> vote(Loan l, String uid, {required bool approve, String comment = ''}) => [
        FinanceWrite('loan_votes/${voteId(l.id, uid)}', 'create', {
          'loanId': l.id,
          'voterId': uid,
          'approve': approve,
          'comment': comment,
          'at': _now,
        }),
        FinanceWrite(_loan(l.id), 'update', {
          approve ? 'votes.yes' : 'votes.no': FieldValue.increment(1),
          'updatedAt': _now,
        }),
      ];

  /// Closes the vote: `funding` with the quorum and the approval, else
  /// `rejected` (`reason: "vote"`).
  static ({String status, List<FinanceWrite> writes}) closeVote(Loan l, {required int quorumPercent, required int approvalPercent}) {
    final tally = VoteTally(eligible: l.eligibleVoterIds.length, yes: l.votesYes, no: l.votesNo, quorumPercent: quorumPercent, approvalPercent: approvalPercent);
    final String status = tally.wouldApprove ? 'funding' : 'rejected';
    return (
      status: status,
      writes: [
        FinanceWrite(_loan(l.id), 'update', {
          'status': status,
          if (status == 'rejected') 'reason': 'vote',
          'votingClosedAt': _now,
          'updatedAt': _now,
        }),
      ],
    );
  }

  /// Guarantor accepts or declines being a guarantor for a loan (spec section 4).
  /// An acceptance keeps the note signed (F15, [acceptGuarantor]).
  static List<FinanceWrite> respondGuarantor(String loanId, String uid, bool accept) => [
        FinanceWrite(_loan(loanId), 'update', {
          'guarantor.status': accept ? 'accepted' : 'declined',
          if (accept) 'guarantor.acceptedAt': _now,
          'guarantor.respondedAt': _now,
          'status': accept ? 'submitted' : 'rejected',
          if (!accept) 'reason': 'guarantor_declined',
          'updatedAt': _now,
        }),
      ];

  /// The invited guarantor accepts (F15): the exact note shown ([noteText],
  /// placeholders replaced), the full name typed and the drawn signature
  /// (already uploaded to [GuarantorNote.signaturePath]); the request moves on
  /// (`submitted`), as before.
  static List<FinanceWrite> acceptGuarantor(String loanId, String uid, {required String noteText, required String signatureName}) => [
        FinanceWrite(_loan(loanId), 'update', {
          'guarantor.status': 'accepted',
          'guarantor.acceptedAt': _now,
          'guarantor.respondedAt': _now,
          'guarantor.noteText': noteText,
          'guarantor.signatureName': signatureName.trim(),
          'guarantor.signaturePath': GuarantorNote.signaturePath(loanId, uid),
          'status': 'submitted',
          'updatedAt': _now,
        }),
      ];

  /// The invited guarantor declines, with an optional [reason] (F15): the
  /// request ends (`rejected`, `guarantor_declined`) and the borrower is told.
  static List<FinanceWrite> declineGuarantor(String loanId, {String reason = ''}) => [
        FinanceWrite(_loan(loanId), 'update', {
          'guarantor.status': 'declined',
          'guarantor.respondedAt': _now,
          if (reason.trim().isNotEmpty) 'guarantor.declineReason': reason.trim(),
          'status': 'rejected',
          'reason': 'guarantor_declined',
          'updatedAt': _now,
        }),
      ];

  /// Borrower requests a deadline extension for an installment (spec section 8).
  static List<FinanceWrite> requestExtension({
    required String extensionId,
    required String loanId,
    required String borrowerId,
    required int installmentNumber,
    required int requestedDays,
    required String reason,
    double extraInterestPercent = 0.0,
  }) =>
      [
        FinanceWrite('loan_extension_requests/$extensionId', 'create', {
          'id': extensionId,
          'loanId': loanId,
          'borrowerId': borrowerId,
          'installmentNumber': installmentNumber,
          'requestedDays': requestedDays,
          'reason': reason,
          'status': 'requested',
          'extraInterestPercent': extraInterestPercent,
          'newDueDate': null,
          'decidedBy': null,
          'decidedAt': null,
          'createdAt': _now,
        }),
      ];

  /// The agreement the last funder issues (version 1): the terms of
  /// `finance_settings/{regionId}_lending` and the installments of [LoanCalculator]
  /// (amounts only: the dates are set at the pay-out).
  ///
  /// F38, a loan with the borrower's terms: the rate is the loan's own (the
  /// one the borrower proposed), never the region's; the method stays the
  /// region's. Its `installmentCount` installments are worked out from [now]
  /// to its `finalRepaymentDate` ([LoanCalculator.custom], with the region's
  /// `minDaysBetween`: a funding that ends late counts the days the schedule
  /// will really take). Client point 73: a loan whose rate is charged once
  /// ([Loan.oneTimeInterest]) has that interest whatever the days, and the
  /// agreement keeps its `interestType` (F73); `annualInterestPercent` stays the
  /// loan's rate (the rules compare them).
  static Map<String, dynamic> agreement(Loan l, LendingConfig cfg, DateTime now) {
    final bool own = l.termsChosenByBorrower;
    final LoanEstimate e = own
        ? LoanCalculator.custom(
            principal: l.amount,
            count: l.borrowerInstallments,
            start: now,
            finalDate: l.finalRepaymentDate ?? now,
            minDaysBetween: cfg.borrowerTerms.minDaysBetween,
            method: cfg.interestMethod,
            annualPercent: l.interestPercent,
            feePercent: cfg.feePercent,
            oneTime: l.oneTimeInterest,
          )
        : LoanCalculator.estimate(
            principal: l.amount,
            months: l.durationMonths,
            frequency: l.frequency,
            method: cfg.interestMethod,
            annualPercent: cfg.annualInterestPercent,
            feePercent: cfg.feePercent,
            firstDue: Frequency.next(now, l.frequency),
          );
    // The fee is taken from the pay-out: never all of it. A loan with its own
    // fees (F18) keeps the origination fee it was requested with.
    final int fee = l.fees != null ? l.fees!.disbursement(l.amount).origination : math.min(e.fee, math.max(0, l.amount - 1));
    return {
      'loanId': l.id,
      'borrowerId': l.borrowerId,
      'version': 1,
      'principal': l.amount,
      'currency': l.currency,
      'interestMethod': cfg.interestMethod,
      'annualInterestPercent': own ? l.interestPercent : cfg.annualInterestPercent,
      // F73: only on a loan that carries F73's fields, as its Loan Centre
      // copy: a loan of F38 alone keeps the agreement of before F73 (rules
      // without F73 refuse the field; the draft reads it missing as
      // 'per_duration'). 24 Dec 2026, after the emulator's F73-6.
      if (own && (l.durationChoice != null || l.oneTimeInterest)) 'interestType': l.interestType,
      'fee': fee,
      'totalRepayable': e.totalRepaid,
      'latePenaltyPercent': cfg.latePenaltyPercent,
      'durationMonths': l.durationMonths,
      'repaymentFrequency': own ? BorrowerTerms.frequency : l.frequency,
      'terms': cfg.agreementTerms,
      'installments': [
        for (final i in e.installments) {'number': i.number, 'amount': i.total, 'principal': i.principal, 'interest': i.interest},
      ],
      'createdAt': _now,
      'acceptedAt': null,
    };
  }

  /// A lender funds [amount]: posting `wallet | platform → loan_{loanId}`
  /// (`loan_funding`), `loan_fundings/{loanId}_{uid}_{n}`, `fundedAmount`
  /// and `lenderIds`. The last funder also sets `agreement_pending` and
  /// creates the agreement ([agreement], required then).
  static FinancePosting fund({
    required Loan loan,
    required String uid,
    required int amount,
    required int n,
    required String requestKey,
    required FinanceFunding funding,
    required String walletId,
    Map<String, dynamic>? fundingSource,
    required bool loanAccountExists,
    Map<String, dynamic>? agreement,
    String? txId,
    String? reference,
  }) {
    final String id = fundingId(loan.id, uid, n);
    final String account = FinanceLedger.loanAccountId(loan.id);
    final bool last = loan.fundedAmount + amount >= loan.amount;
    assert(!last || agreement != null, 'the last funder issues the agreement');
    final posting = FinanceLedger.plan(
      type: 'loan_funding',
      currency: loan.currency,
      // The wallet, or the pocket [walletId] names (F17); a gateway pays into the loan directly.
      from: funding.isWalletMoney ? walletId : FinanceLedger.platformId(loan.currency),
      to: account,
      amount: amount,
      newAccounts: loanAccountExists ? const {} : {account: FinanceLedger.poolFields('loan', loan.id, loan.currency)},
      userIds: [uid],
      sourceKind: 'loan_fundings',
      sourceId: id,
      createdBy: uid,
      funding: funding,
      description: 'Loan funding',
      txId: txId,
      reference: reference,
    );
    return FinancePosting(posting.txId, posting.reference, [
      ...posting.writes,
      FinanceWrite('loan_fundings/$id', 'create', {
        'id': id,
        'loanId': loan.id,
        'lenderId': uid,
        'borrowerId': loan.borrowerId,
        'amount': amount,
        'currency': loan.currency,
        'status': 'succeeded',
        'funding': funding.kind,
        'fundingSource': ?fundingSource,
        'reference': posting.reference,
        'txId': posting.txId,
        'requestKey': requestKey,
        'collected': 0,
        'createdAt': _now,
      }),
      FinanceWrite(_loan(loan.id), 'update', {
        'fundedAmount': loan.fundedAmount + amount,
        'lenderIds': FieldValue.arrayUnion([uid]),
        if (last) 'status': 'agreement_pending',
        if (last) 'fundedAt': _now,
        'updatedAt': _now,
      }),
      if (last && agreement != null) FinanceWrite('loan_agreements/${loan.id}', 'create', agreement),
    ]);
  }

  /// The binding schedule from the agreement's installments, the first due
  /// one period after [disbursedAt].
  ///
  /// F38, [loan] with the borrower's terms: it has no period. Its
  /// installments fall on the dates of [LoanCalculator.customDates], from
  /// [disbursedAt] to its `finalRepaymentDate`: evenly spaced, the last one
  /// on the day the borrower chose; when the pay-out leaves fewer than
  /// [minDaysBetween] days (the region's) between two of them, they are
  /// that far apart from the pay-out and the last one comes later. The
  /// amounts stay the agreement's.
  static List<Map<String, dynamic>> schedule(
    Map<String, dynamic> agreement,
    String frequency,
    DateTime disbursedAt, {
    Loan? loan,
    int minDaysBetween = BorrowerTerms.defaultMinDaysBetween,
  }) {
    final Loan? own = loan != null && loan.termsChosenByBorrower ? loan : null;
    var list = agreement['installments'] is List ? (agreement['installments'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : <Map<String, dynamic>>[];
    if (list.isEmpty) {
      final String method = agreement['interestMethod']?.toString() == 'flat' ? 'flat' : 'declining';
      final e = own != null
          ? LoanCalculator.custom(
              principal: _int(agreement['principal']),
              count: own.borrowerInstallments,
              start: disbursedAt,
              finalDate: own.finalRepaymentDate ?? disbursedAt,
              minDaysBetween: minDaysBetween,
              method: method,
              annualPercent: _num(agreement['annualInterestPercent']),
              // F73: the agreement's type (a 22 Dec 2026 test build's: its interestMode), else the loan's.
              oneTime: (agreement['interestType'] ?? agreement['interestMode'] ?? own.interestType) == BorrowerTerms.interestOneTime,
            )
          : LoanCalculator.estimate(
              principal: _int(agreement['principal']),
              months: _int(agreement['durationMonths']),
              frequency: frequency,
              method: method,
              annualPercent: _num(agreement['annualInterestPercent']),
              firstDue: Frequency.next(disbursedAt, frequency),
            );
      list = [for (final i in e.installments) {'number': i.number, 'amount': i.total, 'principal': i.principal, 'interest': i.interest}];
    }
    final List<DateTime> dates = own != null
        ? LoanCalculator.customDates(start: disbursedAt, finalDate: own.finalRepaymentDate ?? disbursedAt, count: list.length, minDaysBetween: minDaysBetween).dates
        : LoanCalculator.dueDates(Frequency.next(disbursedAt, frequency), frequency, list.length);
    return [
      for (final (k, i) in list.indexed)
        {
          'number': i['number'] is num ? _int(i['number']) : k + 1,
          'dueDate': Timestamp.fromDate(dates[k]),
          'amount': _int(i['amount']),
          'principal': _int(i['principal']),
          'interest': _int(i['interest']),
          'penalty': 0,
          'amountDue': _int(i['amount']),
          'paidAmount': 0,
          'status': 'upcoming',
        },
    ];
  }

  /// The borrower accepts the agreement [agreement]: `acceptedAt` and the
  /// version, the pay-out (posting `loan_{loanId} → borrower wallet`,
  /// `loan_disbursement`: the whole funded amount leaves the loan account,
  /// the fee going to the platform), `loan_disbursements/{loanId}`, the
  /// loan `active` with `outstandingAmount = totalRepayable`, and
  /// `loan_schedules/{loanId}`. F38: [minDaysBetween] is the region's, for
  /// the dates of a loan with the borrower's terms ([schedule]).
  static FinancePosting accept({
    required Loan loan,
    required Map<String, dynamic> agreement,
    required String uid,
    required String walletId,
    required bool walletExists,
    required DateTime now,
    String? txId,
    String? reference,
    int minDaysBetween = BorrowerTerms.defaultMinDaysBetween,
  }) {
    final int funded = loan.fundedAmount;
    final LoanDisbursementSplit? split = loan.fees?.disbursement(funded);
    // A loan with its own fees (F18) pays the borrower what is left of the
    // principal and keeps the fees in its account: each goes out as its own
    // posting ([disbursementFee]), since one batch can post to an account
    // only once. An older loan sends its fee to the platform on this posting.
    final int fee = split != null ? 0 : math.min(math.max(0, _int(agreement['fee'])), math.max(0, funded - 1));
    final int version = _int(agreement['version']);
    final posting = FinanceLedger.plan(
      type: 'loan_disbursement',
      currency: loan.currency,
      from: FinanceLedger.loanAccountId(loan.id),
      to: walletId,
      amount: split != null ? split.toBorrower : funded - fee,
      fee: fee,
      newAccounts: walletExists ? const {} : {walletId: FinanceLedger.walletFields(uid, loan.currency)},
      userIds: [uid],
      sourceKind: 'loan_disbursements',
      sourceId: loan.id,
      createdBy: uid,
      description: 'Loan pay-out',
      txId: txId,
      reference: reference,
    );
    return FinancePosting(posting.txId, posting.reference, [
      ...posting.writes,
      FinanceWrite('loan_disbursements/${loan.id}', 'create', {
        'id': loan.id,
        'loanId': loan.id,
        'borrowerId': uid,
        'amount': split != null ? split.toBorrower : funded - fee,
        'fee': fee,
        if (split != null) ...{
          'originationFee': split.origination,
          'insurancePremium': split.premium,
          'insurerShare': split.insurer,
          'brokerage': split.brokerage,
          'retained': split.retained,
        },
        'currency': loan.currency,
        'status': 'succeeded',
        'reference': posting.reference,
        'txId': posting.txId,
        'paidAt': _now,
      }),
      FinanceWrite('loan_agreements/${loan.id}', 'update', {'acceptedAt': _now}),
      FinanceWrite(_loan(loan.id), 'update', {
        'status': 'active',
        'acceptedAt': _now,
        'agreementVersion': version,
        'disbursedAt': _now,
        'outstandingAmount': _int(agreement['totalRepayable']),
        'repaidAmount': 0,
        'updatedAt': _now,
      }),
      FinanceWrite('loan_schedules/${loan.id}', 'create', {
        'loanId': loan.id,
        'borrowerId': uid,
        'currency': loan.currency,
        'installments': schedule(agreement, loan.frequency, now, loan: loan, minDaysBetween: minDaysBetween),
        'createdAt': _now,
        'updatedAt': _now,
      }),
    ]);
  }

  /// [amount] allocated to the oldest installments first; a settled loan
  /// ([settled]: nothing outstanding any more) has every installment paid.
  static List<Map<String, dynamic>> allocate(List<Map<String, dynamic>> installments, int amount, {bool settled = false}) {
    int left = amount;
    final out = <Map<String, dynamic>>[];
    for (final i in installments) {
      final m = Map<String, dynamic>.from(i);
      if (m['status'] != 'paid') {
        final int pay = math.min(left, installmentRemaining(m));
        left -= pay;
        if (pay > 0) m['paidAmount'] = _int(m['paidAmount']) + pay;
        if (settled || installmentRemaining(m) <= 0) {
          m['status'] = 'paid';
        } else if (pay > 0) {
          m['status'] = 'partially_paid';
        }
      }
      out.add(m);
    }
    return out;
  }

  /// The borrower repays [amount]: posting `wallet | platform → loan_{loanId}`
  /// (`loan_repayment`), `loan_repayments/{loanId}_{requestKey}`,
  /// `outstandingAmount` − amount (0: `repaid`), `repaidAmount` + amount,
  /// and the installments paid in order ([installments]: the schedule).
  static FinancePosting repay({
    required Loan loan,
    required String uid,
    required int amount,
    required String requestKey,
    required FinanceFunding funding,
    required String walletId,
    Map<String, dynamic>? fundingSource,
    List<Map<String, dynamic>>? installments,
    String? txId,
    String? reference,
  }) {
    final String id = repaymentId(loan.id, requestKey);
    final int outstanding = math.max(0, loan.outstandingAmount - amount);
    final posting = FinanceLedger.plan(
      type: 'loan_repayment',
      currency: loan.currency,
      // The wallet, or the pocket [walletId] names (F17); a gateway pays into the loan directly.
      from: funding.isWalletMoney ? walletId : FinanceLedger.platformId(loan.currency),
      to: FinanceLedger.loanAccountId(loan.id),
      amount: amount,
      userIds: [uid],
      sourceKind: 'loan_repayments',
      sourceId: id,
      createdBy: uid,
      funding: funding,
      description: 'Loan repayment',
      txId: txId,
      reference: reference,
    );
    return FinancePosting(posting.txId, posting.reference, [
      ...posting.writes,
      FinanceWrite('loan_repayments/$id', 'create', {
        'id': id,
        'loanId': loan.id,
        'borrowerId': uid,
        'amount': amount,
        'currency': loan.currency,
        'status': 'succeeded',
        'funding': funding.kind,
        'fundingSource': ?fundingSource,
        'reference': posting.reference,
        'txId': posting.txId,
        'requestKey': requestKey,
        'createdAt': _now,
      }),
      FinanceWrite(_loan(loan.id), 'update', {
        'outstandingAmount': outstanding,
        'repaidAmount': loan.repaidAmount + amount,
        if (outstanding == 0) 'status': 'repaid',
        if (outstanding == 0) 'repaidAt': _now,
        'updatedAt': _now,
      }),
      if (installments != null && installments.isNotEmpty)
        FinanceWrite('loan_schedules/${loan.id}', 'update', {
          'installments': allocate(installments, amount, settled: outstanding == 0),
          'updatedAt': _now,
        }),
    ]);
  }

  /// A lender collects [amount] of their share on the funding [funding]
  /// (a `loan_fundings` document with its `id`): posting
  /// `loan_{loanId} → lender wallet` (`loan_lender_payout`) and `collected`.
  static FinancePosting collect({
    required Loan loan,
    required Map<String, dynamic> funding,
    required String uid,
    required int amount,
    required String walletId,
    required bool walletExists,
    String? txId,
    String? reference,
  }) {
    final String id = funding['id'].toString();
    final posting = FinanceLedger.plan(
      type: 'loan_lender_payout',
      currency: loan.currency,
      from: FinanceLedger.loanAccountId(loan.id),
      to: walletId,
      amount: amount,
      newAccounts: walletExists ? const {} : {walletId: FinanceLedger.walletFields(uid, loan.currency)},
      userIds: [uid],
      sourceKind: 'loan_fundings',
      sourceId: id,
      createdBy: uid,
      description: 'Loan repayment share',
      txId: txId,
      reference: reference,
    );
    return FinancePosting(posting.txId, posting.reference, [
      ...posting.writes,
      FinanceWrite('loan_fundings/$id', 'update', {
        'collected': _int(funding['collected']) + amount,
        'updatedAt': _now,
      }),
    ]);
  }

  /// The fee postings of a pay-out (F18), in the order they are made; each
  /// names the `loan_disbursements` field that records its posting.
  static const List<({String type, String amountField, String txField})> disbursementFees = [
    (type: 'loan_origination_fee', amountField: 'originationFee', txField: 'originationTxId'),
    (type: 'loan_insurance_premium', amountField: 'insurerShare', txField: 'insuranceTxId'),
    (type: 'loan_insurance_brokerage', amountField: 'brokerage', txField: 'brokerageTxId'),
  ];

  /// The insurer's holding account in [currency] (`loan_insurance_{CUR}`,
  /// `kind: "insurer_payable"`): what is owed to the insurer.
  static String insurerAccountId(String currency) => 'loan_insurance_$currency';

  /// The fee postings of [disbursement] (`loan_disbursements/{loanId}`) not
  /// made yet: (type, amount field, tx field) with an amount above 0.
  static List<({String type, String amountField, String txField})> pendingFees(Map<String, dynamic>? disbursement) => [
        if (disbursement != null)
          for (final f in disbursementFees)
            if (_int(disbursement[f.amountField]) > 0 && (disbursement[f.txField] ?? '').toString().isEmpty) f,
      ];

  /// One fee of a pay-out (F18, spec section 3) out of the loan account:
  /// the origination fee and the brokerage to `platform_{CUR}`, the
  /// insurer's share of the premium to [insurerAccountId] (created by its
  /// first credit when [insurerExists] is false). The posting names the
  /// borrower, so it shows in their history, and is recorded on
  /// `loan_disbursements/{loanId}` ([fee].txField).
  static FinancePosting disbursementFee({
    required Loan loan,
    required Map<String, dynamic> disbursement,
    required ({String type, String amountField, String txField}) fee,
    required String uid,
    bool insurerExists = true,
    String? txId,
    String? reference,
  }) {
    final int amount = _int(disbursement[fee.amountField]);
    final bool insurer = fee.type == 'loan_insurance_premium';
    final String to = insurer ? insurerAccountId(loan.currency) : FinanceLedger.platformId(loan.currency);
    final posting = FinanceLedger.plan(
      type: fee.type,
      currency: loan.currency,
      from: FinanceLedger.loanAccountId(loan.id),
      to: to,
      amount: amount,
      newAccounts: insurer && !insurerExists ? {to: {'kind': 'insurer_payable'}} : const {},
      userIds: [loan.borrowerId],
      sourceKind: 'loan_disbursements',
      sourceId: loan.id,
      createdBy: uid,
      description: switch (fee.type) {
        'loan_origination_fee' => 'Loan origination fee',
        'loan_insurance_premium' => 'Loan insurance premium',
        _ => 'Loan insurance brokerage',
      },
      txId: txId,
      reference: reference,
    );
    return FinancePosting(posting.txId, posting.reference, [
      ...posting.writes,
      FinanceWrite('loan_disbursements/${loan.id}', 'update', {fee.txField: posting.txId}),
    ]);
  }

  /// What Spideli withholds from a lender's share (F18, spec section 4):
  /// [kind] `commission` (on the interest, `loan_interest_commission`) or
  /// `late` (its share of the late fees, `loan_late_fee_share`), posted
  /// `loan_{loanId} → platform_{CUR}` in the lender's name, with the funding's
  /// `commissionWithheld` / `lateFeeWithheld` raised by [amount].
  static FinancePosting withhold({
    required Loan loan,
    required Map<String, dynamic> funding,
    required String uid,
    required String kind,
    required int amount,
    String? txId,
    String? reference,
  }) {
    final String id = funding['id'].toString();
    final bool commission = kind == 'commission';
    final String field = commission ? 'commissionWithheld' : 'lateFeeWithheld';
    final posting = FinanceLedger.plan(
      type: commission ? 'loan_interest_commission' : 'loan_late_fee_share',
      currency: loan.currency,
      from: FinanceLedger.loanAccountId(loan.id),
      to: FinanceLedger.platformId(loan.currency),
      amount: amount,
      userIds: [uid],
      sourceKind: 'loan_fundings',
      sourceId: id,
      createdBy: uid,
      description: commission ? 'Spideli commission on interest' : 'Spideli share of late fees',
      txId: txId,
      reference: reference,
    );
    return FinancePosting(posting.txId, posting.reference, [
      ...posting.writes,
      FinanceWrite('loan_fundings/$id', 'update', {
        field: _int(funding[field]) + amount,
        'updatedAt': _now,
      }),
    ]);
  }

  /// The borrower withdraws the request (no money is committed yet).
  static List<FinanceWrite> cancel(Loan l) => [
        FinanceWrite(_loan(l.id), 'update', {'status': 'cancelled', 'cancelledAt': _now, 'updatedAt': _now}),
      ];

  /// The borrower [uid] pays their guarantor back [amount] of [debt] (F35),
  /// in ONE transaction: the posting `wallet_{uid}_{CUR}` ->
  /// `wallet_{guarantorId}_{CUR}` (`guarantor_reimbursement`, opening the
  /// guarantor's wallet when [guarantorWalletExists] is false), the debt
  /// (`repaidAmount`, `status` `repaid` once it reaches its amount,
  /// `updatedAt`, `lastReimbursementTxId` naming the posting) and, with
  /// [liftRestriction] ([liftsGuarantorRestriction]), the restriction
  /// deleted from `users/{uid}`. Nothing else: the rules accept only these.
  static FinancePosting reimburseGuarantor({
    required GuarantorDebt debt,
    required String uid,
    required int amount,
    required bool guarantorWalletExists,
    required bool liftRestriction,
    String? txId,
    String? reference,
  }) {
    final String guarantorWallet = FinanceLedger.walletId(debt.guarantorId, debt.currency);
    final posting = FinanceLedger.plan(
      type: 'guarantor_reimbursement',
      currency: debt.currency,
      from: FinanceLedger.walletId(uid, debt.currency),
      to: guarantorWallet,
      amount: amount,
      newAccounts: guarantorWalletExists ? const {} : {guarantorWallet: FinanceLedger.walletFields(debt.guarantorId, debt.currency)},
      userIds: [uid, debt.guarantorId],
      sourceKind: 'loan_guarantor_debts',
      sourceId: debt.id,
      createdBy: uid,
      description: 'Guarantor reimbursement',
      txId: txId,
      reference: reference,
    );
    final GuarantorDebt after = debt.after(amount);
    return FinancePosting(posting.txId, posting.reference, [
      ...posting.writes,
      FinanceWrite('loan_guarantor_debts/${debt.id}', 'update', {
        'repaidAmount': after.repaidAmount,
        'status': after.status,
        'updatedAt': _now,
        'lastReimbursementTxId': posting.txId,
      }),
      if (liftRestriction) FinanceWrite('users/$uid', 'update', {'financeRestriction': FieldValue.delete()}),
    ]);
  }

  /// Whether paying a guarantor back lifts the borrower's restriction (F35):
  /// only the one the admin set because a guarantor paid ([source]
  /// `guarantor_paid`, naming the debt of [restrictionLoanId]), and only when
  /// that debt is repaid and none of [debtsAfter] (every debt of the
  /// borrower, as this payment leaves them) is still owed. Never a
  /// restriction from anything else.
  static bool liftsGuarantorRestriction({required String source, required String restrictionLoanId, required List<GuarantorDebt> debtsAfter}) =>
      source == 'guarantor_paid' &&
      restrictionLoanId.isNotEmpty &&
      debtsAfter.any((d) => d.id == restrictionLoanId && d.isRepaid) &&
      debtsAfter.every((d) => !d.isOwed);
}

/// The message (translation key) of a loan step's refusal; other reasons
/// fall back to the shared finance messages.
abstract final class LoanErrors {
  static const Map<String, String> messages = {
    'permission_denied': 'You are not allowed to do this.',
    'finance_restricted': 'Your access to loans is restricted. Contact support.',
    'state_changed': 'This action is no longer possible. Please refresh.',
    'loan_no_voters': 'Your group has no other member to vote on your request.',
    'agreement_outdated': 'The agreement changed. Please read the new version.',
    'nothing_to_collect': 'There is nothing to collect yet.',
    'salary_cap_exceeded': 'The requested amount exceeds your salary cap (1/3 of confirmed salary).',
    'salary_not_confirmed': 'In a Professional tontine, your monthly salary must be declared and confirmed by the tontine\'s administrator before you can request a loan.',
    'salary_currency_mismatch': 'In a Professional tontine, request your loan in the currency of your confirmed salary.',
    'guarantor_required': 'A guarantor is required for this loan request.',
    'invite_self': 'You cannot select yourself as a guarantor.',
    // F25: a Loan Centre loan.
    'guarantor_cannot_lend': 'You are the guarantor of this loan: you cannot lend on it.',
    // F15: the guarantor's signature.
    'signature_name_mismatch': 'Type your full name exactly as it is on your account.',
    'signature_missing': 'Read the note, type your name and sign before accepting.',
    'signature_upload_failed': 'Your signature could not be saved. Check your connection and try again.',
    'guarantor_note_unavailable': 'The note could not be prepared: a name is missing. Try again, or contact support.',
    // F38: the terms the borrower chose ([BorrowerTerms.problem]).
    'loan_terms_unavailable': 'Your region no longer lets borrowers choose the terms of a loan. Open the request form again.',
    'loan_rate_out_of_range': 'This interest rate is outside the limits of your region.',
    'loan_installments_out_of_range': 'This number of installments is outside the limits of your region.',
    'loan_date_too_early': 'The last repayment date is too early for this number of installments.',
    'loan_date_too_late': 'The last repayment date is too far away for your region.',
    // F73: a type of interest or a duration the region does not offer.
    'loan_interest_type_unavailable': 'Your region does not offer this way of charging interest. Choose another one.',
    'loan_duration_unavailable': 'Your region does not offer this duration. Choose another one.',
  };

  static String? message(String? reason) => messages[reason];

  /// The reason to show for a Firestore error no step expected: a lost
  /// connection says so, a document gone says the step is over, and anything
  /// else stays the general message.
  static String? reasonOf(String? firestoreCode) => switch (firestoreCode) {
    'unavailable' || 'deadline-exceeded' => 'network',
    'not-found' => 'state_changed',
    _ => null,
  };
}
