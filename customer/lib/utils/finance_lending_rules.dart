/// Spideli Finance: member-to-member lending, the pure rules and the write
/// plans the screens use (.claude/FINANCE-DIRECT-FIRESTORE.md section 3.8,
/// .claude/FINANCE-APP-CONTRACT.md section 11). Unit tested in
/// test/finance_lending_rules_test.dart and test/finance_loan_direct_test.dart.
///
/// The customer app writes every member step directly to Firestore (checked
/// by the security rules); money moves only as ledger postings
/// ([FinanceLedger]). The ADMIN reviews the request (`under_review`), writes
/// the credit assessment, opens the vote (`voting` with `votingEndsAt`) or
/// rejects it, applies penalties, decides defaults and restrictions.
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
  /// the placeholders {guarantor}, {borrower}, {amount}); empty: the default
  /// ([GuarantorNote.defaultText]).
  final String guarantorNoteText;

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
  });

  static Map<String, int> _amounts(dynamic v) => v is Map ? {for (final e in v.entries) e.key.toString(): _int(e.value)} : const {};

  static LendingConfig? parse(Map<String, dynamic>? raw) {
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
    if (currencies.isEmpty || durations.isEmpty || freqs.isEmpty || methods.isEmpty) return null;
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
    );
  }

  int minFor(String c) => minAmount[c] ?? 1;
  int? maxFor(String c) => maxAmount[c];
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

  const LoanEstimate(this.installments, this.fee);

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
      visibility: m['visibility']?.toString() ?? 'group',
      anonymous: m['anonymous'] != false,
      interestPercent: _num(m['interestPercent']),
      salaryCap: m['salaryCap'] != null ? _int(m['salaryCap']) : null,
      guarantor: m['guarantor'] is Map ? Map<String, dynamic>.from(m['guarantor'] as Map) : null,
      liablePartyId: m['liablePartyId']?.toString(),
      scoreBand: m['scoreBand']?.toString(),
      fees: LoanFees.fromMap(m['fees']),
      createdAt: toDate(m['createdAt']),
    );
  }

  bool get isPublic => visibility == 'public';
  bool get isGroup => visibility == 'group';
  String? get guarantorUserId => guarantor?['userId']?.toString();
  String? get guarantorStatus => guarantor?['status']?.toString();
  bool get hasGuarantor => guarantorUserId != null && guarantorUserId!.isNotEmpty;
  bool get isGuarantorAccepted => guarantorStatus == 'accepted';
  bool get isGuarantorPending => guarantorStatus == 'invited';

  int get fundingRemaining => amount - fundedAmount > 0 ? amount - fundedAmount : 0;
  double get fundingProgress => amount <= 0 ? 0 : (fundedAmount / amount).clamp(0, 1).toDouble();
}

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
  /// region's, else [defaultText]) with its placeholders replaced.
  static String fill(String template, {required String guarantor, required String borrower, required String amount}) =>
      (template.trim().isEmpty ? defaultText : template.trim())
          .replaceAll('{guarantor}', guarantor.trim())
          .replaceAll('{borrower}', borrower.trim())
          .replaceAll('{amount}', amount);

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

/// What the app offers (the security rules check every one again).
abstract final class LoanActions {
  static bool canVote(Loan l, String uid, {required bool alreadyVoted, required DateTime now}) =>
      l.status == 'voting' &&
      uid != l.borrowerId &&
      l.eligibleVoterIds.contains(uid) &&
      !alreadyVoted &&
      (l.votingEndsAt == null || now.isBefore(l.votingEndsAt!));

  /// The group's voters lend to a group's request; a Loan Centre request has no
  /// voters and is open to every member but the borrower.
  static bool canFund(Loan l, String uid) =>
      l.status == 'funding' && uid.isNotEmpty && uid != l.borrowerId && (l.isPublic || l.eligibleVoterIds.contains(uid)) && l.fundingRemaining > 0;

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
    if (l.status != 'voting' || uid.isEmpty) return false;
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

  /// The steps of a loan, for the timeline (rejected / cancelled end it early).
  static const List<String> steps = ['submitted', 'under_review', 'voting', 'funding', 'agreement_pending', 'disbursing', 'active', 'repaid'];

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
  static String? apply({
    required LendingConfig config,
    required String uid,
    required List<String> memberIds,
    required int amount,
    required String currency,
    required int durationMonths,
    required String frequency,
    required bool restricted,
    int? salaryCap,
    bool guarantorRequired = false,
    String? guarantorUserId,
    bool isPublic = false,
  }) {
    if (restricted) return 'finance_restricted';
    if (!isPublic) {
      if (uid.isEmpty || !memberIds.contains(uid)) return 'permission_denied';
      if (LoanPlans.voters(memberIds, uid).isEmpty) return 'loan_no_voters';
    }
    if (!config.currencies.contains(currency) || !config.durationsMonths.contains(durationMonths) || !config.repaymentFrequencies.contains(frequency)) {
      return 'state_changed';
    }
    final int? max = isPublic && config.loanCentreMaxAmount.containsKey(currency) ? config.loanCentreMaxAmount[currency] : config.maxFor(currency);
    if (amount < config.minFor(currency) || (max != null && amount > max)) return 'amount_out_of_range';
    if (salaryCap != null && salaryCap > 0 && amount > salaryCap) return 'salary_cap_exceeded';
    if (guarantorRequired && (guarantorUserId == null || guarantorUserId.trim().isEmpty)) return 'guarantor_required';
    if (guarantorUserId != null && guarantorUserId == uid) return 'invite_self';
    return null;
  }

