import 'package:customer/models/real_estate_records.dart';
import 'package:customer/screen_ui/real_estate/property_details_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

// Spideli Real Estate, phase 2 (10 Dec 2026): what the tenant's and the
// buyer's new screens share (RE5 leases and rents, RE5b reports, RE6 projects
// and reservations): the website the leases and rents are answered and paid
// on, the labels and tones of each state, months and days, photos, the
// report's messages.

/// The website the lease and rent pages open on: spideli.com. A .qa build on
/// the local emulators may name a local stand-in (CARPOOL_SITE_URL, the same
/// stand-in as the carpool's pages); any other build always opens
/// spideli.com.
String reSiteBase() {
  if (!const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) return ReLeaseRules.siteBase;
  const String local = String.fromEnvironment('CARPOOL_SITE_URL');
  return local.isEmpty ? ReLeaseRules.siteBase : local;
}

/// The message of a failed write: the guard's (offline, not confirmed),
/// else [fallback] (a translation key).
String reWriteError(Object e, {required String fallback}) => switch (TransactionGuard.failureOf(e)) {
      TransactionFailure.offline => "You are offline: nothing was sent.".tr,
      TransactionFailure.unconfirmed => "We could not confirm it. Check it before trying again.".tr,
      _ => fallback.tr,
    };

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
  return d == null ? ymd : reDay(d);
}

/// "{rent + charges} each month, due on day {dueDay}" (RE5 3.1).
String reMonthlyLine(ReLease l) => '@amount each month, due on day @day'.trParams({'amount': reMoney(l.monthly, regionId: l.regionId, currency: l.currency), 'day': '${l.dueDay}'});

