import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:customer/screen_ui/finance/lending_screens.dart' show LoanScreen;
import 'package:customer/screen_ui/help_support_screen/help_support_screen.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_lending_rules.dart' show GuarantorDebt;
import 'package:customer/utils/finance_rules.dart' show FinanceMoney, ltr;
import 'package:customer/utils/finance_security_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

// Other modules check a restriction with FinanceRestriction.blocks(userDoc, scope).
export 'package:customer/utils/finance_security_rules.dart' show FinanceRestriction, FinanceRestrictionInfo;

/// The admin's restriction of the user (blacklist, situation of insolvency:
/// `users/{uid}.financeRestriction`, .claude/FINANCE-DIRECT-FIRESTORE.md
/// section 3.12) told to the user it concerns: what is blocked, why, since
/// when, and how to reach support. Nothing at all when the user is not
/// restricted, while loading, or when the profile cannot be read (the
/// actions themselves are refused by the rules either way).
class FinanceRestrictionNotice extends StatefulWidget {
  /// The data of `users/{uid}` already read by the screen; null when the
  /// notice reads it itself ([FinanceService.myProfile]).
  final Map<String, dynamic>? profile;
  final bool _reads;

  /// Space around the notice when it is shown.
  final EdgeInsetsGeometry padding;

  /// Shown only when the restriction blocks this service (`transfers`,
  /// `payments`…): at the top of that service, before the customer fills a
  /// form that would be refused. Null: any restriction (Finance Home).
  final String? scope;

  /// The loan the screen shows (F35): its own banner says what is owed to
  /// its guarantor, so a restriction set because a guarantor paid is not
  /// said twice while that loan's debt is owed.
  final String? loanId;

  /// Reads the user's profile itself (e.g. at the top of Finance Home).
  const FinanceRestrictionNotice({super.key, this.padding = const EdgeInsets.only(bottom: DsSpace.lg), this.scope, this.loanId})
      : profile = null,
        _reads = true;

  /// From the profile the screen already reads (null while it loads).
  const FinanceRestrictionNotice.of(this.profile, {super.key, this.padding = const EdgeInsets.only(bottom: DsSpace.lg), this.scope, this.loanId}) : _reads = false;

  @override
  State<FinanceRestrictionNotice> createState() => _FinanceRestrictionNoticeState();

  /// "Loans, Tontines": the restricted services, by name.
  static String scopeLabel(String scope) => switch (scope) {
        FinanceRestriction.loans => "Loans".tr,
        FinanceRestriction.tontines => "Tontines".tr,
        'savings' => "Savings".tr,
        'transfers' => "Transfers".tr,
        'payments' => "Payments".tr,
        'wallet' => "Wallet".tr,
        'cards' => "Virtual cards".tr,
        'investments' => "Investments".tr,
        'insurance' => "Insurance".tr,
        _ => scope,
      };
}

class _FinanceRestrictionNoticeState extends State<FinanceRestrictionNotice> {
  // One subscription for the notice's life (the stream is shared anyway).
  Stream<Map<String, dynamic>>? _profile;