  static String? vote(Loan l, String uid, {required DateTime now, required bool restricted}) {
    if (restricted) return 'finance_restricted';
    return LoanActions.canVote(l, uid, alreadyVoted: false, now: now) ? null : 'state_changed';
  }

  static String? closeVote(Loan l, String uid, {required DateTime now}) => LoanActions.canCloseVote(l, uid, now: now) ? null : 'state_changed';

  /// [walletBalance] is null for a gateway payment.
  static String? fund(Loan l, String uid, int amount, {required bool restricted, int? walletBalance}) {
    if (restricted) return 'finance_restricted';
    if (!LoanActions.canFund(l, uid)) return 'state_changed';
    if (amount <= 0 || amount > l.fundingRemaining) return 'amount_out_of_range';
    if (walletBalance != null && walletBalance < amount) return 'insufficient_funds';
    return null;
  }

  static String? accept(Loan l, String uid, Map<String, dynamic>? agreement, int version, {required bool restricted, required int loanBalance}) {
    if (restricted) return 'finance_restricted';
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
  static List<FinanceWrite> apply({
    required String loanId,
    required String uid,
    required String groupId,
    required String groupName,
    required List<String> memberIds,
    required int amount,
    required String currency,
    required String purpose,
    required int durationMonths,
    required String repaymentFrequency,
    required String description,
    String visibility = 'group',
    bool anonymous = true,
    double interestPercent = 0.0,
    int? salaryCap,
    String? guarantorUserId,
    String? liablePartyId,
    String? scoreBand,
    LoanFees? fees,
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
        'interestPercent': interestPercent,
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
        'durationMonths': durationMonths,
        'repaymentFrequency': repaymentFrequency,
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
        'amount': l.amount,
        'currency': l.currency,
        'durationMonths': l.durationMonths,
        'repaymentFrequency': l.frequency,
        'interestPercent': l.interestPercent,
        'purpose': l.purpose,
        'scoreBand': l.scoreBand ?? 'fair',
        'status': l.status,
        'fundedAmount': l.fundedAmount,
        'votes': {'yes': l.votesYes, 'no': l.votesNo},
        'votingEndsAt': l.votingEndsAt == null ? null : Timestamp.fromDate(l.votingEndsAt!),
        'createdAt': l.createdAt == null ? _now : Timestamp.fromDate(l.createdAt!),
        'updatedAt': _now,
      };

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
  static Map<String, dynamic> agreement(Loan l, LendingConfig cfg, DateTime now) {
    final e = LoanCalculator.estimate(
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
      'annualInterestPercent': cfg.annualInterestPercent,
      'fee': fee,
      'totalRepayable': e.totalRepaid,
      'latePenaltyPercent': cfg.latePenaltyPercent,
      'durationMonths': l.durationMonths,
      'repaymentFrequency': l.frequency,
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
  static List<Map<String, dynamic>> schedule(Map<String, dynamic> agreement, String frequency, DateTime disbursedAt) {
    var list = agreement['installments'] is List ? (agreement['installments'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : <Map<String, dynamic>>[];
    if (list.isEmpty) {
      final String method = agreement['interestMethod']?.toString() == 'flat' ? 'flat' : 'declining';
      final e = LoanCalculator.estimate(
        principal: _int(agreement['principal']),
        months: _int(agreement['durationMonths']),
        frequency: frequency,
        method: method,
        annualPercent: _num(agreement['annualInterestPercent']),
        firstDue: Frequency.next(disbursedAt, frequency),
      );
      list = [for (final i in e.installments) {'number': i.number, 'amount': i.total, 'principal': i.principal, 'interest': i.interest}];
    }
    final dates = LoanCalculator.dueDates(Frequency.next(disbursedAt, frequency), frequency, list.length);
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
  /// `loan_schedules/{loanId}`.
  static FinancePosting accept({
    required Loan loan,
    required Map<String, dynamic> agreement,
    required String uid,
    required String walletId,
    required bool walletExists,
    required DateTime now,
    String? txId,
    String? reference,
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
        'installments': schedule(agreement, loan.frequency, now),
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
    'guarantor_required': 'A guarantor is required for this loan request.',
    'invite_self': 'You cannot select yourself as a guarantor.',
    // F15: the guarantor's signature.
    'signature_name_mismatch': 'Type your full name exactly as it is on your account.',
    'signature_missing': 'Read the note, type your name and sign before accepting.',
    'signature_upload_failed': 'Your signature could not be saved. Check your connection and try again.',
    'guarantor_note_unavailable': 'The note could not be prepared: a name is missing. Try again, or contact support.',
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
