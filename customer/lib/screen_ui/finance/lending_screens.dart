import 'dart:async' show StreamSubscription, unawaited;
import 'dart:developer';
import 'dart:io';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:customer/screen_ui/finance/guarantor_screens.dart';
import 'package:customer/screen_ui/finance/finance_banners.dart';
import 'package:customer/screen_ui/finance/fin_people.dart';
import 'package:customer/screen_ui/finance/finance_chat_screens.dart' show FinancePersonName;
import 'package:customer/utils/finance_banner_rules.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_restriction.dart' show FinanceRestrictionNotice;
import 'package:customer/screen_ui/finance/finance_service_switch.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/tontine_screens.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/account_status.dart' show AccountMark;
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_rules.dart';
// Prefixed: finance_group_rules.dart has a FinanceRestriction of its own.
import 'package:customer/utils/finance_security_rules.dart' as security;
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException, TextInputFormatter;
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

/// "12%", "2.5%" (no trailing ".0").
String _pct(num v) => '${v == v.roundToDouble() ? v.round() : v}%';

/// A percentage stored by the server ("12%", "-" when missing).
String _pctOf(dynamic v) => v is num ? _pct(v) : (v == null ? '-' : '$v%');

String _date(DateTime? d) => d == null ? '-' : ltr(DateFormat('dd MMM yyyy').format(d));

String _monthsLabel(int n) => FinanceUi.count(n, "month", "months");

// ---- F38: a loan whose borrower chose its terms (APP-SPEC-F38-BORROWER-LOAN-TERMS).
// It has no period and no month count to show: wherever a loan's terms are
// shown, such a loan shows its installments and the day of the last one.

/// "8 % a year": a rate a borrower proposed, kept left to right.
String _ratePerYear(double percent) => '${ltr('${LoanFees.label(percent)} %')} ${"a year".tr}';

/// F73: a borrower's rate as it is charged: "20 % once" once on the amount
/// ([oneTime]), else "8 % a year" ([_ratePerYear]).
String _rateText(double percent, {bool oneTime = false}) =>
    oneTime ? "@rate once".trParams({'rate': ltr('${LoanFees.label(percent)} %')}) : _ratePerYear(percent);

/// Client point 73: the grey line under a borrower's rate: charged once,
/// else how the region's [method] counts it.
String _interestSub(bool oneTime, String method) =>
    (oneTime ? "charged once, whatever the duration" : (method == 'flat' ? 'flat rate' : 'on the remaining balance')).tr;

/// "3 installments · last on 01 Mar 2027" ([last] unknown: the count alone).
String _installmentsUntil(int count, DateTime? last) => [
      FinanceUi.count(count, "installment", "installments"),
      if (last != null) "last on @date".trParams({'date': _date(last)}),
    ].join(' · ');

/// F73: the duration a borrower picked ([Loan.durationChoice]): "6 months",
/// [custom] for a day on the calendar ("custom date" inside a line,
/// "Custom date" as a value); null when the loan keeps none (an older one).
String? _durationText(Object? choice, {String custom = "custom date"}) =>
    choice is int ? _monthsLabel(choice) : (choice == BorrowerTerms.durationCustom ? custom.tr : null);

/// F73: "6 months · 3 installments · last on 23 Jun 2027" ("custom date ·
/// ..." for a day on the calendar; the installments alone for a loan that
/// keeps no duration).
String _termsUntil(Object? choice, int count, DateTime? last) => [?_durationText(choice), _installmentsUntil(count, last)].join(' · ');

/// The terms a borrower proposed, as voters, lenders and their guarantor
/// read them: "8 % a year · 3 installments · last on 01 Mar 2027" (F73:
/// "20 % once · 6 months · 3 installments · last on 23 Jun 2027", with the
/// [duration] picked and [oneTime]).
String borrowerTermsLine(double percent, int count, DateTime? last, {bool oneTime = false, Object? duration}) =>
    '${_rateText(percent, oneTime: oneTime)} · ${_termsUntil(duration, count, last)}';

/// Who proposed the terms of [l], for the one reading: "Proposed by you"
/// for its borrower, "Proposed by the borrower" for everyone else.
String _proposedBy(Loan l) => (l.borrowerId == FinanceService.uid ? "Proposed by you" : "Proposed by the borrower").tr;

/// The rows a loan with the borrower's terms shows where another loan
/// shows its duration and its frequency: the rate (when [interest]), F73
/// the duration picked (when the loan keeps it), the number of
/// installments and the day of the last one.
List<(String, String)> borrowerTermsLines(Loan l, {bool interest = true}) => [
      if (interest) ("Interest".tr, _rateText(l.interestPercent, oneTime: l.oneTimeInterest)),
      if (_durationText(l.durationChoice, custom: "Custom date") case final String d) ("Duration".tr, d),
      ("Number of installments".tr, '${l.borrowerInstallments}'),
      ("Last repayment date".tr, _date(l.finalRepaymentDate)),
    ];

/// The same rows as [borrowerTermsLines], as [FinRow]s: F73, a rate
/// charged once on the amount says so in grey under it.
List<Widget> borrowerTermsRows(Loan l) => [
      FinRow("Interest".tr, _rateText(l.interestPercent, oneTime: l.oneTimeInterest),
          sub: l.oneTimeInterest ? "charged once, whatever the duration".tr : null),
      for (final (label, value) in borrowerTermsLines(l, interest: false)) FinRow(label, value),
    ];

/// The terms of a loan whose borrower chose them (F38), for everyone who
/// sees the loan: its borrower, the members who vote on it, its lenders and
/// its guarantor. Nothing for any other loan.
class BorrowerTermsSection extends StatelessWidget {
  final Loan loan;

  /// Space above it (0 when it opens a screen).
  final double? top;

  const BorrowerTermsSection({super.key, required this.loan, this.top});

  @override
  Widget build(BuildContext context) {
    final l = loan;
    if (!l.termsChosenByBorrower) return const SizedBox.shrink();
    return FinSection(
      title: "Terms".tr,
      top: top ?? FinSpace.section,
      divided: true,
      footnote: _proposedBy(l),
      children: borrowerTermsRows(l),
    );
  }
}

/// A loan fee's percentage (F18): "2", "2.5", kept left to right.
String _feePct(double percent) => ltr(LoanFees.label(percent));

/// "Good score": the borrower's risk band, as the insurance row names it.
String _riskScore(String band) => switch (LoanRisk.label(band)) {
      'Excellent' => "Excellent score",
      'Good' => "Good score",
      'Fair' => "Fair score",
      _ => "Poor score",
    }
        .tr;

/// A credit band on its own, "Fair" (F49): its own words, not the ratings'.
String _bandText(String band) => LoanRisk.key(band).tr;

/// F49: a reason of a credit assessment, translated when the app knows it
/// (the panel writes them in English), else as written.
String _reasonText(String label) => VoterAssessment.isKnownReason(label) ? label.tr : label;

/// F49: Excellent a deep green, Good a lighter one, Fair amber, Poor red.
Color _bandColor(DsColors c, String band) => switch (band) {
      'excellent' => c.isDark ? c.success : c.successStrong,
      'good' => c.isDark ? c.successStrong : c.success,
      'fair' => c.warning,
      _ => c.danger,
    };

/// The group of a loan, "Loan Centre" in the user's language for one that has
/// none; null when it has no name.
String? _groupOf(Loan l) => l.isLoanCentre ? "Loan Centre".tr : (l.groupName.isEmpty ? null : l.groupName);

/// Whether a loan was paid out to its borrower.
bool _paidOut(Loan l) => const ['active', 'overdue', 'repaid', 'defaulted'].contains(l.status);

/// Spideli's fees kept from a pay-out of [principal] (F18): the origination
/// fee, the insurance premium (with the borrower's risk band) and what the
/// borrower is left with, under [received]. None when nothing is kept.
List<Widget> _feeRows(LoanFees fees, int principal, String currency, {required String received, String? sub}) {
  final split = fees.disbursement(principal);
  if (split.retained <= 0) return const [];
  return [
    if (fees.originationPercent > 0)
      FinRow("Origination fee (@percent %)".trParams({'percent': _feePct(fees.originationPercent)}), FinanceMoney.format(split.origination, currency), sub: sub),
    if (fees.insurancePremiumPercent > 0)
      FinRow(
        "Insurance (@percent %, @score)".trParams({'percent': _feePct(fees.insurancePremiumPercent), 'score': _riskScore(fees.riskBand)}),
        FinanceMoney.format(split.premium, currency),
        sub: sub,
      ),
    FinRow(received.tr, FinanceMoney.format(split.toBorrower, currency)),
  ];
}

/// What Spideli takes from a lender's share of a loan (F18): its commission
/// on the interest and, when it has one, its share of the late fees. None for
/// a loan without fees.
List<(String, String)> _lenderTerms(Loan l) => [
      if (l.fees case final f?) ...[
        ("Spideli commission".tr, "@percent % of your interest".trParams({'percent': _feePct(f.lenderCommissionPercent)})),
        if (f.lateFeePlatformSharePercent > 0) ("Spideli share of late fees".tr, ltr('${LoanFees.label(f.lateFeePlatformSharePercent)} %')),
      ],
    ];

/// Inner padding of a form section (each field carries its own bottom spacing).
const EdgeInsets _formPadding = EdgeInsets.all(DsSpace.lg);

/// The message of a refused loan step (translated).
String _error(String? reason) => (LoanErrors.message(reason) ?? FinanceErrors.messageKey(reason)).tr;

/// A loan step behind the loader, for the other Finance screens (F15: the
/// guarantor's answer): a refusal is said with the loan's own messages.
Future<bool> runLoanStep(Future<void> Function() action, {String? success, Duration limit = FinanceUi.stepLimit}) => _run(action, success: success, limit: limit);

/// A loan step behind the loader; a refusal is said in words.
Future<bool> _run(Future<void> Function() action, {String? success, Duration limit = FinanceUi.stepLimit}) => FinanceUi.run(
      action,
      success: success,
      limit: limit,
      refusal: (e) => _error(e is FinanceException ? e.reason : LoanErrors.reasonOf(e is FirebaseException ? e.code : null)),
    );

/// The payment step of a loan (lend, repay): paid from the Spideli Finance
/// wallet, one of its pockets (F17) or by a payment gateway, as [FinanceFunding].
Future<void> _pay(
  BuildContext context, {
  required String title,
  required int amount,
  required String currency,
  required List<String> methods,
  required String intent,
  required Future<Map<String, dynamic>> Function(FinanceFunding funding) submit,
  Future<void> Function(bool gateway)? gate,
}) =>
    // F17: a pocket of the wallet can pay too.
    FinancePaySheet.show(context, title: title, amount: amount, currency: currency, methods: methods, intent: intent, pockets: true, submit: (payment) => submit(payment.funding), gate: gate);

/// The reason shown for a loan that ended: the group's vote, or the admin's words.
String _reason(String reason) => financeReasonText(reason).tr;

/// Builds with whether the admin's restriction blocks the user's loans
/// (`users/{uid}.financeRestriction`, scope loans or all).
class _LoanGate extends StatelessWidget {
  final Widget Function(BuildContext context, bool restricted) builder;

  const _LoanGate({required this.builder});

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>>(
        stream: FinanceLendingService.profile(),
        builder: (context, snap) => builder(context, security.FinanceRestriction.blocks(snap.data, security.FinanceRestriction.loans)),
      );
}

/// The restriction notice, when the user's loans are blocked (what, why, since when, support).
/// F35: set because a guarantor paid for the user, it says what they owe and
/// opens the loan to pay back; on that loan's own screen ([loanId]) its
/// banner says it instead.
class _RestrictionNotice extends StatelessWidget {
  final String? loanId;

  const _RestrictionNotice({this.loanId});

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>>(
        stream: FinanceLendingService.profile(),
        builder: (context, snap) => security.FinanceRestriction.blocks(snap.data, security.FinanceRestriction.loans)
            ? FinanceRestrictionNotice.of(snap.data, padding: const EdgeInsets.only(top: DsSpace.md), loanId: loanId)
            : const SizedBox.shrink(),
      );
}

/// Spideli Finance > Loans: borrow from, and lend to, the members of your
/// groups. `finance_settings/{regionId}_lending` must exist (admin), else "not
/// available"; a failed read offers Retry.
class LoansScreen extends StatefulWidget {
  /// The tab it opens on: 0 borrow, 1 group requests, 2 Loan Centre, 3 lent,
  /// 4 guaranteed (F35).
  final int initialTab;

  const LoansScreen({super.key, this.initialTab = 0});

  @override
  State<LoansScreen> createState() => _LoansScreenState();
}

class _LoansScreenState extends State<LoansScreen> {
  late int _tab = widget.initialTab.clamp(0, 4);

  @override
  Widget build(BuildContext context) {
    // Read once, so switching tabs does not reload the configuration.
    return FinConfig<LendingConfig>(
      load: FinanceLendingService.config,
      builder: (context, st) {
        final cfg = st.config;
        final Widget? placeholder = st.placeholder(Icons.handshake_outlined, "Loans are not available yet.".tr);
        return FinScaffold(
          title: "Loan".tr,
          bottomBar: !st.ready || _tab != 0
              ? null
              : DsStickyBar(
                  child: _LoanGate(
                    builder: (context, restricted) => DsButton.primary(
                      label: "Request a loan".tr,
                      icon: Icons.add_rounded,
                      size: DsButtonSize.lg,
                      expand: true,
                      // F36: a new loan request, refused while lending is switched off.
                      onPressed: restricted ? null : () => FinanceServiceSwitch.openNew(FinanceModules.lending, () => LoanApplyScreen(config: cfg!)),
                    ),
                  ),
                ),
          body: FinBody(
            children: [
              // F36: switched off: loans keep running (repayments, votes), nothing new.
              const FinanceServiceNotice(FinanceModules.lending),
              if (placeholder != null)
                placeholder
              else ...[
                const _RestrictionNotice(),
                // The admin's banners (F7): top, middle and bottom.
                const FinanceBannerArea(screen: FinanceBannerScreen.loan, place: FinanceBannerPlace.top),
                const _GuarantorRequestsBanner(),
                const _MyCreditScoreCard(),
                const FinanceBannerArea(screen: FinanceBannerScreen.loan, place: FinanceBannerPlace.middle),
                DsSegmentedTabs(
                  scrollable: true,
                  segments: [
                    DsSegment("Borrow".tr),
                    DsSegment("Group requests".tr),
                    DsSegment("Loan Centre".tr),
                    DsSegment("Lent".tr),
                    // F35: the loans the user guarantees.
                    DsSegment("Guaranteed".tr),
                  ],
                  index: _tab,
                  onChanged: (i) => setState(() => _tab = i),
                ),
                if (_tab == 2)
                  const LoanCentreList()
                else if (_tab == 4)
                  const GuaranteedList()
                else
                  _LoanList(
                    key: ValueKey(_tab),
                    load: switch (_tab) {
                      0 => FinanceLendingService.borrowed,
                      1 => FinanceLendingService.groupRequests,
                      _ => FinanceLendingService.lent,
                    },
                    lent: _tab == 3,
                    empty: switch (_tab) {
                      0 => "You have no loan request.",
                      1 => "No loan request in your groups.",
                      _ => "You have not funded a loan yet.",
                    },
                  ),
                const FinanceBannerArea(screen: FinanceBannerScreen.loan, place: FinanceBannerPlace.bottom),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _LoanList extends StatefulWidget {
  final Stream<List<Loan>> Function() load;
  final String empty;

  /// The loans the user funded: each row says what they lent.
  final bool lent;

  const _LoanList({super.key, required this.load, required this.empty, this.lent = false});

  @override
  State<_LoanList> createState() => _LoanListState();
}

class _LoanListState extends State<_LoanList> {
  late Stream<List<Loan>> _stream = widget.load();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Loan>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) return FinState.error("Could not load the loans.".tr, onRetry: () => setState(() => _stream = widget.load()));
        if (!snap.hasData) return FinState.loading();
        final loans = snap.data!;
        if (loans.isEmpty) return FinState.empty(Icons.handshake_outlined, widget.empty.tr);
        return FinSection(
          top: DsSpace.lg,
          divided: true,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
          children: [for (final l in loans) _LoanTile(loan: l, lent: widget.lent)],
        );
      },
    );
  }
}

/// The Loan Centre (F25): the requests the admin published, for everyone, the
/// last published first; none says whose it is. A tap opens the loan, to
/// lend on it. Each shows the interest of its own region, never the viewer's.
class LoanCentreList extends StatefulWidget {
  const LoanCentreList({super.key});

  @override
  State<LoanCentreList> createState() => _LoanCentreListState();
}

class _LoanCentreListState extends State<LoanCentreList> {
  late Stream<List<LoanOffer>> _stream = _load();

  /// The lending settings of the regions in the list, live: read once each.
  final Map<String, LendingConfig?> _configs = {};
  final Map<String, StreamSubscription<LendingConfig?>> _configSubs = {};

  Stream<List<LoanOffer>> _load() => FinanceLendingService.loanCentreOffers().map((offers) {
        if (!mounted) return offers;
        for (final o in offers) {
          if (o.regionId.isEmpty || o.currency.isEmpty) continue;
          _configSubs[o.regionId] ??= FinanceRegion.live(() => FinanceLendingService.config(regionId: o.regionId, underWay: true).catchError((_) => null)).listen((cfg) {
            if (mounted) setState(() => _configs[o.regionId] = cfg);
          });
        }
        return offers;
      });

  @override
  void dispose() {
    for (final s in _configSubs.values) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<LoanOffer>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return FinState.error("Could not load the loans.".tr, onRetry: () => setState(() => _stream = _load()));
        }
        if (!snap.hasData) return FinState.loading();
        final offers = snap.data!;
        if (offers.isEmpty) return FinState.empty(Icons.handshake_outlined, "No active loan requests in the Loan Centre.".tr);
        return FinSection(
          top: DsSpace.lg,
          divided: true,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
          children: [for (final o in offers) LoanOfferTile(offer: o, config: _configs[o.regionId])],
        );
      },
    );
  }
}

/// One request of the Loan Centre: its purpose, amount, duration, repayments,
/// interest, the borrower's score band and how much of it is funded. F38: a
/// request with the borrower's terms says so, and shows the rate they
/// proposed, its installments and the day of the last one instead of a
/// duration and a frequency.
class LoanOfferTile extends StatelessWidget {
  final LoanOffer offer;