  @override
  void initState() {
    super.initState();
    if (widget._reads && FinanceService.uid.isNotEmpty) _profile = FinanceService.myProfile();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget._reads) return _notice(widget.profile);
    final stream = _profile;
    if (stream == null) return const SizedBox.shrink();
    return StreamBuilder<Map<String, dynamic>>(stream: stream, builder: (context, snap) => _notice(snap.data));
  }

  Widget _notice(Map<String, dynamic>? profile) {
    final FinanceRestrictionInfo? r = FinanceRestriction.of(profile, toDate: (v) => v is Timestamp ? v.toDate() : null);
    if (r == null || (widget.scope != null && !r.covers(widget.scope!))) return const SizedBox.shrink();
    // F35: set because a guarantor paid for the user: paying them back lifts it.
    if (r.isGuarantorPaid) return _GuarantorPaid(restriction: r, padding: widget.padding, loanId: widget.loanId);
    final List<String> lines = [
      r.isTotal
          ? "Your Spideli Finance account is restricted for all Spideli Finance services.".tr
          : "Your Spideli Finance account is restricted for: @services.".trParams({'services': r.scopes.map(FinanceRestrictionNotice.scopeLabel).join(', ')}),
      if (r.reason.isNotEmpty) '${"Reason".tr}: ${r.reason}',
      if (r.since != null) '${"Since".tr}: ${ltr(DateFormat('dd MMM yyyy').format(r.since!))}',
      "Contact support to find out more or to settle your situation.".tr,
    ];
    return Padding(
      padding: widget.padding,
      child: DsInlineAlert(
        tone: DsTone.danger,
        icon: Icons.gpp_bad_outlined,
        title: "Account restricted".tr,
        message: lines.join('\n'),
        actionLabel: "Contact support".tr,
        onAction: () => Get.to(HelpSupportScreen(isNavigateViaNotification: false)),
      ),
    );
  }
}

/// A restriction set because a guarantor paid for the user (F35), with what
/// they owe their guarantors read live.
class _GuarantorPaid extends StatefulWidget {
  final FinanceRestrictionInfo restriction;
  final EdgeInsetsGeometry padding;
  final String? loanId;

  const _GuarantorPaid({required this.restriction, required this.padding, this.loanId});

  @override
  State<_GuarantorPaid> createState() => _GuarantorPaidState();
}

class _GuarantorPaidState extends State<_GuarantorPaid> {
  late final Stream<List<GuarantorDebt>> _debts = FinanceLendingService.myGuarantorDebts();

  @override
  Widget build(BuildContext context) => StreamBuilder<List<GuarantorDebt>>(
        stream: _debts,
        builder: (context, snap) {
          final List<GuarantorDebt> owed = [for (final d in snap.data ?? const <GuarantorDebt>[]) if (d.owed > 0) d];
          final String? here = widget.loanId;
          // On a loan's own screen: said there while its debt is owed (and nothing until read).
          if (here != null && (!snap.hasData || owed.any((d) => d.id == here))) return const SizedBox.shrink();
          // The loan to pay back: the one the restriction names while owed, else any owed.
          final String target = owed.any((d) => d.id == widget.restriction.loanId)
              ? widget.restriction.loanId
              : (owed.isNotEmpty ? owed.first.id : widget.restriction.loanId);
          return Padding(
            padding: widget.padding,
            child: GuarantorPaidNotice(
              owed: GuarantorDebt.owedByCurrency(owed),
              since: widget.restriction.since,
              onPay: target.isEmpty || target == here ? null : () => Get.to(() => LoanScreen(loanId: target)),
            ),
          );
        },
      );
}

/// The user's loans are restricted because a guarantor paid for them (F35):
/// "Pay your guarantor back first", what they owe ([owed], per currency;
/// empty while unknown), since when, and the loan to pay back ([onPay]).
class GuarantorPaidNotice extends StatelessWidget {
  final Map<String, int> owed;
  final DateTime? since;
  final VoidCallback? onPay;

  const GuarantorPaidNotice({super.key, this.owed = const {}, this.since, this.onPay});

  @override
  Widget build(BuildContext context) {
    final List<String> lines = [
      "Your guarantor paid late instalments of your loan for you. You can ask for a new loan once you pay them back.".tr,
      if (owed.isNotEmpty) '${"Still to pay back".tr}: ${owed.entries.map((e) => FinanceMoney.format(e.value, e.key)).join(' + ')}',
      if (since != null) '${"Since".tr}: ${ltr(DateFormat('dd MMM yyyy').format(since!))}',
    ];
    return DsInlineAlert(
      tone: DsTone.danger,
      icon: Icons.gpp_bad_outlined,
      title: "Pay your guarantor back first".tr,
      message: lines.join('\n'),
      actionLabel: onPay == null ? null : "Pay my guarantor back".tr,
      onAction: onPay,
    );
  }
}
