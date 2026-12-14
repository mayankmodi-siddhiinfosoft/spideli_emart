import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

// Spideli Real Estate, phase 2 (10 Dec 2026): what the owner mode's new
// screens share: the labels and tones of mandates, leases, rents, repairs,
// reports, projects, units and reservations, months, money in a record's
// currency, and opening a document link (a signed lease, an invoice).

/// [amount] in a record's [currency] of [regionId].
String reRecordMoney(num amount, {required String regionId, required String currency}) => reOwnerMoney(amount, regionId: regionId, currency: currency);

/// "January 2027" from "2027-01" (the text itself when it is not a month).
String reMonthLabel(String period) {
  final DateTime? m = ReLeaseRules.monthOf(period);
  return m == null ? period : DateFormat('MMMM yyyy').format(m);
}

/// "Jun 2027".
String reShortMonth(DateTime d) => DateFormat('MMM yyyy').format(d);

/// A rent's wallet line in the app's language ("Loyer immobilier (janvier
/// 2027)"); null for any other line (RE5 2.3, RE5b 2.4).
String? reRentWalletTitle(String? note) {
  final ({String key, String period})? t = ReRentWalletLine.title(note);
  if (t == null) return null;
  return t.key.trParams({'month': reMonthLabel(t.period)});
}

/// A "Y-m-d" day as "20 Dec 2026" (the text itself when it is not a day).
String reDayText(String ymd) {
  final DateTime? d = reDayOf(ymd);
  return d == null ? ymd : reOwnerDay(d);
}

/// The message of a failed write: the rule's own text, else the guard's,
/// else [fallback] (translation keys).
String reActionError(Object e, {required String fallback}) {
  if (e is ReOwnerException) return e.message.tr;
  return switch (TransactionGuard.failureOf(e)) {
    TransactionFailure.offline => "You are offline: nothing was sent.".tr,
    TransactionFailure.unconfirmed => "We could not confirm it. Check it before trying again.".tr,
    _ => fallback.tr,
  };
}

/// Opens a document link (a signed lease, an invoice, a photo) outside the
/// app.
Future<void> openReDocument(String url) async {
  final Uri? uri = Uri.tryParse(url.trim());
  bool opened = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((Object _) => false);
  }
  if (!opened) ShowToastDialog.showToast("Could not open the document.".tr);
}

// -----------------------------------------------------------------------------
// RE4
// -----------------------------------------------------------------------------