  /// The lending settings of the offer's own region.
  final LendingConfig? config;

  const LoanOfferTile({super.key, required this.offer, this.config});

  @override
  Widget build(BuildContext context) {
    final o = offer;
    final bool own = o.termsChosenByBorrower;
    final double? interest = o.annualInterest(config);
    final String terms = [
      if (own)
        '${"Interest".tr} ${borrowerTermsLine(o.interestPercent, o.borrowerInstallments, o.finalRepaymentDate, oneTime: o.oneTimeInterest, duration: o.durationChoice)}'
      else if (interest != null)
        '${"Interest".tr} ${ltr(_pct(interest))} ${"a year".tr}',
      if (LoanRisk.bands.contains(o.scoreBand)) _riskScore(o.scoreBand),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinListTile(
          icon: Icons.handshake_outlined,
          iconTone: DsTone.brand,
          title: GroupLabels.purpose(o.purpose).tr,
          subtitle: own ? "Proposed by the borrower".tr : '${_monthsLabel(o.durationMonths)} · ${Frequency.label(o.frequency).tr}',
          amount: FinanceMoney.format(o.amount, o.currency),
          chevron: true,
          onTap: () => Get.to(() => LoanScreen(loanId: o.id)),
        ),
        if (terms.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.sm),
            child: Text(terms, style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.md),
          child: FinProgress(
            value: o.fundingProgress,
            label: ltr('${FinanceMoney.format(o.fundedAmount, o.currency)} / ${FinanceMoney.format(o.amount, o.currency)}'),
          ),
        ),
      ],
    );
  }
}

/// One loan in a list: purpose, terms, amount and status; on the "Lent"
/// tab, what the user lent (their own fundings) and their share of the
/// repayments available to collect.
class _LoanTile extends StatelessWidget {
  final Loan loan;
  final bool lent;

  const _LoanTile({required this.loan, this.lent = false});

  /// "You lent 5 000 XAF · Available to collect 1 200 XAF", or the amount
  /// still being confirmed; null when none. A loan Spideli withholds from
  /// (F18) needs its schedule [installments]: none is said to be available
  /// until it is read ([known]).
  static String? _myLending(Loan l, List<Map<String, dynamic>> fundings, {List<Map<String, dynamic>>? installments, bool known = true}) {
    int sum(bool Function(String) f) => fundings.where((x) => f(x['status']?.toString() ?? '')).fold(0, (s, x) => s + FinanceSummary.intOf(x['amount']));
    final int done = sum((s) => s == 'succeeded');
    final int confirming = sum((s) => s == 'pending' || s == 'processing');
    final int available = known ? LenderShare.available(l, fundings, installments: installments) : 0;
    if (done > 0) {
      return [
        '${"You lent".tr} ${FinanceMoney.format(done, l.currency)}',
        if (available > 0) '${"Available to collect".tr} ${FinanceMoney.format(available, l.currency)}',
      ].join(' · ');
    }
    if (confirming > 0) return "@amount being confirmed".trParams({'amount': FinanceMoney.format(confirming, l.currency)});
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (!lent) return _tile(null);
    if (!LenderShare.withholds(loan)) return _withFundings(null, true);
    // Spideli's commission (F18) is worked out from the schedule.
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: FinanceLendingService.schedule(loan.id),
      builder: (context, ss) => _withFundings(ss.data, ss.hasData),
    );
  }

  Widget _withFundings(List<Map<String, dynamic>>? installments, bool known) => StreamBuilder<List<Map<String, dynamic>>>(
        stream: FinanceLendingService.myFundings(loan.id),
        builder: (context, snap) => _tile(snap.data == null ? null : _myLending(loan, snap.data!, installments: installments, known: known)),
      );

  Widget _tile(String? mine) {
    final l = loan;
    final bool late = l.status == 'overdue' || l.status == 'defaulted';
    final bool closed = l.status == 'rejected' || l.status == 'cancelled';
    return FinListTile(
      icon: Icons.handshake_outlined,
      iconTone: late ? DsTone.danger : (closed ? DsTone.neutral : DsTone.brand),
      title: GroupLabels.purpose(l.purpose).tr,
      subtitle: [
        // F38: a loan with the borrower's terms has installments and a last day, no period (F73: and the duration picked).
        l.termsChosenByBorrower ? _termsUntil(l.durationChoice, l.borrowerInstallments, l.finalRepaymentDate) : _monthsLabel(l.durationMonths),
        ?_groupOf(l),
        ?mine,
        if (l.outstandingAmount > 0) '${"Still to repay".tr} ${FinanceMoney.format(l.outstandingAmount, l.currency)}',
      ].join(' · '),
      amount: FinanceMoney.format(l.amount, l.currency),
      status: l.status,
      statusLabel: LoanActions.labelOf(l).tr,
      chevron: true,
      onTap: () => Get.to(() => LoanScreen(loanId: l.id)),
    );
  }
}

/// The loans the user guarantees (F35), newest first: whose, where each one
/// is, what is late now, what the user paid for it and what its borrower
/// owes them back. A tap opens the loan.
class GuaranteedList extends StatefulWidget {
  const GuaranteedList({super.key});

  @override
  State<GuaranteedList> createState() => _GuaranteedListState();
}

class _GuaranteedListState extends State<GuaranteedList> {
  late Stream<List<Loan>> _stream = FinanceLendingService.guaranteed();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Loan>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) return FinState.error("Could not load the loans.".tr, onRetry: () => setState(() => _stream = FinanceLendingService.guaranteed()));
        if (!snap.hasData) return FinState.loading();
        final loans = snap.data!;
        if (loans.isEmpty) return FinState.empty(Icons.verified_user_outlined, "You do not guarantee any loan.".tr);
        return FinSection(
          top: DsSpace.lg,
          divided: true,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
          // Made again once its loan is paid out: its schedule and debt are read from then on.
          children: [for (final l in loans) _GuaranteedRow(key: ValueKey('${l.id}:${_paidOut(l)}'), loan: l)],
        );
      },
    );
  }
}

/// One loan the user guarantees, with its schedule and what its borrower
/// owes them read live once it was paid out (nothing can be late before).
class _GuaranteedRow extends StatefulWidget {
  final Loan loan;

  const _GuaranteedRow({super.key, required this.loan});

  @override
  State<_GuaranteedRow> createState() => _GuaranteedRowState();
}

class _GuaranteedRowState extends State<_GuaranteedRow> {
  late final bool _live = _paidOut(widget.loan);
  late final Stream<List<Map<String, dynamic>>> _schedule = _live ? FinanceLendingService.schedule(widget.loan.id) : const Stream.empty();
  late final Stream<GuarantorDebt?> _debt = _live ? FinanceLendingService.guarantorDebt(widget.loan.id) : const Stream.empty();

  @override
  Widget build(BuildContext context) {
    final l = widget.loan;
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _schedule,
      builder: (context, ss) => StreamBuilder<GuarantorDebt?>(
        stream: _debt,
        builder: (context, ds) => FinancePersonName(
          uid: l.borrowerId,
          builder: (context, name, mark) => GuaranteeTile(
            loan: l,
            // The name the loan keeps, else the person's (F33).
            borrowerName: financeNameOf(l.borrowerName.isNotEmpty ? l.borrowerName : name, mark, "Member".tr),
            mark: mark,
            overdue: GuarantorLate.overdue(ss.data ?? const [], DateTime.now()),
            debt: ds.data,
            onTap: () => Get.to(() => LoanScreen(loanId: l.id)),
          ),
        ),
      ),
    );
  }
}

/// One loan the user guarantees (F35): the borrower's name and badge, the
/// loan's purpose, amount and status and, when there is any, what is late
/// now ([overdue]), what the user paid for it (`guarantorPaidAmount`) and
/// what the borrower owes them back ([debt], while owed).
class GuaranteeTile extends StatelessWidget {
  final Loan loan;
  final String borrowerName;
  final AccountMark mark;
  final int overdue;
  final GuarantorDebt? debt;
  final VoidCallback? onTap;

  const GuaranteeTile({super.key, required this.loan, required this.borrowerName, this.mark = AccountMark.none, this.overdue = 0, this.debt, this.onTap});

  @override
  Widget build(BuildContext context) {
    final l = loan;
    final String cur = l.currency;
    final int owedBack = debt?.owed ?? 0;
    final c = DsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinListTile(
          icon: Icons.verified_user_outlined,
          iconTone: overdue > 0 ? DsTone.danger : DsTone.brand,
          title: borrowerName,
          titleMark: mark,
          subtitle: '${GroupLabels.purpose(l.purpose).tr} · ${FinanceMoney.format(l.amount, cur)}',
          status: l.status,
          statusLabel: LoanActions.labelOf(l).tr,
          chevron: true,
          onTap: onTap,
        ),
        if (overdue > 0 || l.guarantorPaidAmount > 0 || owedBack > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (overdue > 0) FinRow("Overdue now".tr, FinanceMoney.format(overdue, cur), valueColor: c.dangerStrong),
                if (l.guarantorPaidAmount > 0) FinRow("Paid by you".tr, FinanceMoney.format(l.guarantorPaidAmount, cur)),
                if (owedBack > 0) FinRow("Owed back to you".tr, FinanceMoney.format(owedBack, cur)),
              ],
            ),
          ),
      ],
    );
  }
}

/// A supporting photo of a loan request: sent once uploaded and added to the loan.
class _Doc {
  final File file;

  /// Its number in the names saved on the loan ("Document 2"), fixed once
  /// the request is created so a retry keeps the same names.
  int? number;

  /// Where it was uploaded (a retry only adds it to the loan).
  String? path;
  bool sent = false;

  _Doc(this.file);
}

/// A loan request: group, amount, terms and an estimated schedule.
///
/// F38: where the region lets borrowers choose ([LendingConfig.borrowerTerms]
/// on), the form asks the rate they propose, the number of installments and
/// the day of the last one instead of a duration and a frequency, and the
/// borrower confirms the schedule those give before the request is sent.
/// Anywhere else it is as before.
class LoanApplyScreen extends StatefulWidget {
  final LendingConfig config;

  const LoanApplyScreen({super.key, required this.config});

  /// Tests: chooses the last repayment date instead of the date picker.
  @visibleForTesting
  static Future<DateTime?> Function(DateTime initial, DateTime first, DateTime last)? debugPickDate;

  @override
  State<LoanApplyScreen> createState() => _LoanApplyScreenState();
}

class _LoanApplyScreenState extends State<LoanApplyScreen> {
  static const int _maxDocuments = 5;

  final _amount = TextEditingController();
  final _description = TextEditingController();
  final _guarantorEmail = TextEditingController();
  late String _currency = FinanceRegion.defaultCurrency(widget.config.currencies);
  late String _purpose = widget.config.purposes.first;
  // (A region where the borrower chooses the terms may list no duration and no frequency: F38.)
  late int _months = widget.config.durationsMonths.firstOrNull ?? 0;
  late String _frequency = widget.config.repaymentFrequencies.firstOrNull ?? Frequency.monthly;

  // ---- F38: the borrower's own terms.

  /// The region's limits; on: the form asks the borrower's terms.
  BorrowerTerms get _limits => widget.config.borrowerTerms;
  bool get _ownTerms => _limits.enabled;

  /// F73: how the rate is charged, one of the region's
  /// [BorrowerTerms.interestTypes]: a year over the loan's days unless the
  /// region offers only a rate charged once (the first it offers).
  late String _interestType = _limits.interestTypes.first;

  /// The rate the borrower proposes, in % ([_interestType]: a year, or once
  /// on the amount): the region's own when that type's lowest and highest
  /// are the same.
  late final _rate = TextEditingController(text: _ownTerms && _fixedRate(_interestType) ? LoanFees.label(_limits.maxPercentOf(_interestType)) : '');
  final _lastDateText = TextEditingController();

  /// In how many installments the loan is repaid (1: in one go).
  int _count = 1;

  /// The day of the last installment, picked on the calendar ('Custom date').
  DateTime? _lastDate;

  /// F73: the duration chosen among the region's listed ones
  /// ([BorrowerTerms.durationsOn]): null none yet, 0 'Custom date'
  /// ([_lastDate]), else that many months from the request
  /// ([BorrowerTerms.monthsDay]). [_choiceOn] says which one applies.
  int? _termMonths;

  /// The confirmation of the borrower's terms is open: a second tap is ignored.
  bool _confirming = false;

  String _destination = 'group'; // 'group' | 'loan_centre'
  String? _groupId;
  bool _anonymous = true;
  String? _guarantorUserId;
  FinancePerson? _guarantorPerson;
  bool _searchingGuarantor = false;
  String? _guarantorError;
  /// Client point 41: the member's salary in the chosen Professional
  /// tontine (`member_salaries`), once read ([_salaryRead]); [_salaryFailed]
  /// when it could not be.
  MemberSalary? _salary;
  bool _salaryRead = false;
  bool _salaryFailed = false;

  /// The type of the chosen tontine (group, association, professional).
  String? _groupType;

  /// F41: a Group tontine's region's `group.guarantorRequired` (null until
  /// read: required), and a Professional or an Association tontine's
  /// sponsor's name ('' unnamed, null until read).
  bool? _groupGuarantorSetting;
  String? _sponsorName;
  bool _showSchedule = false;
  final List<_Doc> _documents = [];
  late Stream<List<Tontine>> _groups = FinanceGroupService.myTontines();

  /// Spideli's fees on this request (F18), for the user's risk band: shown
  /// once read, never in the way of the form.
  late final Future<LoanFees> _fees = FinanceLendingService.feesFor(widget.config);

  /// The id of this request, chosen once: a retry after a lost answer
  /// writes the same request (create-only), never a second one.
  late final String _newId = FinanceLendingService.newLoanId();

  /// The request once created. Once set, a retry only sends the documents
  /// still missing: the request is never sent twice.
  String? _loanId;

  /// The request or the document upload is under way: a second tap is ignored.
  bool _applying = false;