/// A lease's state for its tenant (RE5 3.1).
(String, DsTone) reLeaseBadge(String status) => switch (status) {
      ReLeaseStatus.pending => ("Waiting for your answer".tr, DsTone.warning),
      ReLeaseStatus.active => ("re_lease_active".tr, DsTone.success),
      ReLeaseStatus.refused => ("re_lease_refused".tr, DsTone.danger),
      ReLeaseStatus.cancelled => ("re_lease_cancelled".tr, DsTone.neutral),
      ReLeaseStatus.ended => ("re_lease_ended".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

/// A rent's state for its tenant (RE5 3.2): to pay, late, waiting for the
/// agency's or the landlord's confirmation, paid (outside Spideli).
(String, DsTone) reRentBadge(ReLeaseRent r) => switch (r.status) {
      ReRentStatus.due => ("To pay".tr, DsTone.info),
      ReRentStatus.late => ("re_rent_late".tr, DsTone.danger),
      ReRentStatus.declared => ("Waiting for confirmation".tr, DsTone.warning),
      ReRentStatus.paid => (
          r.paidAt == null
              ? "re_rent_paid".tr
              : (r.paidVia == ReRentVia.outside ? 'Paid outside Spideli on @date' : 'Paid on @date').trParams({'date': reDay(r.paidAt!)}),
          DsTone.success
        ),
      _ => (r.status, DsTone.neutral),
    };

/// A report's state (RE5b 3.1).
(String, DsTone) reTicketBadge(String status) => switch (status) {
      ReTicketStatus.open => ("re_ticket_open".tr, DsTone.warning),
      ReTicketStatus.inProgress => ("In progress".tr, DsTone.info),
      ReTicketStatus.solved => ("re_ticket_solved".tr, DsTone.success),
      ReTicketStatus.closed => ("re_ticket_closed".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

/// "Repair" / "Complaint".
String reTicketKindLabel(String kind) => switch (kind) {
      ReTicketKind.repair => "re_kind_repair".tr,
      ReTicketKind.complaint => "re_kind_complaint".tr,
      _ => kind,
    };

/// A project's state (RE6 3.1).
(String, DsTone) reProjectBadge(String status) => switch (status) {
      ReProjectStatus.active => ("Under construction".tr, DsTone.info),
      ReProjectStatus.completed => ("re_project_completed".tr, DsTone.success),
      ReProjectStatus.cancelled => ("re_project_cancelled".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

/// A unit's state (RE6 3.2).
(String, DsTone) reUnitBadge(String status) => switch (status) {
      ReUnitStatus.available => ("re_unit_available".tr, DsTone.success),
      ReUnitStatus.reserved => ("re_unit_reserved".tr, DsTone.warning),
      ReUnitStatus.sold => ("re_unit_sold".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

/// A reservation's state for its client (RE6 3.4).
(String, DsTone) reReservationBadge(String status) => switch (status) {
      ReReservationStatus.requested => ("re_reservation_waiting".tr, DsTone.warning),
      ReReservationStatus.confirmed => ("re_reservation_confirmed".tr, DsTone.success),
      ReReservationStatus.refused => ("re_reservation_refused".tr, DsTone.danger),
      ReReservationStatus.cancelled => ("re_reservation_cancelled".tr, DsTone.neutral),
      _ => (status, DsTone.neutral),
    };

/// A unit's type, area and bedrooms ("Apartment · 85 m² · 3 bedroom(s)").
/// The type and the area in their own isolates in Arabic ([reIso]): else
/// "m² · 3" ran together left to right and read "85 3 · m²" (AVD, 11 Dec 2026).
String reUnitFacts(RePresaleUnit u, String typeName) => [
      reIso(typeName),
      if (u.area != null && u.area! > 0) reIso('${reArea(u.area!)} m²'),
      if (u.bedrooms != null && u.bedrooms! > 0) '@n bedroom(s)'.trParams({'n': '${u.bedrooms}'}),
    ].where((s) => s.isNotEmpty).join(' · ');

/// A state badge from a (label, tone) pair.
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

/// A label and its value on a row, the value at the end.
class ReTermRow extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;

  const ReTermRow(this.label, this.value, {super.key, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(label, style: t.bodySm.copyWith(color: c.textSecondary))),
        const DsGap(DsSpace.md),
        Flexible(child: Text(value, textAlign: TextAlign.end, style: (strong ? t.bodyStrong : t.body).copyWith(color: c.textPrimary))),
      ]),
    );
  }
}

/// A project's progress bar with "{p} % done" (RE6 3.1).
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

/// A row of photo thumbnails; a tap opens them full screen.
class RePhotoStrip extends StatelessWidget {
  final List<String> photos;
  final double size;

  const RePhotoStrip({super.key, required this.photos, this.size = 72});

  @override
  Widget build(BuildContext context) => Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [
        for (int i = 0; i < photos.length; i++)
          GestureDetector(
            onTap: () => Get.to(() => RePhotoViewer(photos: photos, initial: i)),
            child: DsImage(url: photos[i], width: size, height: size, radius: DsRadius.md, errorIcon: Icons.image_not_supported_outlined, semanticLabel: '${"Photo".tr} ${i + 1}'),
          ),
      ]);
}

/// A message of a report's thread: the tenant's own ([mine]) on one side,
/// the agency's, the landlord's or Spideli's on the other (RE5b 3.2).
class ReMessageBubble extends StatelessWidget {
  final ReTicketMessage message;
  final bool mine;

  const ReMessageBubble({super.key, required this.message, required this.mine});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReTicketMessage m = message;
    final String who = switch (m.by) {
      'tenant' => "You".tr,
      'agency' => m.name.isEmpty ? "Your agency".tr : m.name,
      'owner' => m.name.isEmpty ? "Your landlord".tr : m.name,
      'admin' => "Spideli".tr,
      _ => m.name,
    };
    return Align(
      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        child: Container(
          margin: const EdgeInsets.only(bottom: DsSpace.sm),
          padding: const EdgeInsets.all(DsSpace.md),
          decoration: BoxDecoration(color: mine ? c.brandSoft : c.surfaceAlt, borderRadius: BorderRadius.circular(DsRadius.lg)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text([who, if (m.at != null) reDayTime(m.at!)].join(' · '), style: t.caption.copyWith(color: c.textSecondary, fontWeight: FontWeight.w600)),
            if (m.text.isNotEmpty) ...[const DsGap(DsSpace.xxs), Text(reIso(m.text), style: t.body)],
            if (m.photos.isNotEmpty) ...[const DsGap(DsSpace.xs), RePhotoStrip(photos: m.photos, size: 64)],
          ]),
        ),
      ),
    );
  }
}