/// A mandate's state as a short badge.
(String, DsTone) reMandateBadge(String status) => switch (status) {
      ReMandateStatus.requested => ("re_mandate_waiting".tr, DsTone.warning),
      ReMandateStatus.active => ("re_mandate_managed".tr, DsTone.success),
      ReMandateStatus.ending => ("Notice given".tr, DsTone.info),
      ReMandateStatus.refused => ("re_mandate_refused".tr, DsTone.danger),
      ReMandateStatus.cancelled => ("Withdrawn".tr, DsTone.neutral),
      ReMandateStatus.ended => ("re_mandate_ended".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

/// A mandate's state as the owner reads it (RE4 3.1).
String reMandateLine(ReMandate m) => switch (m.status) {
      ReMandateStatus.requested => "Waiting for the agency".tr,
      ReMandateStatus.active => m.startedAt == null ? "Managed by the agency".tr : 'Managed by the agency since @date'.trParams({'date': reOwnerDay(m.startedAt!)}),
      ReMandateStatus.ending => m.endsAt == null ? "Notice given".tr : 'Back with you on @date'.trParams({'date': reOwnerDay(m.endsAt!)}),
      ReMandateStatus.refused => "Refused by the agency".tr,
      ReMandateStatus.cancelled => "Request withdrawn".tr,
      ReMandateStatus.ended => "Back with you".tr,
      _ => m.status,
    };

/// "8 % of each rent".
String reFeeLine(num? fee) => fee == null ? '' : '@fee of each rent'.trParams({'fee': ReMandateRules.feeText(fee)});

/// Who manages a property the owner handed to an agency, and until when
/// (RE4 3.2): "Managed by Douala Immo since 9 Dec 2026", "Managed by
/// Douala Immo: back with you on 21 Dec 2026", or the request waiting.
String reManagedLine(ReProperty p, ReMandate? m) {
  if (m == null) return p.managedByAgency ? "Managed by an agency".tr : '';
  final String agency = m.agencyName.isEmpty ? "the agency".tr : reIso(m.agencyName);
  return switch (m.status) {
    ReMandateStatus.active => m.startedAt == null ? 'Managed by @agency'.trParams({'agency': agency}) : 'Managed by @agency since @date'.trParams({'agency': agency, 'date': reOwnerDay(m.startedAt!)}),
    ReMandateStatus.ending => m.endsAt == null
        ? 'Managed by @agency'.trParams({'agency': agency})
        : 'Managed by @agency: back with you on @date'.trParams({'agency': agency, 'date': reOwnerDay(m.endsAt!)}),
    ReMandateStatus.requested => 'Waiting for @agency to answer'.trParams({'agency': agency}),
    _ => p.managedByAgency ? 'Managed by @agency'.trParams({'agency': agency}) : '',
  };
}

// -----------------------------------------------------------------------------
// RE5
// -----------------------------------------------------------------------------

(String, DsTone) reLeaseBadge(String status) => switch (status) {
      ReLeaseStatus.pending => ("Waiting for the tenant".tr, DsTone.warning),
      ReLeaseStatus.active => ("re_lease_active".tr, DsTone.success),
      ReLeaseStatus.refused => ("re_lease_refused".tr, DsTone.danger),
      ReLeaseStatus.cancelled => ("re_lease_cancelled".tr, DsTone.neutral),
      ReLeaseStatus.ended => ("re_lease_ended".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

(String, DsTone) reRentBadge(ReLeaseRent r) => switch (r.status) {
      ReRentStatus.due => ("To pay".tr, DsTone.info),
      ReRentStatus.late => ("re_rent_late".tr, DsTone.danger),
      ReRentStatus.declared => ("Waiting for confirmation".tr, DsTone.warning),
      ReRentStatus.paid => (r.paidVia == ReRentVia.outside ? "Paid outside Spideli".tr : "re_rent_paid".tr, DsTone.success),
      _ => (r.status, DsTone.neutral),
    };

// -----------------------------------------------------------------------------
// RE5b
// -----------------------------------------------------------------------------

(String, DsTone) reRepairBadge(String status) => switch (status) {
      ReRepairStatus.waitingOwner => ("Waiting for you".tr, DsTone.warning),
      ReRepairStatus.approved => ("re_repair_approved".tr, DsTone.info),
      ReRepairStatus.refused => ("re_repair_refused".tr, DsTone.danger),
      ReRepairStatus.settled => ("Repaid to the agency".tr, DsTone.success),
      ReRepairStatus.recorded => ("re_repair_recorded".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

String rePaidByLabel(String paidBy) => switch (paidBy) {
      'agency' => "Paid by the agency".tr,
      'owner' => "Paid by you".tr,
      'tenant' => "Paid by the tenant".tr,
      _ => paidBy,
    };

(String, DsTone) reTicketBadge(String status) => switch (status) {
      ReTicketStatus.open => ("re_ticket_open".tr, DsTone.warning),
      ReTicketStatus.inProgress => ("In progress".tr, DsTone.info),
      ReTicketStatus.solved => ("re_ticket_solved".tr, DsTone.success),
      ReTicketStatus.closed => ("re_ticket_closed".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

String reTicketKindLabel(String kind) => switch (kind) {
      ReTicketKind.repair => "re_kind_repair".tr,
      ReTicketKind.complaint => "re_kind_complaint".tr,
      _ => kind,
    };

/// "Through Spideli" / "Outside Spideli".
String reViaLabel(String via) => via == ReRentVia.spideli ? "Through Spideli".tr : "Outside Spideli".tr;

// -----------------------------------------------------------------------------
// RE6
// -----------------------------------------------------------------------------

(String, DsTone) reProjectBadge(String status) => switch (status) {
      ReProjectStatus.active => ("Under construction".tr, DsTone.info),
      ReProjectStatus.completed => ("re_project_completed".tr, DsTone.success),
      ReProjectStatus.cancelled => ("re_project_cancelled".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

(String, DsTone) reUnitBadge(String status) => switch (status) {
      ReUnitStatus.available => ("re_unit_available".tr, DsTone.success),
      ReUnitStatus.reserved => ("re_unit_reserved".tr, DsTone.warning),
      ReUnitStatus.sold => ("re_unit_sold".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

(String, DsTone) reReservationBadge(String status) => switch (status) {
      ReReservationStatus.requested => ("re_reservation_waiting".tr, DsTone.warning),
      ReReservationStatus.confirmed => ("re_reservation_confirmed".tr, DsTone.success),
      ReReservationStatus.refused => ("re_reservation_refused".tr, DsTone.danger),
      ReReservationStatus.cancelled => ("re_reservation_cancelled".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

/// A status badge from a (label, tone) pair.
class ReStateBadge extends StatelessWidget {
  final (String, DsTone) state;
  final IconData? icon;

  const ReStateBadge(this.state, {super.key, this.icon});

  @override
  Widget build(BuildContext context) => DsBadge(label: state.$1, tone: state.$2, icon: icon, small: true);
}

/// "Label: value" on one line, wrapping.
class ReLabelled extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;

  const ReLabelled(this.label, this.value, {super.key, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.xxs),
      child: Text.rich(TextSpan(children: [
        // The label in its own isolate in Arabic ([reIso]): "عمولة Spideli" ends in a Latin
        // word, which otherwise ran into the amount ("Spideli: 1000 FCFA" on the AVD).
        TextSpan(text: '${reIso(label)}: ', style: t.bodySm.copyWith(color: c.textMuted)),
        TextSpan(text: value, style: (strong ? t.bodyStrong : t.bodySm).copyWith(color: c.textPrimary)),
      ])),
    );
  }
}

/// A project's progress bar with "{p} % done".
class ReProgressLine extends StatelessWidget {
  final int progress;

  const ReProgressLine({super.key, required this.progress});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Row(children: [
      Expanded(child: DsProgressBar(value: progress / 100, tone: progress >= 100 ? DsTone.success : DsTone.brand)),
      const DsGap(DsSpace.sm),
      Text('@p % done'.trParams({'p': '$progress'}), style: t.caption.copyWith(fontWeight: FontWeight.w600)),
    ]);
  }
}