  /// The chosen group has no member but the user.
  bool _alone = false;

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _guarantorEmail.dispose();
    _rate.dispose();
    _lastDateText.dispose();
    super.dispose();
  }

  /// F38: the rate typed ("8", "7.5" or "7,5"); null when it is not a number.
  double? get _typedRate {
    final String t = _rate.text.trim().replaceAll(',', '.');
    return RegExp(r'^\d+(\.\d+)?$').hasMatch(t) ? double.tryParse(t) : null;
  }

  /// F73: the region's lowest and highest rate of [type] are the same: that
  /// rate is shown, not asked.
  bool _fixedRate(String type) => _limits.minPercentOf(type) == _limits.maxPercentOf(type);

  /// F38: the rate, when it is within the region's limits (F73: those of
  /// the type chosen).
  double? get _validRate {
    final double min = _limits.minPercentOf(_interestType), max = _limits.maxPercentOf(_interestType);
    // One rate in the region: that one, shown but not asked (its label may
    // be rounded).
    if (min == max) return max;
    final double? v = _typedRate;
    return v == null || v < min || v > max ? null : v;
  }

  /// F73: the borrower chooses how the rate is charged; a rate fixed by the
  /// region for that type is filled in, and one filled in for the other
  /// type is taken away.
  void _chooseInterestType(String type) => setState(() {
        if (type == _interestType) return;
        final bool wasFixed = _fixedRate(_interestType);
        _interestType = type;
        if (_fixedRate(type)) {
          _rate.text = LoanFees.label(_limits.maxPercentOf(type));
        } else if (wasFixed) {
          _rate.clear();
        }
      });

  /// F73: the duration that applies on [now]: the listed one chosen (while
  /// the region still lists it), 0 for a day on the calendar ('Custom date',
  /// unless the region allows only its list), null before either. A region
  /// that lists no duration asks only the day (F38).
  int? _choiceOn(DateTime now) {
    final List<int> listed = _limits.durationsOn(now);
    if (listed.isEmpty) return _limits.customAllowed ? 0 : null;
    final int? m = _termMonths;
    if (m == 0) return _limits.customAllowed ? 0 : null;
    return m != null && listed.contains(m) ? m : null;
  }

  /// F73: the day of the last installment of a request made on [now]: the
  /// chosen duration's, or the day picked for 'Custom date'; null before
  /// either.
  DateTime? _finalDayOn(DateTime now) {
    final int? m = _choiceOn(now);
    return m == null ? null : (m == 0 ? _lastDate : _limits.monthsDay(now, m));
  }

  /// Client point 73: the most installments the chosen duration leaves (the
  /// whole allowed period before one is chosen).
  int _mostOn(DateTime now) {
    final DateTime? day = _finalDayOn(now);
    return day == null ? _limits.mostInstallments(now) : _limits.mostInstallmentsUntil(now, day);
  }

  /// F38: the number of installments, never more than a request made on
  /// [now] can have (client point 73: than its duration leaves; a count
  /// chosen earlier comes down to that).
  int _installmentsOn(DateTime now) => math.min(_count, _mostOn(now));

  /// F38: the day chosen for the last installment, when a request made on
  /// [now] may ask for it: far enough for the installments, and within the
  /// region's months.
  DateTime? _validLastDate(DateTime now) {
    final DateTime? d = _finalDayOn(now);
    if (d == null) return null;
    return d.isBefore(_limits.earliestFinalDay(now, _installmentsOn(now))) || d.isAfter(_limits.latestFinalDay(now)) ? null : d;
  }

  /// F38: the terms to send, when each is within the region's limits (F73:
  /// with the type of interest and the listed duration chosen).
  BorrowerLoanTerms? _termsOn(DateTime now) {
    final double? rate = _validRate;
    final DateTime? day = _validLastDate(now);
    final int? m = _choiceOn(now);
    return rate == null || day == null || m == null
        ? null
        : BorrowerLoanTerms(
            interestPercent: rate,
            installmentCount: _installmentsOn(now),
            finalDate: day,
            interestType: _interestType,
            listedMonths: m > 0 ? m : null,
            // F73-6: F38 alone keeps no duration (none shown, none sent).
            f73Fields: _limits.f73Choices,
          );
  }

  /// F38: the borrower picks the day of the last installment ('Custom
  /// date'). F73 section 3.1: from today + the installments chosen x the
  /// region's days between them, to today + its months; a day that leaves
  /// fewer installments brings the count down.
  Future<void> _pickLastDate() async {
    final DateTime now = DateTime.now();
    final DateTime first = _limits.earliestFinalDay(now, _installmentsOn(now)), last = _limits.latestFinalDay(now);
    if (first.isAfter(last)) return;
    final DateTime? chosen = _lastDate;
    final DateTime initial = chosen == null || chosen.isBefore(first) ? first : (chosen.isAfter(last) ? last : chosen);
    final pick = LoanApplyScreen.debugPickDate;
    final DateTime? d = pick != null ? await pick(initial, first, last) : await finPickDate(context, initial: initial, first: first, last: last);
    if (d == null || !mounted) return;
    setState(() {
      _lastDate = LoanCalculator.dayOf(d);
      _lastDateText.text = _date(_lastDate);
    });
  }

  /// The amount, when valid and within the configured limits.
  int? get _validAmount {
    final int? v = FinanceAmount.parse(_amount.text, _currency);
    final int? max = _destination == 'loan_centre' && widget.config.loanCentreMaxAmount.containsKey(_currency)
        ? widget.config.loanCentreMaxAmount[_currency]
        : widget.config.maxFor(_currency);
    return v == null || v < widget.config.minFor(_currency) || (max != null && v > max) ? null : v;
  }

  /// Whether this request must name a guarantor (client point 41), decided
  /// by the same rule the request is checked with: the Loan Centre's setting,
  /// or a Group tontine. An Association or a Professional tontine asks for
  /// none.
  bool get _guarantorRequired => _destination == 'loan_centre'
      ? LoanChecks.guarantorRequired(widget.config, isPublic: true)
      : _groupId != null && LoanChecks.guarantorRequired(widget.config, isPublic: false, tontineType: _groupType, groupSetting: _groupGuarantorSetting);

  /// F41: the chosen tontine asks for no guarantor: its sponsor answers for
  /// its loans (a Professional or an Association tontine).
  bool get _sponsorAnswers => _destination == 'group' && _groupId != null && LoanChecks.sponsorAnswers(_groupType);

  /// F41: what tontine [t] needs: its sponsor's name (Professional,
  /// Association), or its region's guarantor setting (Group). An answer for
  /// a tontine no longer chosen is dropped.
  Future<void> _loadGuarantorRule(Tontine t) async {
    if (LoanChecks.sponsorAnswers(t.type)) {
      final String name = await FinanceLendingService.sponsorName(t.sponsorId);
      if (mounted && _groupId == t.id) setState(() => _sponsorName = name);
      return;
    }
    bool? setting;
    try {
      setting = await FinanceGroupService.groupGuarantorRequired(regionId: t.regionId.isNotEmpty ? t.regionId : null);
    } catch (_) {
      setting = null; // Unread: required, as the request decides it then.
    }
    if (mounted && _groupId == t.id) setState(() => _groupGuarantorSetting = setting);
  }

  bool get _professional => _destination == 'group' && _groupId != null && (_groupType ?? '').trim() == 'professional';

  /// Why a Professional tontine refuses the request because of the salary
  /// (as the request checks it: [LoanChecks.salaryProblem]); null once read
  /// and fine, or for any other destination.
  String? get _salaryProblem => _professional && _salaryRead && !_salaryFailed ? LoanChecks.salaryProblem(_salary, _currency) : null;

  /// A third of the confirmed salary, in its currency.
  int? get _salaryCap => _professional && _salaryProblem == null && _salary != null && _salary!.isConfirmed ? _salary!.loanCap : null;

  void _forgetSalary() {
    _salary = null;
    _salaryRead = false;
    _salaryFailed = false;
  }

  /// Reads the member's salary in [tontineId]; an answer for a tontine no
  /// longer chosen is dropped. Its currency is chosen when offered.
  Future<void> _loadSalary(String tontineId) async {
    setState(_forgetSalary);
    MemberSalary? salary;
    bool failed = false;
    try {
      salary = await FinanceGroupService.mySalary(tontineId).first.timeout(const Duration(seconds: 20));
    } catch (_) {
      failed = true;
    }
    if (!mounted || _groupId != tontineId || !_professional) return;
    setState(() {
      _salary = salary;
      _salaryRead = true;
      _salaryFailed = failed;
      if (salary != null && salary.isConfirmed && widget.config.currencies.contains(salary.currency)) _currency = salary.currency;
    });
  }

  /// Whether the Guarantor section is on the form.
  bool get _asksGuarantor => _destination == 'loan_centre' || _guarantorRequired;

  /// The guarantor sent with the request: never one verified earlier for
  /// another destination, whose field is no longer on the form.
  String? get _guarantorToSend => _asksGuarantor ? _guarantorUserId : null;

  List<String> _missing() => [
        if (_destination == 'group' && (_groupId == null || _alone)) "Group".tr,
        if (_validAmount == null) "Amount".tr,
        // F38: the borrower's own terms.
        if (_ownTerms && _validRate == null) "Interest rate".tr,
        // F73: a duration first (where the region lists some), then (a
        // custom date) its day.
        if (_ownTerms && _choiceOn(DateTime.now()) == null)
          "Duration".tr
        else if (_ownTerms && _validLastDate(DateTime.now()) == null)
          "Last repayment date".tr,
        if (_guarantorRequired && (_guarantorUserId == null || _guarantorUserId!.isEmpty)) "Guarantor".tr,
        if (_professional && (!_salaryRead || _salaryFailed || _salaryProblem != null)) "Confirmed salary".tr,
        if (_salaryCap != null && _validAmount != null && _validAmount! > _salaryCap!) "Amount exceeds salary cap (⅓)".tr,
      ];

  Future<void> _lookupGuarantor() async {
    final email = _guarantorEmail.text.trim();
    if (email.isEmpty) return;
    setState(() {
      _searchingGuarantor = true;
      _guarantorError = null;
    });
    try {
      final p = await FinancePeople.byEmail(email);
      if (!mounted) return;
      if (p == null) {
        setState(() {
          _guarantorPerson = null;
          _guarantorUserId = null;
          _guarantorError = "No user found with this email.";
        });
      } else if (p.uid == FinanceService.uid) {
        setState(() {
          _guarantorPerson = null;
          _guarantorUserId = null;
          _guarantorError = "You cannot be your own guarantor.";
        });
      } else {
        setState(() {
          _guarantorPerson = p;
          _guarantorUserId = p.uid;
          _guarantorError = null;
        });
      }
    } finally {
      if (mounted) setState(() => _searchingGuarantor = false);
    }
  }

  Future<void> _addDocument(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 2400);
      if (picked != null && mounted) setState(() => _documents.add(_Doc(File(picked.path))));
    } on PlatformException catch (e) {
      final bool denied = e.code.contains('denied');
      ShowToastDialog.showToast((denied
              ? (source == ImageSource.camera
                  ? "Allow access to the camera in your phone settings to take a photo."
                  : "Allow access to your photos in your phone settings to add a document.")
              : "Could not add this photo. Please try again.")
          .tr);
    } catch (_) {
      ShowToastDialog.showToast("Could not add this photo. Please try again.".tr);
    }
  }

  Future<void> _submit() async {
    final int? amount = _validAmount;
    // A double tap must not send it twice (the id keeps a retry to one request).
    if (_applying) return;
    if (_loanId == null) {
      if (_missing().isNotEmpty || amount == null || _confirming) return;
      // F38: the terms the borrower chose, as they are now.
      final BorrowerLoanTerms? terms = _ownTerms ? _termsOn(DateTime.now()) : null;
      if (_ownTerms && terms == null) return;
      // F33: the guarantor is asked only while their account exists.
      final String? guarantor = _guarantorToSend;
      if (guarantor != null && await financeStopIfDeleted(guarantor)) return;
      if (!mounted || _applying || _confirming) return;
      // F38: the borrower reads what their terms give, and confirms them.
      if (terms != null) {
        _confirming = true;
        final bool confirmed;
        try {
          confirmed = await _confirmTerms(amount, terms);
        } finally {
          _confirming = false;
        }
        if (!confirmed || !mounted || _applying) return;
      }
      setState(() => _applying = true);
      final ok = await _run(() => FinanceLendingService.apply(
            loanId: _newId,
            config: widget.config,
            amount: amount,
            currency: _currency,
            purpose: _purpose,
            durationMonths: terms == null ? _months : 0,
            repaymentFrequency: terms == null ? _frequency : '',
            groupId: _destination == 'group' ? _groupId : null,
            description: _description.text.trim(),
            visibility: _destination == 'loan_centre' ? 'public' : 'group',
            anonymous: _anonymous,
            guarantorUserId: _guarantorToSend,
            terms: terms,
          ));
      _applying = false;
      if (!mounted) return;
      setState(() {});
      if (!ok) return;
      setState(() {
        _loanId = _newId;
        for (final (i, d) in _documents.indexed) {
          d.number = i + 1;
        }
      });
    }
    await _sendDocuments();
  }

  /// Uploads and adds every document not sent yet; a failed one stays to retry.
  Future<void> _sendDocuments() async {
    final String id = _loanId!;
    final pending = _documents.where((d) => !d.sent).toList();
    if (_applying) return;
    if (pending.isNotEmpty) {
      setState(() => _applying = true);
      await FinanceUi.run(() async {
        for (final d in pending) {
          try {
            d.path ??= await FinanceLendingService.uploadDocument(id, d.file, d.number ?? 0);
            await FinanceLendingService.registerDocument(id, d.path!, '${"Document".tr} ${d.number}');
            d.sent = true;
          } catch (e) {
            // Kept for "Try again"; the others are still sent, unless the
            // connection is gone (F27).
            if (TransactionGuard.failureOf(e) != TransactionFailure.refused) rethrow;
          }
        }
      }, limit: FinanceUi.uploadLimit);
      _applying = false;
    }
    if (!mounted) return;
    if (_documents.every((d) => d.sent)) {
      _open();
    } else {
      setState(() {});
    }
  }

  void _open() {
    ShowToastDialog.showToast("Loan request sent".tr);
    Get.off(() => LoanScreen(loanId: _loanId!));
  }

  /// F38: the schedule the borrower's [terms] give for [amount], were the
  /// loan paid out on [now] (the binding amounts are the agreement's, the
  /// binding dates the pay-out's).
  LoanEstimate _ownEstimate(int amount, BorrowerLoanTerms terms, DateTime now) => LoanCalculator.custom(
        principal: amount,
        count: terms.installmentCount,
        start: now,
        finalDate: terms.finalRepaymentDate,
        minDaysBetween: _limits.minDaysBetween,
        method: widget.config.interestMethod,
        annualPercent: terms.interestPercent,
        feePercent: widget.config.feePercent,
        oneTime: terms.isOneTime,
      );

  /// F38: the borrower's own terms, asked in place of a duration and a
  /// frequency: the rate they propose, in how many installments they repay
  /// and the day of the last one, each with what the region allows. F73
  /// (APP-SPEC-F73 section 3.1): the duration first, one of the region's
  /// listed ones (its last day then shown, not asked) or 'Custom date' (a
  /// day on the calendar, unless the region allows only its list; a region
  /// that lists none asks only the day, as F38); the installments that
  /// duration leaves; how the rate is charged, when the region offers both
  /// ways; then "Interest rate (%)" with one line under it saying how it is
  /// applied and that type's limits. The grey window of days shows only
  /// while a custom day is being chosen.
  List<Widget> _termsFields(DateTime now) {
    final int count = _installmentsOn(now);
    final List<int> listed = _limits.durationsOn(now);
    final int? choice = _choiceOn(now);
    final DateTime first = _limits.earliestFinalDay(now, count), last = _limits.latestFinalDay(now);
    // "A year, over the loan's duration · from 5 % to 12 %": each rate kept
    // left to right with its sign, as "8 % a year" is.
    final bool once = _interestType == BorrowerTerms.interestOneTime;
    final String rates = (once ? "Once on the amount, whatever the duration · from @min to @max" : "A year, over the loan's duration · from @min to @max").trParams({
      'min': ltr('${LoanFees.label(_limits.minPercentOf(_interestType))} %'),
      'max': ltr('${LoanFees.label(_limits.maxPercentOf(_interestType))} %'),
    });
    final bool rateWrong = _rate.text.trim().isNotEmpty && _validRate == null;
    final String days = "From @first to @last".trParams({'first': _date(first), 'last': _date(last)});
    // A day picked earlier may no longer be one the region allows (the form
    // was left open): said in red, with the allowed window.
    final DateTime? chosen = _lastDate;
    final String? dayWrong = chosen == null
        ? null
        : chosen.isBefore(first)
            ? 'loan_date_too_early'
            : (chosen.isAfter(last) ? 'loan_date_too_late' : null);
    return [
      if (listed.isNotEmpty) ...[
        DsFieldLabel("Duration".tr, required: true),
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.xs,
          children: [
            for (final m in listed) ChoiceChip(label: Text(_monthsLabel(m)), selected: choice == m, onSelected: (_) => setState(() => _termMonths = m)),
            if (_limits.customAllowed) ChoiceChip(label: Text("Custom date".tr), selected: choice == 0, onSelected: (_) => setState(() => _termMonths = 0)),
          ],
        ),
        const DsGap(DsSpace.md),
      ],
      // A listed duration sets the last day itself: shown, not asked.
      if (choice != null && choice > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.md),
          child: Text(
            "Last repayment: @date".trParams({'date': _date(_limits.monthsDay(now, choice))}),
            style: DsTypography.bodyStrong.copyWith(color: DsColors.of(context).textPrimary),
          ),
        ),
      // The grey window only while the day is being chosen (F73 section
      // 3.1 item 5); the calendar keeps to it.
      if (choice == 0)
        DsTextField(
          label: "Last repayment date".tr,
          controller: _lastDateText,
          readOnly: true,
          requiredMark: true,
          hint: "Choose a date".tr,
          suffix: const Icon(Icons.event_outlined, size: 18),
          helper: chosen == null ? days : null,
          errorText: dayWrong == null ? null : '${_error(dayWrong)} $days',
          onTap: _pickLastDate,
        ),
      FinPickerField<int>(
        label: "Number of installments".tr,
        requiredMark: true,
        value: count,
        options: [for (int n = 1; n <= _mostOn(now); n++) (n, n == 1 ? '1 (${"in one go".tr})' : '$n')],
        onChanged: (n) => setState(() => _count = n),
      ),
      // Only when the region offers both ways (F73 question 1: one way, no choice).
      if (_limits.interestTypes.length > 1) ...[
        DsFieldLabel("Interest type".tr, required: true),
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.xs,
          children: [
            for (final (type, label) in const [(BorrowerTerms.interestPerDuration, "Spread over the duration"), (BorrowerTerms.interestOneTime, "Charged once on the amount")])
              if (_limits.interestTypes.contains(type)) ChoiceChip(label: Text(label.tr), selected: _interestType == type, onSelected: (_) => _chooseInterestType(type)),
          ],
        ),
        const DsGap(DsSpace.md),
      ],
      DsTextField(
        label: "Interest rate (%)".tr,
        controller: _rate,
        requiredMark: true,
        // Nothing to choose when the region's lowest and highest are the same.
        enabled: !_fixedRate(_interestType),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [TextInputFormatter.withFunction((before, after) => RegExp(r'^\d{0,3}([.,]\d{0,2})?$').hasMatch(after.text) ? after : before)],
        helper: rateWrong ? null : rates,
        errorText: rateWrong ? rates : null,
        onChanged: (_) => setState(() {}),
      ),
    ];
  }

  /// F38: what the borrower's [terms] give for [amount], read and confirmed
  /// before the request is sent: every installment's date and amount (those
  /// of a pay-out today), the total interest, Spideli's fees (F18) and the
  /// total to repay. True when the borrower confirms.
  Future<bool> _confirmTerms(int amount, BorrowerLoanTerms terms) async {
    final cfg = widget.config;
    final String cur = _currency;
    final LoanEstimate e = _ownEstimate(amount, terms, DateTime.now());
    final bool? ok = await finSheet<bool>(
      title: "Send this loan request?".tr,
      actions: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DsButton.primary(label: "Send my request".tr, expand: true, onPressed: () => Get.back(result: true)),
          DsButton.ghost(label: "Change".tr, expand: true, onPressed: () => Get.back(result: false)),
        ],
      ),
      child: Builder(
        builder: (context) {
          final c = DsColors.of(context);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: DsSpace.md),
                child: Text(
                  "These are the terms you propose. They cannot be changed once the request is sent.".tr,
                  style: DsTypography.body.copyWith(color: c.textSecondary),
                ),
              ),
              FinRow("Amount".tr, FinanceMoney.format(amount, cur)),
              FinRow("Interest".tr, _rateText(terms.interestPercent, oneTime: terms.isOneTime), sub: _interestSub(terms.isOneTime, cfg.interestMethod)),
              // F73: the duration picked ("6 months", or "Custom date").
              if (_durationText(terms.durationChoice, custom: "Custom date") case final String d) FinRow("Duration".tr, d),
              FinRow("Number of installments".tr, '${e.installments.length}'),
              FinRow("Last repayment date".tr, _date(e.installments.last.dueDate)),
              Divider(height: DsSpace.lg, color: c.divider),
              const _PaidOutTodayCaption(),
              for (final i in e.installments) FinRow('${i.number}. ${_date(i.dueDate)}', FinanceMoney.format(i.total, cur)),
              Divider(height: DsSpace.lg, color: c.divider),
              FinRow("Total interest".tr, FinanceMoney.format(e.totalInterest, cur)),
              // Spideli's fees (F18), as the form shows them: once read, the
              // admin's fee alone if they could not be.
              FutureBuilder<LoanFees>(
                future: _fees,
                builder: (context, fs) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (fs.hasError) FinRow("Fee".tr, FinanceMoney.format(e.fee, cur)),
                    if (fs.data case final fees?) ..._feeRows(fees, amount, cur, received: "You receive"),
                  ],
                ),
              ),
              FinRow("Total to repay".tr, FinanceMoney.format(e.totalRepaid, cur), strong: true),
              FinNotice(
                "This is an estimate. The binding amounts, dates and fees are in the loan agreement you accept before any money is paid out.".tr,
                title: "Estimate".tr,
              ),
            ],
          );
        },
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.config;
    final int? amount = _validAmount;
    final now = DateTime.now();
    final bool sent = _loanId != null;
    final int unsent = _documents.where((d) => !d.sent).length;
    final missing = _missing();
    // F38: with the borrower's own terms, the schedule they give once each
    // of them is within the region's limits.
    final BorrowerLoanTerms? terms = _ownTerms ? _termsOn(now) : null;
    final LoanEstimate? estimate = amount == null
        ? null
        : _ownTerms
            ? (terms == null ? null : _ownEstimate(amount, terms, now))
            : LoanCalculator.estimate(
                principal: amount,
                months: _months,
                frequency: _frequency,
                method: cfg.interestMethod,
                annualPercent: cfg.annualInterestPercent,
                feePercent: cfg.feePercent,
                firstDue: Frequency.next(now, _frequency),
              );
    return FinScaffold(
      title: "Request a loan".tr,
      bottomBar: DsStickyBar(
        child: sent
            // The request exists; only documents are left to send.
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DsButton.primary(label: "Try again".tr, icon: Icons.refresh_rounded, size: DsButtonSize.lg, expand: true, onPressed: _applying ? null : _sendDocuments),
                  DsButton.ghost(label: "Continue without them".tr, expand: true, onPressed: () => Get.off(() => LoanScreen(loanId: _loanId!))),
                ],
              )
            : FinanceKycGate(
                builder: (context, verified) => _LoanGate(
                  builder: (context, restricted) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FinMissing(missing),
                      DsButton.primary(
                        label: "Send my request".tr,
                        size: DsButtonSize.lg,
                        expand: true,
                        onPressed: verified && !restricted && !_applying && missing.isEmpty ? _submit : null,
                      ),
                    ],
                  ),
                ),
              ),
      ),
      body: FinBody(
        children: [
          if (!sent) const _RestrictionNotice(),
          if (sent)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.lg),
              child: DsInlineAlert(
                tone: DsTone.warning,
                title: "Your loan request was sent".tr,
                message: "@n of your documents could not be added. Try again, or continue without them.".trParams({'n': '$unsent'}),
              ),
            ),
          // Once the request is sent its terms can no longer change here.
          IgnorePointer(
            ignoring: sent,
            child: Opacity(
              opacity: sent ? 0.6 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _groupSection(),
                  if (_asksGuarantor)
                    FinSection(
                      title: "Guarantor".tr,
                      padding: _formPadding,
                      children: [
                        _Hint(_guarantorRequired
                            ? "A guarantor is required. An invitation will be sent to confirm their guarantee.".tr
                            : "A guarantor is optional. If you name one, an invitation will be sent to confirm their guarantee.".tr),
                        Row(
                          children: [
                            Expanded(
                              child: DsTextField(
                                label: "Guarantor Spideli Email".tr,
                                controller: _guarantorEmail,
                                requiredMark: _guarantorRequired,
                                keyboardType: TextInputType.emailAddress,
                              ),
                            ),
                            const DsGap(DsSpace.sm),
                            Padding(
                              padding: const EdgeInsets.only(top: 8.0),
                              child: DsButton.secondary(
                                label: "Verify".tr,
                                size: DsButtonSize.md,
                                loading: _searchingGuarantor,
                                onPressed: _lookupGuarantor,
                              ),
                            ),
                          ],
                        ),
                        if (_guarantorPerson != null)
                          // "Account found": a Spideli account uses this email.
                          // The badge after the name is its KYC (client point 111, F33).
                          FinanceMarkOf(
                            uid: _guarantorPerson!.uid,
                            builder: (context, mark) => FinListTile(
                              icon: Icons.person_outline_rounded,
                              iconTone: DsTone.success,
                              title: _guarantorPerson!.name,
                              titleMark: mark,
                              subtitle: _guarantorPerson!.email,
                              status: 'completed',
                              statusLabel: "Account found".tr,
                            ),
                          ),
                        if (_guarantorError != null)
                          DsInlineAlert(tone: DsTone.danger, message: _guarantorError!.tr),
                      ],
                    ),
                  FinSection(
                    title: "Loan".tr,
                    padding: _formPadding,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text("Anonymous Request".tr, style: DsTypography.bodyStrong),
                        subtitle: Text(
                          (_destination == 'loan_centre'
                                  ? "Hide your name and account identity from other members."
                                  : "Hide your name and account identity from other members and voters.")
                              .tr,
                          style: DsTypography.caption,
                        ),
                        value: _anonymous,
                        onChanged: (v) => setState(() => _anonymous = v),
                      ),
                      const DsGap(DsSpace.sm),
                      FinAmountField(
                        label: "Amount".tr,
                        controller: _amount,
                        currency: _currency,
                        currencies: cfg.currencies,
                        onCurrencyChanged: (v) => setState(() => _currency = v),
                        // The allowed range, before the user is refused.
                        min: cfg.minFor(_currency),
                        max: _destination == 'loan_centre' && cfg.loanCentreMaxAmount.containsKey(_currency)
                            ? cfg.loanCentreMaxAmount[_currency]
                            : cfg.maxFor(_currency),
                        onChanged: (_) => setState(() {}),
                      ),
                      DsDropdown<String>(
                        label: "Purpose".tr,
                        value: _purpose,
                        items: [for (final p in cfg.purposes) DropdownMenuItem(value: p, child: Text(GroupLabels.purpose(p).tr))],
                        onChanged: (v) => setState(() => _purpose = v ?? _purpose),
                      ),
                      // F38: the borrower's own terms where the region lets
                      // them choose; its durations and frequencies anywhere else.
                      if (_ownTerms)
                        ..._termsFields(now)
                      else ...[
                        DsFieldLabel("Duration".tr, required: true),
                        Wrap(
                          spacing: DsSpace.sm,
                          runSpacing: DsSpace.xs,
                          children: [
                            for (final m in cfg.durationsMonths) ChoiceChip(label: Text(_monthsLabel(m)), selected: _months == m, onSelected: (_) => setState(() => _months = m)),
                          ],
                        ),
                        const DsGap(DsSpace.md),
                        DsDropdown<String>(
                          label: "Repayments".tr,
                          value: _frequency,
                          items: [for (final f in cfg.repaymentFrequencies) DropdownMenuItem(value: f, child: Text(Frequency.label(f).tr))],
                          onChanged: (v) => setState(() => _frequency = v ?? _frequency),
                        ),
                      ],
                      DsTextField(label: "Why do you need this loan?".tr, controller: _description, maxLines: 3, bottomSpacing: 0),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (estimate != null && amount != null) ...[
            FutureBuilder<LoanFees>(
              future: _fees,
              builder: (context, fs) {
                final LoanFees? fees = fs.data;
                final feeRows = fees == null ? const <Widget>[] : _feeRows(fees, amount, _currency, received: "You receive");
                return FinSection(
                  title: "Estimated repayments".tr,
                  divided: true,
                  footnote: feeRows.isEmpty ? null : "You repay the full amount borrowed plus interest: Spideli's fees are taken from the pay-out.".tr,
                  children: [
                    // F38: the borrower's own terms have no period: the day
                    // of the last installment, and the rate they propose.
                    FinRow("Each installment".tr, FinanceMoney.format(estimate.installmentAmount, _currency), sub: _ownTerms ? null : Frequency.label(_frequency).tr),
                    FinRow("Number of installments".tr, '${estimate.installments.length}'),
                    if (_ownTerms) FinRow("Last repayment date".tr, _date(estimate.installments.last.dueDate)),
                    FinRow(
                      "Interest".tr,
                      terms != null ? _rateText(terms.interestPercent, oneTime: terms.isOneTime) : '${_pct(cfg.annualInterestPercent)} ${"a year".tr}',
                      sub: _interestSub(terms?.isOneTime ?? false, cfg.interestMethod),
                    ),
                    if (cfg.latePenaltyPercent > 0) FinRow("Late payment penalty".tr, _pct(cfg.latePenaltyPercent)),
                    FinRow("Total interest".tr, FinanceMoney.format(estimate.totalInterest, _currency)),
                    // Spideli's fees (F18) once read; the admin's fee alone if they
                    // could not be.
                    if (fs.hasError) FinRow("Fee".tr, FinanceMoney.format(estimate.fee, _currency)),
                    ...feeRows,
                    FinRow("Total to repay".tr, FinanceMoney.format(estimate.totalRepaid, _currency), strong: true),
                    _Toggle(
                      label: (_showSchedule ? "Hide the schedule" : "See the schedule").tr,
                      expanded: _showSchedule,
                      onTap: () => setState(() => _showSchedule = !_showSchedule),
                    ),
                    if (_showSchedule) ...[
                      if (_ownTerms) const _PaidOutTodayCaption(),
                      for (final i in estimate.installments) FinRow('${i.number}. ${_date(i.dueDate)}', FinanceMoney.format(i.total, _currency)),
                    ],
                  ],
                );
              },
            ),
            FinNotice(
              "This is an estimate. The binding amounts, dates and fees are in the loan agreement you accept before any money is paid out.".tr,
              title: "Estimate".tr,
            ),
          ],
          FinSection(
            title: "Supporting documents (optional)".tr,
            divided: true,
            footnote:
                '${(_destination == 'loan_centre' ? "Payslips, invoices, a business plan... Only the reviewers see them." : "Payslips, invoices, a business plan... Only the reviewers and your group's voters see them.").tr} ${"Up to @n photos.".trParams({'n': '$_maxDocuments'})}',
            children: [
              for (final (i, d) in _documents.indexed)
                FinListTile(
                  icon: d.sent ? Icons.check_circle_rounded : Icons.image_outlined,
                  iconTone: d.sent ? DsTone.success : (sent ? DsTone.warning : DsTone.brand),
                  title: '${"Document".tr} ${d.number ?? i + 1}',
                  subtitle: sent ? (d.sent ? "Added".tr : "Not added yet".tr) : null,
                  trailing: d.sent
                      ? null
                      : DsIconButton(icon: Icons.close_rounded, semanticLabel: "Remove".tr, onPressed: () => setState(() => _documents.removeAt(i))),
                ),
              if (!sent && _documents.length < _maxDocuments)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                  child: Wrap(
                    spacing: DsSpace.sm,
                    runSpacing: DsSpace.xs,
                    children: [
                      DsButton.ghost(label: "Camera".tr, icon: Icons.photo_camera_outlined, onPressed: () => _addDocument(ImageSource.camera)),
                      DsButton.ghost(label: "Gallery".tr, icon: Icons.photo_library_outlined, onPressed: () => _addDocument(ImageSource.gallery)),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// The group whose members vote: loading, failed (Retry), none (go to the
  /// tontines), or the choice.
  Widget _groupSection() {
    return FinSection(
      title: "Destination".tr,
      top: 0,
      padding: _formPadding,
      children: [
        DsFieldLabel("Where to request this loan".tr, required: true),
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.xs,
          children: [
            ChoiceChip(
              label: Text("Tontine Group".tr),
              selected: _destination == 'group',
              // Chosen again: the tontine and its salary stay.
              onSelected: (_) {
                if (_destination == 'group') return;
                setState(() {
                  _destination = 'group';
                  _forgetSalary();
                });
              },
            ),
            if (widget.config.loanCentreEnabled)
              ChoiceChip(
                label: Text("Loan Centre (Public)".tr),
                selected: _destination == 'loan_centre',
                onSelected: (_) => setState(() {
                  _destination = 'loan_centre';
                  _groupId = null;
                  _groupType = null;
                  _alone = false;
                  _forgetSalary();
                }),
              ),
          ],
        ),
        const DsGap(DsSpace.md),
        if (_destination == 'loan_centre')
          _Hint(_guarantorRequired
              ? "Requests in the Loan Centre are open to all platform members and require a guarantor.".tr
              : "Requests in the Loan Centre are open to all platform members.".tr)
        else
          StreamBuilder<List<Tontine>>(
            stream: _groups,
            builder: (context, snap) {
              final groups = (snap.data ?? const <Tontine>[]).where((t) => t.isActive || t.isForming).toList();
              if (snap.hasError) {
                return DsInlineAlert(
                  tone: DsTone.danger,
                  message: "Could not load your groups.".tr,
                  actionLabel: "Try again".tr,
                  onAction: () => setState(() => _groups = FinanceGroupService.myTontines()),
                );
              }
              if (!snap.hasData) {
                return DsDropdown<String>(label: "Group".tr, requiredMark: true, hint: "Loading your groups...".tr, value: null, items: const [], onChanged: null, bottomSpacing: 0);
              }
              if (groups.isEmpty) {
                return DsInlineAlert(
                  tone: DsTone.warning,
                  message: "You need to belong to a tontine group to borrow from its members.".tr,
                  actionLabel: "Open tontines".tr,
                  onAction: () => Get.to(() => const TontineListScreen()),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FinPickerField<String>(
                    label: "Group".tr,
                    requiredMark: true,
                    value: _groupId,
                    options: [for (final g in groups) (g.id, '${g.name} (${Tontine.typeLabel(g.type).tr})')],
                    onChanged: (v) {
                      setState(() {
                        _groupId = v;
                        final picked = groups.where((g) => g.id == v);
                        _alone = picked.isNotEmpty && LoanPlans.voters(picked.first.memberIds, FinanceService.uid).isEmpty;
                        _groupType = picked.isNotEmpty ? picked.first.type : null;
                        // Never the cap of the tontine chosen before.
                        _forgetSalary();
                        // Nor its guarantor setting or sponsor (F41).
                        _groupGuarantorSetting = null;
                        _sponsorName = null;
                      });
                      if (_professional) _loadSalary(v);
                      final Tontine? chosen = groups.where((g) => g.id == v).firstOrNull;
                      if (chosen != null) _loadGuarantorRule(chosen);
                    },
                  ),
                  if (_alone) DsInlineAlert(tone: DsTone.warning, message: "Your group has no other member to vote on your request.".tr),
                  // F49: what the members who vote will see.
                  if (!_alone)
                    Padding(
                      padding: const EdgeInsets.only(top: DsSpace.sm),
                      child: _Hint("The members of your group will see your credit assessment (score, band and reasons) while they vote.".tr),
                    ),
                  // F41: a Professional or an Association tontine has no
                  // guarantor step: who answers for its loans instead.
                  if (_sponsorAnswers)
                    Padding(
                      padding: const EdgeInsets.only(top: DsSpace.sm),
                      child: _Hint(_sponsorNote(_groupType, _sponsorName)),
                    ),
                  if (_professional && _salaryFailed)
                    DsInlineAlert(
                      tone: DsTone.danger,
                      message: "Your salary could not be read. Check your connection and try again.".tr,
                      actionLabel: "Try again".tr,
                      onAction: () => _loadSalary(_groupId!),
                    )
                  else if (_salaryProblem != null)
                    DsInlineAlert(tone: DsTone.warning, message: _error(_salaryProblem))
                  else if (_salaryCap != null)
                    Padding(
                      padding: const EdgeInsets.only(top: DsSpace.sm),
                      child: Text("Professional tontine salary cap: ⅓ of salary (@amount)".trParams({'amount': FinanceMoney.format(_salaryCap!, _salary!.currency)}),
                          style: DsTypography.caption.copyWith(color: DsColors.of(context).primary)),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

/// One loan, for its borrower and for the members of its group (everyone
/// while a Loan Centre loan is being funded). A loan that no longer exists
/// says so; a failed read offers Retry.
class LoanScreen extends StatefulWidget {
  final String loanId;

  const LoanScreen({super.key, required this.loanId});

  @override
  State<LoanScreen> createState() => _LoanScreenState();
}

class _LoanScreenState extends State<LoanScreen> {
  late Stream<Loan?> _loan = FinanceLendingService.loan(widget.loanId);
  late Stream<List<Map<String, dynamic>>> _schedule = FinanceLendingService.schedule(widget.loanId);

  Stream<LendingConfig?>? _config;
  String? _configRegion;

  /// The lending settings of the loan's own region (the customer's for an older
  /// loan that names none). Live; without them the loan still shows (wallet
  /// payments only).
  Stream<LendingConfig?> _configOf(Loan l) {
    if (_config == null || _configRegion != l.regionId) {
      final String region = _configRegion = l.regionId;
      _config = FinanceRegion.live(() => FinanceLendingService.config(regionId: region, underWay: true).catchError((_) => null));
    }
    return _config!;
  }

  /// The pay-out fees were checked on this opening (F18).
  bool _feesChecked = false;

  /// Once per opening, the borrower of a paid-out loan with fees posts those
  /// an interrupted pay-out left (F18). Quietly: the next opening retries.
  void _settleFees(Loan l) {
    if (_feesChecked || l.fees == null || l.borrowerId != FinanceService.uid || !_paidOut(l)) return;
    _feesChecked = true;
    unawaited(FinanceLendingService.settleDisbursementFees(l.id).then<void>(
      (_) {},
      onError: (Object e) => log('finance: loan ${l.id} fees not posted yet (${e.runtimeType})'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Loan?>(
      stream: _loan,
      builder: (context, snap) {
        final l = snap.data;
        final Widget? state = FinState.of(
          snap,
          gone: "This loan is no longer available.",
          onRetry: () => setState(() => _loan = FinanceLendingService.loan(widget.loanId)),
        );
        if (state != null || l == null) {
          return FinScaffold(title: "Loan".tr, body: FinBody(children: [state ?? FinState.loading(rows: 4)]));
        }
        // A Loan Centre request not published yet is its borrower's and guarantor's only (F25).
        if (!LoanActions.canSee(l, FinanceService.uid)) {
          return FinScaffold(
            title: "Loan".tr,
            body: FinBody(children: [FinState.empty(Icons.search_off_rounded, "This loan is no longer available.".tr)]),
          );
        }
        _settleFees(l);
        return StreamBuilder<LendingConfig?>(
          stream: _configOf(l),
          builder: (context, cfgSnap) {
            final methods = cfgSnap.data?.paymentMethods ?? const ['wallet'];
            // The binding schedule (borrower and lenders only; empty for the others).
            return StreamBuilder<List<Map<String, dynamic>>>(
              stream: _schedule,
              builder: (context, ss) {
                final installments = ss.data ?? const <Map<String, dynamic>>[];
                final bool repay = installments.isNotEmpty && LoanActions.canRepay(l, FinanceService.uid);
                return FinScaffold(
                  title: "Loan".tr,
                  bottomBar: repay ? DsStickyBar(child: _RepayButton(loan: l, next: nextInstallment(installments), methods: methods)) : null,
                  body: _LoanBody(
                    loan: l,
                    config: cfgSnap.data,
                    installments: installments,
                    scheduleRead: ss.hasData,
                    scheduleFailed: ss.hasError,
                    onRetrySchedule: () => setState(() => _schedule = FinanceLendingService.schedule(widget.loanId)),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _LoanBody extends StatelessWidget {
  final Loan loan;
  final LendingConfig? config;
  final List<Map<String, dynamic>> installments;

  /// Whether [installments] was read (an empty one may just be loading).
  final bool scheduleRead;

  /// The schedule could not be read; [onRetrySchedule] reads it again.
  final bool scheduleFailed;
  final VoidCallback? onRetrySchedule;

  const _LoanBody({required this.loan, required this.config, required this.installments, this.scheduleRead = false, this.scheduleFailed = false, this.onRetrySchedule});

  @override
  Widget build(BuildContext context) {
    final l = loan;
    final c = DsColors.of(context);
    final uid = FinanceService.uid;
    final bool borrower = uid == l.borrowerId;
    final methods = config?.paymentMethods ?? const ['wallet'];
    return FinBody(
      children: [
        _LoanHeader(loan: l, installments: installments),
        _RestrictionNotice(loanId: l.id),
        // F38: the terms the borrower proposed, for the voters, the lenders and the guarantor.
        if (l.termsChosenByBorrower) BorrowerTermsSection(loan: l),
        // F35: what the borrower owes the guarantor who paid for them, and the way to pay them back.
        if (borrower && _paidOut(l)) _GuarantorDebtSection(loan: l),
        // The invited guarantor reads the note, signs and answers (F15).
        if (l.guarantorUserId == uid && l.status == 'guarantor_pending' && l.isGuarantorPending)
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.md),
            child: DsInlineAlert(
              tone: DsTone.warning,
              title: "Guarantor Request".tr,
              message: "Read the note, sign it and give your answer.".tr,
              actionLabel: "Respond".tr,
              onAction: () => Get.to(() => GuarantorRequestScreen(loanId: l.id)),
            ),
          ),
        // F35: the guarantor's own view of the loan they guarantee, read-only.
        if (LoanActions.isAcceptedGuarantor(l, uid) && !const ['rejected', 'cancelled'].contains(l.status))
          _GuaranteeSection(
            loan: l,
            // Not before the region's settings are read: never a rule it did not set.
            charge: config?.guarantorCharge,
            installments: scheduleRead ? installments : null,
            scheduleFailed: scheduleFailed,
            onRetrySchedule: onRetrySchedule,
          ),
        if (l.description.isNotEmpty)
          FinSection(
            title: "Description".tr,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                child: Text(l.description, style: DsTypography.body.copyWith(color: c.textPrimary)),
              ),
            ],
          ),
        if (borrower) _Assessment(loanId: l.id),
        if (LoanActions.hasVote(l)) _Voting(loan: l, config: config),
        if (l.status == 'funding' || l.lenderIds.contains(uid)) _Funding(loan: l, methods: methods, config: config, installments: scheduleRead ? installments : null),
        _Agreement(loan: l, config: config),
        // What the borrower's pay-out was made of (F18).
        if (borrower && _paidOut(l) && l.fees != null)
          if (_feeRows(l.fees!, l.fundedAmount, l.currency, received: "You received") case final rows when rows.isNotEmpty)
            FinSection(title: "Pay-out".tr, divided: true, children: rows),
        if (installments.isNotEmpty) ...[
          _Schedule(loan: l, installments: installments),
          // The borrower's and the lenders' records (a guarantor has their own payments in their card).
          if (borrower || l.lenderIds.contains(uid)) _Repayments(loanId: l.id, currency: l.currency, borrower: borrower),
        ],
        if (LoanActions.canCancel(l, uid))
          Padding(
            padding: const EdgeInsets.only(top: FinSpace.section),
            child: DsButton.ghost(
              label: "Withdraw my request".tr,
              icon: Icons.close_rounded,
              expand: true,
              color: c.danger,
              onPressed: () async {
                final ok = await finConfirm(
                  title: "Withdraw this loan request?".tr,
                  lines: [
                    ("Amount".tr, FinanceMoney.format(l.amount, l.currency)),
                    if (!l.isLoanCentre && l.groupName.isNotEmpty) ("Group".tr, l.groupName),
                  ],
                  confirmLabel: "Withdraw".tr,
                  destructive: true,
                );
                if (ok) await _run(() => FinanceLendingService.cancel(l.id), success: "Request withdrawn");
              },
            ),
          ),
      ],
    );
  }
}

/// The loan's headline: amount, terms, status, where it is in its workflow
/// and, while it is being repaid, what is left (server amounts only).
class _LoanHeader extends StatelessWidget {
  final Loan loan;
  final List<Map<String, dynamic>> installments;

  const _LoanHeader({required this.loan, required this.installments});

  @override
  Widget build(BuildContext context) {
    final l = loan;
    final c = DsColors.of(context);
    final bool ended = const ['rejected', 'cancelled', 'defaulted'].contains(l.status);
    // A Loan Centre loan has no vote among its steps (F25).
    final timeline = LoanActions.timeline(l);
    final String statusLabel = LoanActions.labelOf(l).tr;
    final String? group = _groupOf(l);
    // The total of the binding schedule; the repaid share is shown only against it.
    final int scheduleTotal = installments.fold(0, (s, i) => s + FinanceSummary.intOf(i['amount']));
    final bool repaying = l.outstandingAmount > 0;
    final below = <Widget>[
      if (ended || timeline.current >= 0)
        FinTrack(
          steps: [for (final s in timeline.labels) s.tr],
          current: timeline.current,
          ended: ended,
          endedLabel: statusLabel,
        ),
      if (repaying) ...[
        Divider(height: DsSpace.xl, thickness: 1, color: c.divider),
        FinRow("Still to repay".tr, FinanceMoney.format(l.outstandingAmount, l.currency), strong: true),
        if (scheduleTotal > 0) ...[
          const DsGap(DsSpace.xs),
          FinProgress(value: (scheduleTotal - l.outstandingAmount) / scheduleTotal, label: "Repaid".tr),
        ],
      ],
      if (l.status == 'guarantor_pending') FinNotice("Your guarantor has been asked to confirm. The request moves on once they accept.".tr, tone: FinStatus.tone(l.status)),
      // What the `loan_published` notice says, where it opens (F25).
      if (l.isLoanCentre && l.status == 'funding' && l.borrowerId == FinanceService.uid)
        FinNotice(
          "Your loan request of @amount was approved. It is now in the Loan Centre, open to lenders.".trParams({'amount': FinanceMoney.format(l.amount, l.currency)}),
          tone: DsTone.success,
        ),
      if ((l.reason ?? '').isNotEmpty) FinNotice(_reason(l.reason!), title: "Reason".tr, tone: FinStatus.tone(l.status)),
      // The borrower sees who their guarantor is and their answer (F15).
      if (l.borrowerId == FinanceService.uid) ?_guarantorRows(context, l),
      // F41: a loan in a Professional or an Association tontine has none:
      // who answers for it instead, for the borrower and the voters.
      if (!l.isLoanCentre && !l.hasGuarantor && l.groupId.isNotEmpty) _SponsorNotice(groupId: l.groupId),
    ];
    return FinHeader(
      overline: "Amount".tr,
      title: FinanceMoney.format(l.amount, l.currency),
      // F38: a loan with the borrower's terms has installments and a last day, no period.
      subtitle: '${GroupLabels.purpose(l.purpose).tr} · '
          '${l.termsChosenByBorrower ? _termsUntil(l.durationChoice, l.borrowerInstallments, l.finalRepaymentDate) : '${_monthsLabel(l.durationMonths)} · ${Frequency.label(l.frequency).tr}'}'
          '${group == null ? '' : '\n${l.isLoanCentre ? group : '${"Group".tr}: $group'}'}',
      status: l.status,
      statusLabel: statusLabel,
      icon: Icons.handshake_outlined,
      below: below.isEmpty ? null : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: below),
    );
  }
}

/// F41: why a loan in a Professional or an Association tontine ([tontineType])
/// has no guarantor: who answers for it, by name once read ([sponsor]; '' or
/// null: the company or the association, unnamed). The name is isolated so
/// a Latin name keeps its place in Arabic.
String _sponsorNote(String? tontineType, String? sponsor) {
  final String name = (sponsor ?? '').trim();
  if (name.isNotEmpty) return "No guarantor needed: @sponsor answers for this tontine's loans.".trParams({'sponsor': '\u2068$name\u2069'});
  return ((tontineType ?? '').trim() == 'professional'
          ? "No guarantor needed: the company behind this tontine answers for its loans."
          : "No guarantor needed: the association behind this tontine answers for its loans.")
      .tr;
}

/// F41: on a loan in a Professional or an Association tontine, who answers
/// for it ([_sponsorNote]); nothing for a Group tontine or while unread.
class _SponsorNotice extends StatelessWidget {
  final String groupId;

  const _SponsorNotice({required this.groupId});

  @override
  Widget build(BuildContext context) => FutureBuilder<(String, String)?>(
        // One answer per tontine for the session: a rebuild gets the same.
        future: FinanceLendingService.sponsorFor(groupId),
        builder: (context, snap) {
          final s = snap.data;
          if (s == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: DsSpace.sm),
            child: FinNotice(_sponsorNote(s.$1, s.$2), tone: DsTone.info),
          );
        },
      );
}

/// The borrower's guarantor (F15): their name, their answer and when, and
/// the reason they gave for a refusal. Null without a guarantor.
Widget? _guarantorRows(BuildContext context, Loan l) {
  final v = LoanActions.guarantorView(l, FinanceGroupService.toDate);
  if (v == null) return null;
  final c = DsColors.of(context);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Divider(height: DsSpace.xl, thickness: 1, color: c.divider),
      // Read once per session (FinancePeople), with the badge of the
      // guarantor's KYC (client point 111, F33: black when deleted). The loan
      // keeps only the name they signed with, once they accepted.
      FinancePersonName(
        uid: l.guarantorUserId!,
        builder: (context, name, mark) => FinRow(
          "Guarantor".tr,
          financeNameOf((name ?? '').isNotEmpty ? name : l.guarantor?['signatureName']?.toString(), mark, '-'),
          trailing: financeBadge(mark),
        ),
      ),
      FinRow("Answer".tr, v.at == null ? v.statusLabel.tr : '${v.statusLabel.tr} · ${_date(v.at)}'),
      if (v.declineReason != null) FinRow("Their reason".tr, v.declineReason!),
    ],
  );
}

/// The borrower's credit assessment: score, band and the main factors (explained).
class _Assessment extends StatelessWidget {
  final String loanId;

  const _Assessment({required this.loanId});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Map<String, dynamic>?>(
      stream: FinanceLendingService.creditAssessment(loanId),
      builder: (context, snap) {
        final a = snap.data;
        if (a == null) return const SizedBox.shrink();
        final factors = (a['factors'] as List?)?.whereType<Map>().toList() ?? const [];
        return FinSection(
          title: "Your credit assessment".tr,
          divided: true,
          footnote: "The main factors that shaped your score. Ask support if something looks wrong.".tr,
          children: [
            FinRow("Score".tr, '${a['score'] ?? '-'}', sub: a['band'] == null && a['score'] == null ? null : _bandText(LoanRisk.bandOf(a)), strong: true),
            for (final f in factors)
              FinListTile(
                icon: f['impact'] == 'negative' ? Icons.trending_down_rounded : Icons.trending_up_rounded,
                iconTone: f['impact'] == 'negative' ? DsTone.warning : DsTone.success,
                title: _reasonText(f['label']?.toString() ?? '-'),
                subtitle: f['detail']?.toString(),
              ),
          ],
        );
      },
    );
  }
}

/// F49: the borrower's credit assessment for a member who votes on the loan,
/// while the vote is open: the score out of 850 and its band, the reasons
/// (+ in its favour, − against), when it was made and, from the credit
/// score, that it is Spideli's. Never a reason's detail. Without one the
/// member is told so, and votes all the same.
class _VoterAssessmentCard extends StatelessWidget {
  final VoterAssessment? assessment;

  const _VoterAssessmentCard({required this.assessment});

  @override
  Widget build(BuildContext context) {
    final VoterAssessment? a = assessment;
    if (a == null) {
      return Padding(
        padding: const EdgeInsets.only(top: DsSpace.md),
        child: FinNotice("The credit assessment is not available.".tr),
      );
    }
    final c = DsColors.of(context);
    final String note = [
      if (a.assessedAt != null) "Assessed on @date".trParams({'date': _date(a.assessedAt)}),
      if (a.fromCreditScore) "Spideli credit score".tr,
    ].join(' · ');
    return FinSection(
      title: "Credit assessment".tr,
      footnote: note.isEmpty ? null : note,
      children: [
        // "640 / 850" and its band, the band under it when the line is too short.
        Padding(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: DsSpace.md,
            runSpacing: DsSpace.xs,
            children: [
              Text.rich(TextSpan(children: [
                TextSpan(text: ltr('${a.score}'), style: DsTypography.h2.copyWith(color: c.textPrimary).tabular),
                TextSpan(text: ltr(' / ${VoterAssessment.maxScore}'), style: DsTypography.bodySm.copyWith(color: c.textSecondary)),
              ])),
              _CreditBand(label: _bandText(a.band), color: _bandColor(c, a.band)),
            ],
          ),
        ),
        for (final f in a.factors)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 18,
                  child: Text(
                    switch (f.impact) { 'positive' => '+', 'negative' => '−', _ => '•' },
                    textAlign: TextAlign.center,
                    style: DsTypography.bodyStrong.copyWith(
                      color: switch (f.impact) { 'positive' => c.successStrong, 'negative' => c.dangerStrong, _ => c.textSecondary },
                    ),
                  ),
                ),
                const DsGap(DsSpace.xs),
                Expanded(child: Text(_reasonText(f.label), style: DsTypography.body.copyWith(color: c.textPrimary))),
              ],
            ),
          ),
      ],
    );
  }
}

/// A credit band: its colour (a dot and the outline) and its name.
class _CreditBand extends StatelessWidget {
  final String label;
  final Color color;

  const _CreditBand({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: DsSpace.xxs),
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.14), c.surface),
        borderRadius: DsRadius.brPill,
        border: Border.all(color: color),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const DsGap(DsSpace.xs),
          Text(label, style: DsTypography.label.copyWith(color: c.textPrimary)),
        ],
      ),
    );
  }
}

class _Voting extends StatelessWidget {
  final Loan loan;
  final LendingConfig? config;

  const _Voting({required this.loan, required this.config});

  Future<void> _vote(BuildContext context, bool approve) async {
    final comment = TextEditingController();
    final ok = await finSheet<bool>(
      title: (approve ? "Approve this loan" : "Decline this loan").tr,
      child: Builder(
        builder: (context) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // F38: what the member votes on, when the borrower chose the terms.
            if (loan.termsChosenByBorrower) ...[
              Text(
                borrowerTermsLine(loan.interestPercent, loan.borrowerInstallments, loan.finalRepaymentDate, oneTime: loan.oneTimeInterest, duration: loan.durationChoice),
                style: DsTypography.bodyStrong.copyWith(color: DsColors.of(context).textPrimary),
              ),
              // F73: a rate charged once says so.
              if (loan.oneTimeInterest)
                Text("charged once, whatever the duration".tr, style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
              Text("Proposed by the borrower".tr, style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
              const DsGap(DsSpace.lg),
            ],
            DsTextField(label: "Comment (optional)".tr, controller: comment, maxLines: 3),
            Text("Your vote is final and visible to the borrower as part of the result.".tr,
                style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
            const DsGap(DsSpace.lg),
            DsButton.primary(label: "Confirm my vote".tr, expand: true, onPressed: () => Get.back(result: true)),
          ],
        ),
      ),
    );
    if (ok == true) await _run(() => FinanceLendingService.vote(loan.id, approve, comment.text.trim()), success: "Vote recorded");
  }

  /// Closes the vote once it ended (or everyone voted), with its outcome
  /// confirmed first: the members may fund it, or the request is not approved.
  Future<void> _close(VoteTally tally) async {
    final l = loan;
    final bool approved = tally.wouldApprove;
    final ok = await finConfirm(
      title: "Close the vote?".tr,
      message: (approved
              ? "The request is approved: the members of the group can now fund it."
              : "The request did not get enough votes or approvals: it will not be funded.")
          .tr,
      lines: [
        ("Votes".tr, ltr('${tally.cast} / ${tally.eligible}')),
        ("Approve / decline".tr, ltr('${tally.yes} / ${tally.no}')),
      ],
      confirmLabel: "Close the vote".tr,
    );
    if (ok) await _run(() => FinanceLendingService.closeVote(l.id), success: approved ? "The request is open for funding" : "The vote is closed");
  }

  @override
  Widget build(BuildContext context) {
    final l = loan;
    final cfg = config;
    final now = DateTime.now();
    final tally = VoteTally(eligible: l.eligibleVoterIds.length, yes: l.votesYes, no: l.votesNo, quorumPercent: cfg?.quorumPercent ?? 50, approvalPercent: cfg?.approvalPercent ?? 50);
    final bool ended = LoanActions.votingEnded(l, now);
    // Closing counts with the admin's rules: not offered without them.
    final bool canClose = cfg != null && LoanActions.canCloseVote(l, FinanceService.uid, now: now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinSection(
          title: "Group vote".tr,
          divided: true,
          children: [
            FinRow("Votes".tr, ltr('${tally.cast} / ${tally.eligible}'), sub: '${"needed".tr}: ${tally.needed}'),
            FinRow("Approve / decline".tr, ltr('${tally.yes} / ${tally.no}')),
            FinRow("Approval needed".tr, _pct(tally.approvalPercent)),
            if (l.votingEndsAt != null)
              FinRow((ended ? "Voting closed on" : "Voting closes").tr, ltr(DateFormat('dd MMM yyyy, HH:mm').format(l.votingEndsAt!))),
          ],
        ),
        // F49: the borrower's credit assessment, for the members who vote, above the buttons.
        if (VoterAssessment.shownTo(l, FinanceService.uid)) _VoterAssessmentCard(assessment: l.voterAssessment),
        if (canClose)
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  (ended ? "The voting period is over: any member can close the vote." : "Everyone has voted: any member can close the vote.").tr,
                  style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary),
                ),
                const DsGap(DsSpace.sm),
                DsButton.secondary(label: "Close the vote".tr, icon: Icons.how_to_vote_outlined, expand: true, onPressed: () => _close(tally)),
              ],
            ),
          ),
        StreamBuilder<Map<String, dynamic>?>(
          stream: FinanceLendingService.myVote(l.id),
          builder: (context, snap) {
            // Until the user's own vote is read, no button: they may already have voted.
            if (snap.connectionState == ConnectionState.waiting && !snap.hasData) return const SizedBox.shrink();
            final mine = snap.data;
            if (mine != null) {
              return FinNotice((mine['approve'] == true ? "You voted to approve." : "You voted to decline.").tr);
            }
            if (!LoanActions.canVote(l, FinanceService.uid, alreadyVoted: false, now: DateTime.now())) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: DsSpace.md),
              child: FinanceKycGate(
                builder: (context, verified) => _LoanGate(
                  builder: (context, restricted) => Row(
                    children: [
                      Expanded(child: DsButton.secondary(label: "Decline".tr, onPressed: verified && !restricted ? () => _vote(context, false) : null)),
                      const DsGap(DsSpace.sm),
                      Expanded(child: DsButton.primary(label: "Approve".tr, onPressed: verified && !restricted ? () => _vote(context, true) : null)),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _Funding extends StatelessWidget {
  final Loan loan;
  final List<String> methods;
  final LendingConfig? config;

  /// The loan's schedule, null until read: what Spideli withholds from the
  /// lenders (F18) is worked out from it.
  final List<Map<String, dynamic>>? installments;

  const _Funding({required this.loan, required this.methods, required this.config, this.installments});

  /// Lending is a risk: the amount, the terms and that risk, confirmed
  /// before the payment step.
  Future<void> _lend(BuildContext context) async {
    final l = loan;
    // F36: lending in a loan, refused while lending is switched off in its region.
    if (!await FinanceUi.serviceOn(FinanceModules.lending, regionId: l.regionId) || !context.mounted) return;
    final amount = await askAmount(context, title: "How much do you lend?".tr, currency: l.currency, max: l.fundingRemaining);
    if (amount == null || !context.mounted) return;
    // F33: no money for a borrower whose account was deleted meanwhile.
    if (await financeStopIfDeleted(l.borrowerId) || !context.mounted) return;
    // The loan's own region's, never the lender's.
    final double? interest = l.annualInterest(config);
    final bool ok = await finConfirm(
      title: "Lend to this member?".tr,
      message: "Lending carries a risk: if the borrower does not repay, you can lose part or all of this money. Repayments are shared among the lenders in proportion to what each lent.".tr,
      lines: [
        // F38: the borrower's own terms (their rate, their installments and
        // the day of the last one), said to be theirs.
        if (l.termsChosenByBorrower) ...[
          // (F73: "20 % once" or "8 % a year", and the duration picked.)
          ...borrowerTermsLines(l),
          ("Terms".tr, "Proposed by the borrower".tr),
        ] else ...[
          if (interest != null) ("Interest".tr, '${_pct(interest)} ${"a year".tr}'),
          ("Duration".tr, _monthsLabel(l.durationMonths)),
          ("Repayments".tr, Frequency.label(l.frequency).tr),
        ],
        if (!l.isLoanCentre && l.groupName.isNotEmpty) ("Group".tr, l.groupName),
        ..._lenderTerms(l),
      ],
      total: ("Amount".tr, FinanceMoney.format(amount, l.currency)),
      confirmLabel: "Continue".tr,
      // Nothing is kept: "Keep it" read as nonsense here.
      cancelLabel: "Not now".tr,
    );
    if (!ok || !context.mounted) return;
    await _pay(
      context,
      title: "Lend".tr,
      intent: 'loan.fund:${l.id}:$amount',
      amount: amount,
      currency: l.currency,
      methods: methods,
      // F36: checked again before a gateway opens (it pays the loan directly).
      gate: (_) => FinanceRegion.requireOn(FinanceModules.lending, regionId: l.regionId),
      // The same request (amount, payment) keeps its key until it went through.
      submit: (funding) => FinanceRequestKeys.send(
        'loan.fund',
        l.id,
        amount,
        // The wallet and its pockets are one source (F17).
        funding.intentMap,
        (key) => FinanceLendingService.fund(l.id, amount, funding, key, currency: l.currency, regionId: l.regionId),
        charged: funding.isGateway,
      ),
    );
  }

  /// The lender's share of the repayments received, into their wallet; what
  /// Spideli withholds from it now (F18), [withholding], is said first.
  Future<void> _collect(int available, int withholding) async {
    final l = loan;
    final ok = await finConfirm(
      title: "Collect your share?".tr,
      message: "Your share of the repayments received so far is paid into your Spideli Finance wallet.".tr,
      lines: [
        if (withholding > 0) ("Spideli withholds".tr, FinanceMoney.format(withholding, l.currency)),
      ],
      total: ("Amount".tr, FinanceMoney.format(available, l.currency)),
      confirmLabel: "Collect".tr,
    );
    if (ok) await _run(() => FinanceLendingService.collect(l.id), success: "Paid into your wallet");
  }

  @override
  Widget build(BuildContext context) {
    final l = loan;
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: FinanceLendingService.myFundings(l.id),
      builder: (context, snap) {
        final mine = snap.data ?? const [];
        int sum(bool Function(String) f) => mine.where((x) => f(x['status']?.toString() ?? '')).fold(0, (s, x) => s + FinanceSummary.intOf(x['amount']));
        final int lent = sum((s) => s == 'succeeded');
        // A funding still being confirmed is shown as such.
        final int confirming = sum((s) => s == 'pending' || s == 'processing');
        final int collected = LenderShare.collected(mine);
        // A loan Spideli withholds from (F18) needs its schedule: nothing is
        // offered to collect until it is read.
        final bool withholds = LenderShare.withholds(l);
        final bool known = !withholds || installments != null;
        final int available = known ? LenderShare.available(l, mine, installments: installments) : 0;
        final int withheld = LenderShare.withheld(mine);
        final int withholding = !withholds || !known
            ? 0
            : mine.where((f) => (f['status'] ?? 'succeeded') == 'succeeded').fold(0, (s, f) {
                final p = LenderShare.parts(l, f, installments: installments);
                return s + p.commissionNow + p.lateNow;
              });
        final bool collect = LoanActions.canCollect(l, FinanceService.uid, available);
        final bool lender = FinanceService.uid != l.borrowerId;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FinSection(
              title: "Funding".tr,
              divided: true,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                  child: FinProgress(
                    value: l.fundingProgress,
                    label: ltr('${FinanceMoney.format(l.fundedAmount, l.currency)} / ${FinanceMoney.format(l.amount, l.currency)}'),
                  ),
                ),
                if (l.status == 'funding' && l.fundingRemaining > 0) FinRow("Left to fund".tr, FinanceMoney.format(l.fundingRemaining, l.currency)),
                if (lent > 0) FinRow("You lent".tr, FinanceMoney.format(lent, l.currency)),
                if (confirming > 0) FinRow("Being confirmed".tr, FinanceMoney.format(confirming, l.currency)),
                if (collected > 0) FinRow("Collected".tr, FinanceMoney.format(collected, l.currency)),
                if (withheld > 0) FinRow("Withheld by Spideli".tr, FinanceMoney.format(withheld, l.currency)),
                if (lent > 0 && l.repaidAmount > 0 && known)
                  FinRow("Available to collect".tr, FinanceMoney.format(available, l.currency), strong: available > 0, sub: "In proportion to what you lent".tr),
                // What Spideli takes from a lender's share (F18).
                if (lender) for (final (label, value) in _lenderTerms(l)) FinRow(label, value),
              ],
            ),
            if (collect)
              Padding(
                padding: const EdgeInsets.only(top: DsSpace.md),
                child: DsButton.primary(
                  label: '${"Collect".tr} ${FinanceMoney.format(available, l.currency)}',
                  icon: Icons.south_west_rounded,
                  expand: true,
                  onPressed: () => _collect(available, withholding),
                ),
              ),
            // The guarantor of a Loan Centre loan is told why they cannot lend (F25).
            if (l.status == 'funding' && LoanActions.isBarredGuarantor(l, FinanceService.uid)) FinNotice(_error('guarantor_cannot_lend')),
            if (LoanActions.canFund(l, FinanceService.uid))
              // F33: hidden when the borrower's account was deleted (its name
              // stays hidden in an anonymous loan: no badge shows).
              FinanceMarkOf(
                uid: l.borrowerId,
                builder: (context, borrower) => borrower.isDeleted
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: DsSpace.md),
                        child: FinanceKycGate(
                          builder: (context, verified) => _LoanGate(
                            builder: (context, restricted) => DsButton.primary(
                              label: "Lend to this member".tr,
                              icon: Icons.volunteer_activism_outlined,
                              expand: true,
                              onPressed: !verified || restricted ? null : () => _lend(context),
                            ),
                          ),
                        ),
                      ),
              ),
          ],
        );
      },
    );
  }
}

/// The loan agreement (issued when the loan is fully funded, from the
/// admin's terms), the repayments it commits the borrower to, and its
/// acceptance, which pays the loan out into the borrower's wallet.
class _Agreement extends StatefulWidget {
  final Loan loan;
  final LendingConfig? config;

  const _Agreement({required this.loan, required this.config});

  @override
  State<_Agreement> createState() => _AgreementState();
}

class _AgreementState extends State<_Agreement> {
  bool _accepted = false;
  bool _showSchedule = false;

  /// (number, due date, amount) of each installment: the agreement's own
  /// amounts when it lists them (binding), else estimated from its terms
  /// with the same rules as the request screen. The dates are set at the
  /// pay-out (the first one period after it): until then they are
  /// estimated from today. Second: whether the amounts are estimated;
  /// third: whether the dates are.
  ///
  /// F38, a loan with the borrower's terms: it has no period. Its dates are
  /// those of a pay-out today ([LoanCalculator.customDates], as
  /// [LoanPlans.schedule] sets them), to the day the borrower chose, or
  /// later when [minDays] (the region's) between two of them need it.
  /// Client point 73: a rate charged once ([_oneTime]) is worked out so.
  (List<(int, DateTime?, int)>, bool, bool) _installments(Map<String, dynamic> a, int minDays) {
    final l = widget.loan;
    final bool own = l.termsChosenByBorrower;
    final DateTime now = DateTime.now();
    final list = a['installments'] is List ? (a['installments'] as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : const <Map<String, dynamic>>[];
    if (list.isNotEmpty) {
      final bool dated = list.every((m) => FinanceGroupService.toDate(m['dueDate']) != null);
      final List<DateTime> dates = own
          ? LoanCalculator.customDates(start: now, finalDate: l.finalRepaymentDate ?? now, count: list.length, minDaysBetween: minDays).dates
          : LoanCalculator.dueDates(Frequency.next(now, l.frequency), l.frequency, list.length);
      return (
        [
          for (final (i, m) in list.indexed)
            (
              m['number'] is num ? (m['number'] as num).toInt() : i + 1,
              dated ? FinanceGroupService.toDate(m['dueDate']) : dates[i],
              FinanceSummary.intOf(m['amount'] ?? m['amountDue']),
            ),
        ],
        false,
        !dated,
      );
    }
    final String? method = (a['interestMethod'] ?? widget.config?.interestMethod)?.toString();
    final num? rate = a['annualInterestPercent'] is num ? a['annualInterestPercent'] as num : l.annualInterest(widget.config);
    final int principal = FinanceSummary.intOf(a['principal']);
    if (rate == null || principal <= 0 || (method != 'flat' && method != 'declining')) return (const [], true, true);
    if (!own && l.durationMonths <= 0) return (const [], true, true);
    final LoanEstimate e = own
        ? LoanCalculator.custom(
            principal: principal,
            count: l.borrowerInstallments,
            start: now,
            finalDate: l.finalRepaymentDate ?? now,
            minDaysBetween: minDays,
            method: method!,
            annualPercent: rate.toDouble(),
            oneTime: _oneTime(a),
          )
        : LoanCalculator.estimate(
            principal: principal,
            months: l.durationMonths,
            frequency: l.frequency,
            method: method!,
            annualPercent: rate.toDouble(),
            firstDue: Frequency.next(now, l.frequency),
          );
    return ([for (final i in e.installments) (i.number, i.dueDate, i.total)], true, true);
  }

  /// F73: the borrower's rate is charged once on the amount, as the
  /// agreement [a] says (`interestType`; an agreement of the 22 Dec 2026
  /// test builds: its `interestMode`), else as the loan does.
  bool _oneTime(Map<String, dynamic> a) =>
      widget.loan.termsChosenByBorrower && (a['interestType'] ?? a['interestMode'] ?? widget.loan.interestType) == BorrowerTerms.interestOneTime;

  @override
  Widget build(BuildContext context) {
    final l = widget.loan;
    final c = DsColors.of(context);
    final bool borrower = FinanceService.uid == l.borrowerId;
    return StreamBuilder<Map<String, dynamic>?>(
      stream: FinanceLendingService.agreement(l.id),
      builder: (context, snap) {
        final a = snap.data;
        if (a == null) return const SizedBox.shrink();
        final cur = a['currency']?.toString() ?? l.currency;
        final int version = FinanceSummary.intOf(a['version']);
        final bool accepted = a['acceptedAt'] != null;
        final bool canAccept = LoanActions.canAcceptAgreement(l, FinanceService.uid) && !accepted;
        // F38: the region's fewest days between two installments (7 while its settings are not read).
        final bool own = l.termsChosenByBorrower;
        final int minDays = widget.config?.borrowerTerms.minDaysBetween ?? BorrowerTerms.defaultMinDaysBetween;
        final (installments, amountsEstimated, datesEstimated) = _installments(a, minDays);
        // The last installment of a pay-out today comes later than the day the borrower chose.
        final DateTime? chosen = own ? l.finalRepaymentDate : null;
        final DateTime? lastDue = installments.isEmpty ? null : installments.last.$2;
        final bool movedLater = chosen != null && lastDue != null && datesEstimated && LoanCalculator.daysBetween(chosen, lastDue) > 0;
        final String? estimate = amountsEstimated ? "Estimated".tr : null;
        final int principal = FinanceSummary.intOf(a['principal']);
        final int fee = FinanceSummary.intOf(a['fee']);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FinSection(
              title: "Loan agreement".tr,
              divided: true,
              children: [
                FinRow("Amount".tr, FinanceMoney.format(principal, cur)),
                // Spideli's fees fixed on the loan (F18), kept from the pay-out.
                if (l.fees case final fees?)
                  ..._feeRows(fees, l.fundedAmount > 0 ? l.fundedAmount : principal, cur,
                      received: borrower ? "You receive" : "Paid out to the borrower", sub: "Taken from the pay-out".tr)
                else ...[
                  FinRow("Fee".tr, FinanceMoney.format(fee, cur), sub: fee > 0 ? "Taken from the pay-out".tr : null),
                  // The fee is taken from the pay-out.
                  if (fee > 0 && principal > fee) FinRow((borrower ? "You receive" : "Paid out to the borrower").tr, FinanceMoney.format(principal - fee, cur)),
                ],
                // F38: the rate the borrower proposed reads as everywhere else ("8 % a year"), and says whose it is
                // (F73: "20 % once", charged once on the amount).
                if (a['annualInterestPercent'] case final num rate when own)
                  FinRow("Interest".tr, _rateText(rate.toDouble(), oneTime: _oneTime(a)),
                      sub: _oneTime(a) ? '${"charged once, whatever the duration".tr} · ${_proposedBy(l)}' : _proposedBy(l))
                else
                  FinRow("Interest".tr, '${_pctOf(a['annualInterestPercent'])} ${"a year".tr}', sub: own ? _proposedBy(l) : null),
                if (a['latePenaltyPercent'] != null) FinRow("Late payment penalty".tr, _pctOf(a['latePenaltyPercent'])),
                FinRow("Total to repay".tr, FinanceMoney.format(FinanceSummary.intOf(a['totalRepayable']), cur), strong: true),
                if ((a['terms'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
                    child: Text(a['terms'].toString(), style: DsTypography.body.copyWith(color: c.textSecondary)),
                  ),
              ],
            ),
            // The repayments the borrower accepts with the agreement (once
            // paid out, the binding schedule below shows them with their dates).
            if (installments.isNotEmpty && !accepted)
              FinSection(
                title: "Repayment schedule".tr,
                divided: true,
                footnote: amountsEstimated
                    ? "Estimated from the agreement's terms. The binding dates are set when the loan is paid out.".tr
                    : (datesEstimated
                        ? (own
                                ? "The dates are set when the loan is paid out: those shown are for a pay-out today."
                                : "The first installment is due one period after the loan is paid out: the dates shown are estimated from today.")
                            .tr
                        : null),
                children: [
                  FinRow("Each installment".tr, FinanceMoney.format(installments.first.$3, cur), sub: estimate),
                  FinRow("Number of installments".tr, '${installments.length}'),
                  // F38: a loan with the borrower's terms has no period: the day of its last installment instead.
                  if (!own) FinRow("Repayments".tr, Frequency.label(l.frequency).tr),
                  if (installments.first.$2 != null) FinRow("First installment".tr, _date(installments.first.$2), sub: datesEstimated ? "Estimated".tr : null),
                  if (own && lastDue != null) FinRow("Last repayment date".tr, _date(lastDue), sub: datesEstimated ? "Estimated".tr : null),
                  if (movedLater)
                    Padding(
                      padding: const EdgeInsets.only(bottom: DsSpace.sm),
                      child: DsInlineAlert(
                        tone: DsTone.warning,
                        message: "The last installment is due on @date instead of @chosen: installments are at least @days days apart, counted from the pay-out."
                            .trParams({'date': _date(lastDue), 'chosen': _date(chosen), 'days': '$minDays'}),
                      ),
                    ),
                  _Toggle(
                    label: (_showSchedule ? "Hide the schedule" : "See the schedule").tr,
                    expanded: _showSchedule,
                    onTap: () => setState(() => _showSchedule = !_showSchedule),
                  ),
                  if (_showSchedule)
                    for (final (n, due, amount) in installments) FinRow('$n. ${_date(due)}', FinanceMoney.format(amount, cur)),
                ],
              ),
            if (accepted) FinNotice('${"Accepted on".tr} ${FinanceUi.date(a['acceptedAt'])}', tone: DsTone.success),
            if (canAccept) ...[
              const DsGap(DsSpace.sm),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _accepted,
                onChanged: (v) => setState(() => _accepted = v ?? false),
                title: Text("I have read the agreement and the repayment schedule, and I accept them.".tr, style: DsTypography.body.copyWith(color: c.textPrimary)),
              ),
              const DsGap(DsSpace.xs),
              _LoanGate(
                builder: (context, restricted) => DsButton.primary(
                  label: "Accept the agreement".tr,
                  expand: true,
                  onPressed: !_accepted || restricted
                      ? null
                      : () => _run(() => FinanceLendingService.acceptAgreement(l.id, version), success: "Agreement accepted. The loan was paid into your wallet."),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// The binding schedule: one line per installment (number, date, amount, status).
class _Schedule extends StatelessWidget {
  final Loan loan;
  final List<Map<String, dynamic>> installments;

  const _Schedule({required this.loan, required this.installments});

  @override
  Widget build(BuildContext context) {
    return FinSection(
      title: "Repayment schedule".tr,
      divided: true,
      children: [for (final i in installments) _InstallmentRow(loan: loan, installment: i, currency: loan.currency)],
    );
  }
}

class _InstallmentRow extends StatelessWidget {
  final Loan loan;
  final Map<String, dynamic> installment;
  final String currency;

  const _InstallmentRow({required this.loan, required this.installment, required this.currency});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final i = installment;
    final String? status = i['status']?.toString();
    final bool canRequestExtension = loan.borrowerId == FinanceService.uid && (status == 'upcoming' || status == 'overdue');
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.md),
        child: Row(
          children: [
            // At least 28 wide so the dates align; wider for "100" or large text.
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 28),
              child: Text('${i['number'] ?? ''}', style: DsTypography.labelSm.copyWith(color: c.textSecondary).tabular),
            ),
            const DsGap(DsSpace.xs),
            Expanded(child: Text(_date(FinanceGroupService.toDate(i['dueDate'])), style: DsTypography.body.copyWith(color: c.textPrimary))),
            const DsGap(DsSpace.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // With the late fee the admin added, as the repayment asks for it.
                Text(FinanceMoney.format(installmentDue(i), currency), style: DsTypography.bodyStrong.copyWith(color: c.textPrimary).tabular),
                if (FinanceSummary.intOf(i['penalty']) > 0)
                  Text('${"Late payment penalty".tr}: ${FinanceMoney.format(FinanceSummary.intOf(i['penalty']), currency)}',
                      style: DsTypography.caption.copyWith(color: c.dangerStrong)),
                const DsGap(DsSpace.xxs),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canRequestExtension) ...[
                      DsButton.ghost(
                        label: "Extend".tr,
                        size: DsButtonSize.sm,
                        onPressed: () => _showExtensionDialog(context, loan, i),
                      ),
                      const DsGap(DsSpace.xs),
                    ],
                    FinStatusChip(status: status ?? '', label: LoanActions.installmentLabel(status).tr),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The borrower's repayment action (sticky): the next installment due, or
/// any amount up to what is outstanding.
class _RepayButton extends StatelessWidget {
  final Loan loan;
  final Map<String, dynamic>? next;
  final List<String> methods;

  const _RepayButton({required this.loan, required this.next, required this.methods});

  @override
  Widget build(BuildContext context) {
    final l = loan;
    final next = this.next;
    return FinanceKycGate(
      builder: (context, verified) => DsButton.primary(
        label: next == null || installmentRemaining(next) <= 0 ? "Repay".tr : "${"Repay".tr} ${FinanceMoney.format(math.min(installmentRemaining(next), l.outstandingAmount), l.currency)}",
        icon: Icons.payments_outlined,
        size: DsButtonSize.lg,
        expand: true,
        onPressed: !verified
            ? null
            : () async {
                final amount = await finSheet<int>(title: "Repay".tr, child: _RepaySheet(loan: l, next: next));
                if (amount == null || !context.mounted) return;
                await _pay(
                  context,
                  title: "Repay".tr,
                  intent: 'loan.repay:${l.id}:$amount',
                  amount: amount,
                  currency: l.currency,
                  methods: methods,
                  // The same request (amount, payment) keeps its key until it went through.
                  submit: (funding) => FinanceRequestKeys.send(
                    'loan.repay',
                    l.id,
                    amount,
                    // The wallet and its pockets are one source (F17).
                    funding.intentMap,
                    (key) => FinanceLendingService.repay(l.id, amount, funding, key),
                    charged: funding.isGateway,
                  ),
                );
              },
      ),
    );
  }
}

/// How much to repay: prefilled with the installment due, with what it is
/// made of and what remains; any amount up to the outstanding balance.
class _RepaySheet extends StatefulWidget {
  final Loan loan;
  final Map<String, dynamic>? next;

  const _RepaySheet({required this.loan, required this.next});

  @override
  State<_RepaySheet> createState() => _RepaySheetState();
}

class _RepaySheetState extends State<_RepaySheet> {
  /// What is left to pay on the next installment (less what was already paid on it).
  late final int _due = widget.next == null ? 0 : installmentRemaining(widget.next!);
  late final _ctrl = TextEditingController(
    text: _due > 0 ? FinanceAmount.input(_due > widget.loan.outstandingAmount ? widget.loan.outstandingAmount : _due, widget.loan.currency) : '',
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.loan;
    final next = widget.next;
    final String cur = l.currency;
    final int? value = FinanceAmount.parse(_ctrl.text, cur);
    final bool ok = value != null && value <= l.outstandingAmount;
    final int penalty = next == null ? 0 : FinanceSummary.intOf(next['penalty']);
    final DateTime? dueDate = next == null ? null : FinanceGroupService.toDate(next['dueDate']);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_due > 0) FinRow("Next installment".tr, FinanceMoney.format(_due, cur), sub: dueDate == null ? null : '${"Due date".tr}: ${_date(dueDate)}'),
        if (penalty > 0) FinRow("Late payment penalty".tr, FinanceMoney.format(penalty, cur)),
        FinRow("Still to repay".tr, FinanceMoney.format(l.outstandingAmount, cur), strong: true),
        const DsGap(DsSpace.lg),
        FinAmountField(label: "Amount".tr, controller: _ctrl, currency: cur, max: l.outstandingAmount, onChanged: (_) => setState(() {})),
        DsButton.primary(label: "Continue".tr, expand: true, onPressed: ok ? () => Get.back(result: value) : null),
      ],
    );
  }
}

/// The repayments recorded by the server, newest first, worded from the
/// borrower's side (money paid out of their account).
class _Repayments extends StatelessWidget {
  final String loanId;
  final String currency;
  final bool borrower;

  const _Repayments({required this.loanId, required this.currency, required this.borrower});

  static String _label(String? s) =>
      const {'succeeded': 'Paid', 'pending': 'Awaiting payment', 'processing': 'Processing', 'failed': 'Failed'}[s] ?? GroupLabels.contribution(s);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: FinanceLendingService.repayments(loanId),
      builder: (context, rs) {
        final list = rs.data ?? const [];
        if (list.isEmpty) return const SizedBox.shrink();
        return FinSection(
          title: "Repayments".tr,
          divided: true,
          children: [for (final r in list) LoanRepaymentTile(repayment: r, currency: currency, borrower: borrower)],
        );
      },
    );
  }
}

/// One repayment of a loan, worded from the borrower's side (money paid out
/// of their account) or a lender's. F35: a late instalment the admin took
/// from the guarantor (`funding: guarantor`) reads "Paid by your guarantor"
/// for the borrower ("Paid by the guarantor" for a lender), without a sign:
/// it is not the borrower's money.
class LoanRepaymentTile extends StatelessWidget {
  final Map<String, dynamic> repayment;
  final String currency;
  final bool borrower;

  const LoanRepaymentTile({super.key, required this.repayment, required this.currency, required this.borrower});

  @override
  Widget build(BuildContext context) {
    final r = repayment;
    final bool byGuarantor = r['funding'] == 'guarantor';
    final int amount = FinanceSummary.intOf(r['amount']);
    final String date = FinanceUi.date(r['createdAt']);
    final String? reference = (r['reference'] ?? '').toString().isEmpty ? null : ltrRef(r['reference']);
    return FinListTile(
      icon: byGuarantor ? Icons.verified_user_outlined : Icons.north_east_rounded,
      title: byGuarantor ? (borrower ? "Paid by your guarantor" : "Paid by the guarantor").tr : date,
      subtitle: byGuarantor ? [date, ?reference].join(' · ') : reference,
      amount: borrower && !byGuarantor ? FinanceMoney.signed(-amount, currency) : FinanceMoney.format(amount, currency),
      amountColor: r['status'] == 'failed' ? DsColors.of(context).textMuted : null,
      status: r['status']?.toString(),
      statusLabel: _Repayments._label(r['status']?.toString()).tr,
    );
  }
}

// ------------------------------------------------ F35: the guarantor pays

/// The borrower's debt to the guarantor who paid for them on [loan] (F35),
/// read live: the banner and "Pay my guarantor back" while it is owed.
class _GuarantorDebtSection extends StatefulWidget {
  final Loan loan;

  const _GuarantorDebtSection({required this.loan});

  @override
  State<_GuarantorDebtSection> createState() => _GuarantorDebtSectionState();
}

class _GuarantorDebtSectionState extends State<_GuarantorDebtSection> {
  late final Stream<GuarantorDebt?> _debt = FinanceLendingService.guarantorDebt(widget.loan.id);

  @override
  Widget build(BuildContext context) => StreamBuilder<GuarantorDebt?>(
        stream: _debt,
        builder: (context, snap) {
          final GuarantorDebt? debt = snap.data;
          if (debt == null || debt.owed <= 0 || debt.borrowerId != FinanceService.uid) return const SizedBox.shrink();
          return FinancePersonName(
            uid: debt.guarantorId,
            builder: (context, name, mark) {
              // Their name now, else the one they signed with (F33: "Deleted account" only when deleted).
              final String shown = financeNameOf((name ?? '').isNotEmpty ? name : widget.loan.guarantor?['signatureName']?.toString(), mark, '');
              return GuarantorDebtBanner(debt: debt, guarantorName: shown, onPay: () => _payGuarantorBack(context, debt, shown));
            },
          );
        },
      );
}

/// What the borrower owes the guarantor who paid for them on this loan
/// (F35), while it is owed: "You owe {owed} to {guarantorName}", why, and
/// "Pay my guarantor back" ([onPay]).
class GuarantorDebtBanner extends StatelessWidget {
  final GuarantorDebt debt;

  /// '' when no name can be shown.
  final String guarantorName;
  final VoidCallback? onPay;

  const GuarantorDebtBanner({super.key, required this.debt, this.guarantorName = '', this.onPay});

  @override
  Widget build(BuildContext context) {
    if (debt.owed <= 0) return const SizedBox.shrink();
    final String owed = FinanceMoney.format(debt.owed, debt.currency);
    final String name = guarantorName.trim();
    return FinNotice(
      "Your guarantor paid late instalments of this loan for you. You cannot ask for a new loan until you pay them back.".tr,
      title: name.isEmpty ? "You owe @amount to your guarantor".trParams({'amount': owed}) : "You owe @amount to @name".trParams({'amount': owed, 'name': name}),
      tone: DsTone.warning,
      actionLabel: "Pay my guarantor back".tr,
      onAction: onPay,
    );
  }
}

/// F33: what is said before paying back a guarantor whose account was deleted.
const String _toDeletedGuarantor = "Your guarantor's account was deleted. The money still goes to their Finance wallet, which is kept in the records. Pay anyway?";

/// The borrower pays their guarantor back (F35): the guarantor's account
/// read again first (F33), how much ([GuarantorPayBackSheet]), then the
/// Finance pay sheet's confirmation (the Finance wallet only) and ONE
/// transaction ([FinanceLendingService.reimburseGuarantor]).
Future<void> _payGuarantorBack(BuildContext context, GuarantorDebt debt, String guarantorName) async {
  if (!await financeGoOnIfDeleted([debt.guarantorId], message: _toDeletedGuarantor.tr, confirmLabel: "Pay".tr) || !context.mounted) return;
  int? balance;
  ShowToastDialog.showLoader("Please wait...".tr);
  try {
    balance = await FinanceLendingService.walletBalance(debt.currency);
  } catch (_) {
    // Not read: the pay sheet reads the wallet again, and the payment checks it.
  } finally {
    ShowToastDialog.closeLoader();
  }
  if (!context.mounted) return;
  final int? amount = await finSheet<int>(
    title: "Pay my guarantor back".tr,
    child: GuarantorPayBackSheet(owed: debt.owed, balance: balance, currency: debt.currency, guarantorName: guarantorName),
  );
  if (amount == null || !context.mounted) return;
  await FinancePaySheet.show(
    context,
    title: "Pay my guarantor back".tr,
    amount: amount,
    currency: debt.currency,
    // The Finance wallet only (`wallet_{uid}_{CUR}`): no gateway, no pocket.
    methods: const ['wallet'],
    doneTitle: "Sent to your guarantor".tr,
    // One payment per request: a retry after a lost answer finds it.
    submit: (_) => FinanceLendingService.reimburseGuarantor(debt.id, amount),
  );
}

/// How much to pay the guarantor back (F35): what is still owed, the
/// Finance wallet's balance, and the amount, prefilled with what is owed or
/// what the wallet holds if less; more than 0, at most the smaller of the two.
class GuarantorPayBackSheet extends StatefulWidget {
  final int owed;

  /// The Finance wallet's balance in [currency]; null when it could not be read.
  final int? balance;
  final String currency;
  final String guarantorName;

  const GuarantorPayBackSheet({super.key, required this.owed, required this.balance, required this.currency, this.guarantorName = ''});

  /// The most that can be paid back now.
  int get most => balance == null ? owed : math.max(0, math.min(owed, balance!));

  @override
  State<GuarantorPayBackSheet> createState() => _GuarantorPayBackSheetState();
}

class _GuarantorPayBackSheetState extends State<GuarantorPayBackSheet> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.most > 0 ? FinanceAmount.input(widget.most, widget.currency) : '');

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String cur = widget.currency;
    final int most = widget.most;
    final int? value = FinanceAmount.parse(_ctrl.text, cur);
    final bool ok = value != null && value > 0 && value <= most;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.guarantorName.trim().isNotEmpty) FinRow("Guarantor".tr, widget.guarantorName.trim()),
        FinRow("Still to pay back".tr, FinanceMoney.format(widget.owed, cur), strong: true),
        if (widget.balance != null) FinRow("Balance".tr, FinanceMoney.format(widget.balance!, cur)),
        if (most <= 0) FinNotice("Not enough money in your Finance wallet".tr, tone: DsTone.warning),
        const DsGap(DsSpace.lg),
        FinAmountField(label: "Amount".tr, controller: _ctrl, currency: cur, max: most > 0 ? most : null, enabled: most > 0, onChanged: (_) => setState(() {})),
        DsButton.primary(label: "Continue".tr, expand: true, onPressed: ok ? () => Get.back(result: value) : null),
      ],
    );
  }
}

/// The guarantor's card on a loan they guarantee (F35), with what the
/// borrower owes them and their own payments read live.
class _GuaranteeSection extends StatefulWidget {
  final Loan loan;
  final GuarantorCharge? charge;
  final List<Map<String, dynamic>>? installments;
  final bool scheduleFailed;
  final VoidCallback? onRetrySchedule;

  const _GuaranteeSection({required this.loan, required this.charge, required this.installments, this.scheduleFailed = false, this.onRetrySchedule});

  @override
  State<_GuaranteeSection> createState() => _GuaranteeSectionState();
}

class _GuaranteeSectionState extends State<_GuaranteeSection> {
  late final Stream<GuarantorDebt?> _debt = FinanceLendingService.guarantorDebt(widget.loan.id);
  late final Stream<List<Map<String, dynamic>>> _payments = FinanceLendingService.myGuarantorPayments(widget.loan.id);

  @override
  Widget build(BuildContext context) {
    final l = widget.loan;
    return StreamBuilder<GuarantorDebt?>(
      stream: _debt,
      builder: (context, ds) => StreamBuilder<List<Map<String, dynamic>>>(
        stream: _payments,
        builder: (context, ps) => FinancePersonName(
          uid: l.borrowerId,
          builder: (context, name, mark) => GuaranteeCard(
            loan: l,
            // The name the loan keeps, else the person's (F33).
            borrowerName: financeNameOf(l.borrowerName.isNotEmpty ? l.borrowerName : name, mark, "the borrower".tr),
            installments: widget.installments,
            scheduleFailed: widget.scheduleFailed,
            onRetrySchedule: widget.onRetrySchedule,
            charge: widget.charge,
            debt: ds.data,
            payments: ps.data ?? const [],
            now: DateTime.now(),
          ),
        ),
      ),
    );
  }
}

/// What the guarantor of a loan sees of it (F35), read-only: what is late
/// now, when Spideli may take it from their Finance wallet (the loan
/// region's rule [charge]; the next possible charge of the oldest late
/// instalment), what they paid for it, what the borrower owes them back
/// ([debt]) and their payments ([payments], the admin's). Never a borrower's
/// action.
class GuaranteeCard extends StatelessWidget {
  final Loan loan;
  final String borrowerName;

  /// The loan's schedule; null until it is read, or when it could not be
  /// ([scheduleFailed]): what is late is never said before it is known.
  final List<Map<String, dynamic>>? installments;

  /// The schedule could not be read: said, with Retry ([onRetrySchedule]).
  final bool scheduleFailed;
  final VoidCallback? onRetrySchedule;

  /// The loan region's rule; null until its settings are read: neither the
  /// rule nor the next possible charge is said before.
  final GuarantorCharge? charge;
  final GuarantorDebt? debt;
  final List<Map<String, dynamic>> payments;
  final DateTime now;

  const GuaranteeCard({
    super.key,
    required this.loan,
    required this.borrowerName,
    required this.installments,
    this.scheduleFailed = false,
    this.onRetrySchedule,
    required this.charge,
    this.debt,
    this.payments = const [],
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final String cur = loan.currency;
    final List<Map<String, dynamic>>? schedule = installments;
    final GuarantorCharge? rule = charge;
    final int? overdue = schedule == null ? null : GuarantorLate.overdue(schedule, now);
    final DateTime? next = schedule != null && rule != null && (overdue ?? 0) > 0 ? GuarantorLate.nextCharge(schedule, rule, now) : null;
    final GuarantorDebt? d = debt;
    final c = DsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FinSection(
          title: "Your guarantee".tr,
          divided: true,
          // The rule the guarantor signed, as it applies now.
          footnote: rule == null ? null : GuarantorNote.chargeRule(rule, borrower: borrowerName, currency: cur, tr: (key, params) => key.trParams(params)),
          children: [
            if (overdue != null)
              FinRow("Overdue now".tr, FinanceMoney.format(overdue, cur), strong: true, valueColor: overdue > 0 ? c.dangerStrong : null)
            else if (scheduleFailed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                child: DsInlineAlert(
                  tone: DsTone.danger,
                  message: "Could not load this. Check your connection and try again.".tr,
                  actionLabel: "Retry".tr,
                  onAction: onRetrySchedule,
                ),
              )
            else
              FinRow("Overdue now".tr, '', strong: true, trailing: DsShimmer(child: DsSkeleton.line(width: 72, height: 14))),
            if (next != null) FinRow("Next possible charge".tr, _date(next)),
            FinRow("Paid by you".tr, FinanceMoney.format(loan.guarantorPaidAmount, cur)),
            if (d != null && d.owed > 0) FinRow("Owed back to you".tr, FinanceMoney.format(d.owed, cur)),
            if (d != null && d.repaidAmount > 0) FinRow("Paid back to you".tr, FinanceMoney.format(d.repaidAmount, cur)),
          ],
        ),
        if (payments.isNotEmpty)
          FinSection(
            title: "Your payments".tr,
            divided: true,
            children: [
              for (final p in payments)
                FinListTile(
                  icon: Icons.north_east_rounded,
                  title: FinanceUi.date(p['createdAt']),
                  subtitle: (p['reference'] ?? '').toString().isEmpty ? null : ltrRef(p['reference']),
                  // Out of their Finance wallet.
                  amount: FinanceMoney.signed(-FinanceSummary.intOf(p['amount']), cur),
                  status: p['status']?.toString(),
                  statusLabel: _Repayments._label(p['status']?.toString()).tr,
                ),
            ],
          ),
      ],
    );
  }
}

/// A supporting line at the top of a form section (what its fields are for).
class _Hint extends StatelessWidget {
  final String text;

  const _Hint(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: DsSpace.md),
        child: Text(text, style: DsTypography.bodySm.copyWith(color: DsColors.of(context).textSecondary)),
      );
}

/// F38: over the installments of a request with the borrower's terms: their
/// dates are those of a pay-out today (the binding ones are set when the
/// loan is paid out).
class _PaidOutTodayCaption extends StatelessWidget {
  const _PaidOutTodayCaption();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
        child: Text("If the loan is paid out today".tr, style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
      );
}

/// A show / hide line inside a section, at least 48 px tall.
class _Toggle extends StatelessWidget {
  final String label;
  final bool expanded;
  final VoidCallback onTap;

  const _Toggle({required this.label, required this.expanded, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final brand = FinColors.brand(context);
    return Semantics(
      button: true,
      expanded: expanded,
      child: InkWell(
        onTap: onTap,
        borderRadius: DsRadius.brSm,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(child: Text(label, style: DsTypography.label.copyWith(color: brand))),
              Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: brand, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuarantorRequestsBanner extends StatelessWidget {
  const _GuarantorRequestsBanner();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Loan>>(
      stream: FinanceLendingService.guarantorRequests(),
      builder: (context, snap) {
        final requests = snap.data ?? const [];
        if (requests.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final r in requests)
                DsInlineAlert(
                  tone: DsTone.warning,
                  title: "Guarantor Request".tr,
                  message: "You were invited as a guarantor for a loan of @amount.".trParams({
                    'amount': FinanceMoney.format(r.amount, r.currency),
                  }),
                  actionLabel: "Respond".tr,
                  // F15: the loan, the note to read and sign, then the answer.
                  onAction: () => Get.to(() => GuarantorRequestScreen(loanId: r.id)),
                ),
            ],
          ),
        );
      },
    );
  }

}

class _MyCreditScoreCard extends StatelessWidget {
  const _MyCreditScoreCard();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<CreditScore?>(
      stream: FinanceLendingService.myCreditScore(),
      builder: (context, snap) {
        final score = snap.data;
        if (score == null) return const SizedBox.shrink();
        final c = DsColors.of(context);
        return Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.md),
          child: Container(
            padding: const EdgeInsets.all(DsSpace.md),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(DsRadius.md),
              border: Border.all(color: c.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text("Credit Score".tr, style: DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
                    FinStatusChip(
                      status: score.isGood ? 'completed' : (score.isFair ? 'neutral' : 'restricted'),
                      label: _bandText(score.band.trim().toLowerCase()),
                    ),
                  ],
                ),
                const DsGap(DsSpace.xs),
                Row(
                  children: [
                    Text('${score.score}', style: DsTypography.h2.copyWith(color: c.textPrimary).tabular),
                    Text(' / 850', style: DsTypography.bodySm.copyWith(color: c.textSecondary)),
                  ],
                ),
                if (score.factors.isNotEmpty) ...[
                  const DsGap(DsSpace.xs),
                  for (final f in score.factors)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
                      child: Row(
                        children: [
                          Icon(
                            f.isPositive ? Icons.check_circle_outline_rounded : Icons.info_outline_rounded,
                            size: 14,
                            color: f.isPositive ? c.success : c.warning,
                          ),
                          const DsGap(DsSpace.xs),
                          Expanded(
                            child: Text(
                              '${_reasonText(f.label)}${f.detail.isNotEmpty ? ' · ${f.detail}' : ''}',
                              style: DsTypography.caption.copyWith(color: c.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

void _showExtensionDialog(BuildContext context, Loan loan, Map<String, dynamic> installment) {
  int days = 14;
  final reasonCtrl = TextEditingController();
  final int number = FinanceSummary.intOf(installment['number']);

  Get.dialog(
    StatefulBuilder(
      builder: (context, setDialogState) {
        return AlertDialog(
          title: Text("Request Deadline Extension".tr),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text("Installment #@num (@amount)".trParams({
                'num': '$number',
                'amount': FinanceMoney.format(FinanceSummary.intOf(installment['amount']), loan.currency),
              }), style: DsTypography.bodyStrong),
              const DsGap(DsSpace.md),
              DsFieldLabel("Extension Duration".tr),
              Wrap(
                spacing: DsSpace.sm,
                children: [
                  for (final d in [7, 14, 30])
                    ChoiceChip(
                      label: Text("@d days".trParams({'d': '$d'})),
                      selected: days == d,
                      onSelected: (_) => setDialogState(() => days = d),
                    ),
                ],
              ),
              const DsGap(DsSpace.md),
              DsTextField(
                label: "Reason for extension".tr,
                controller: reasonCtrl,
                maxLines: 2,
                requiredMark: true,
              ),
              const DsGap(DsSpace.xs),
              Text("Note: Extension requests are reviewed by administration and may carry additional interest.".tr,
                  style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Get.back(), child: Text("Cancel".tr)),
            TextButton(
              onPressed: () async {
                if (reasonCtrl.text.trim().isEmpty) return;
                Get.back();
                await FinanceUi.run(
                  () => FinanceLendingService.requestExtension(
                    loanId: loan.id,
                    installmentNumber: number,
                    requestedDays: days,
                    reason: reasonCtrl.text.trim(),
                  ),
                  success: "Extension request submitted".tr,
                );
              },
              child: Text("Submit Request".tr),
            ),
          ],
        );
      },
    ),
  );
}
