import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate, RE5 (APP-SPEC-RE5-LEASES-RENT section 6, question
/// 3): the leases of the owner's properties and their rents, read only. The
/// agency or the owner writes them in the Store panel; the tenant answers
/// and pays on the website or in the Customer app.
///
/// Archetype **A - list**. [standalone]: its own screen; else the owner
/// mode's page.
class ReOwnerLeasesScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerLeasesScreen({super.key, this.standalone = false});

  @override
  State<ReOwnerLeasesScreen> createState() => _ReOwnerLeasesScreenState();
}

class _ReOwnerLeasesScreenState extends State<ReOwnerLeasesScreen> {
  late Stream<List<ReLease>> _leases = ReOwnerRecordsService.myLeases();
  late Stream<List<ReLeaseRent>> _rents = ReOwnerRecordsService.myRents();

  void _reload() => setState(() {
        _leases = ReOwnerRecordsService.myLeases();
        _rents = ReOwnerRecordsService.myRents();
      });

  @override
  Widget build(BuildContext context) {
    final Widget body = StreamBuilder<List<ReLeaseRent>>(
      stream: _rents,
      builder: (context, rentsSnap) {
        return StreamBuilder<List<ReLease>>(
          stream: _leases,
          builder: (context, snap) {
            if (snap.hasError || rentsSnap.hasError) return DsErrorState(message: "Could not load the leases. Check your connection and try again.".tr, onRetry: _reload);
            if (!snap.hasData || !rentsSnap.hasData) return const DsSkeletonList(itemCount: 3);
            final List<ReLease> leases = snap.data!;
            final List<ReLeaseRent> rents = rentsSnap.data!;
            if (leases.isEmpty) {
              return DsEmptyState(
                icon: Icons.key_outlined,
                title: "No lease yet".tr,
                message: "The leases of your properties show here once the agency or you write them in the Store panel.".tr,
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
              children: [
                for (final ReLease l in leases)
                  _LeaseCard(
                    key: ValueKey(l.id),
                    lease: l,
                    rents: rents.where((r) => r.leaseId == l.id).toList(),
                    onTap: () => Get.to(() => ReOwnerLeaseScreen(lease: l), preventDuplicates: false),
                  ),
              ],
            );
          },
        );
      },
    );
    if (widget.standalone) return DsScaffold(title: "Leases and rents".tr, body: body);
    return body;
  }
}

/// "{rent + charges} each month, due on day {dueDay}".
String reMonthlyLine(ReLease l) => '@amount each month, due on day @day'.trParams({'amount': reRecordMoney(l.monthly, regionId: l.regionId, currency: l.currency), 'day': '${l.dueDay}'});

class _LeaseCard extends StatelessWidget {
  final ReLease lease;
  final List<ReLeaseRent> rents;
  final VoidCallback onTap;

  const _LeaseCard({super.key, required this.lease, required this.rents, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReLease l = lease;
    final int late = ReLeaseRules.lateCount(rents);
    final int declared = rents.where((r) => r.status == ReRentStatus.declared).length;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: onTap,
      semanticLabel: l.propertyTitle,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(l.propertyTitle.isEmpty ? "Untitled property".tr : reIso(l.propertyTitle), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm)),
          const DsGap(DsSpace.sm),
          ReStateBadge(reLeaseBadge(l.status)),
        ]),
        if (l.tenantName.isNotEmpty) Text('Tenant: @name'.trParams({'name': reIso(l.tenantName)}), style: t.bodySm.copyWith(color: c.textSecondary)),
        Text(reMonthlyLine(l), style: t.bodySm.copyWith(color: c.brandStrong, fontWeight: FontWeight.w600)),
        if (l.agencyId.isNotEmpty) Text("Managed by the agency".tr, style: t.caption.copyWith(color: c.textSecondary)),
        if (late > 0 || declared > 0) ...[
          const DsGap(DsSpace.xs),
          Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
            if (late > 0) DsBadge(label: '@n late rent(s)'.trParams({'n': '$late'}), tone: DsTone.danger, small: true),
            if (declared > 0) DsBadge(label: '@n to confirm'.trParams({'n': '$declared'}), tone: DsTone.warning, small: true),
          ]),
        ],
      ]),
    );
  }
}

/// One lease of the owner's (RE5): its terms and every rent, the newest
/// month first, with how it was paid and the parts (read only).
///
/// Archetype **B - detail**.
class ReOwnerLeaseScreen extends StatefulWidget {
  final ReLease lease;

  const ReOwnerLeaseScreen({super.key, required this.lease});

  @override
  State<ReOwnerLeaseScreen> createState() => _ReOwnerLeaseScreenState();
}

class _ReOwnerLeaseScreenState extends State<ReOwnerLeaseScreen> {
  late final Stream<List<ReLeaseRent>> _rents = ReOwnerRecordsService.myRents();
  late final Stream<List<ReMandate>> _mandates = ReOwnerRecordsService.myMandates();

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReLease l = widget.lease;
    String money(num v) => reRecordMoney(v, regionId: l.regionId, currency: l.currency);
    return DsScaffold(
      title: l.propertyTitle.isEmpty ? "Lease".tr : reIso(l.propertyTitle),
      body: StreamBuilder<List<ReMandate>>(
        stream: _mandates,
        builder: (context, mandatesSnap) => StreamBuilder<List<ReLeaseRent>>(
        stream: _rents,
        builder: (context, snap) {
          // The agency's fee on a rent paid outside (RE9 2.2): the lease's mandate.
          final num? fee = (mandatesSnap.data ?? const <ReMandate>[]).firstWhereOrNull((m) => m.id == l.mandateId)?.feePercent;
          final List<ReLeaseRent> rents = (snap.data ?? const <ReLeaseRent>[]).where((r) => r.leaseId == l.id).toList()..sort(ReLeaseRules.rentsNewestFirst);
          return ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              Align(alignment: AlignmentDirectional.centerStart, child: ReStateBadge(reLeaseBadge(l.status))),
              const DsGap(DsSpace.sm),
              DsCard.outlined(
                padding: const EdgeInsets.all(DsSpace.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (l.tenantName.isNotEmpty) DsInfoRow(label: "Tenant".tr, value: reIso(l.tenantName)),
                  DsInfoRow(label: "re_lease_rent".tr, value: money(l.rent)),
                  DsInfoRow(label: "Charges".tr, value: money(l.charges)),
                  DsInfoRow(label: "To pay each month".tr, value: money(l.monthly), emphasize: true),
                  DsInfoRow(label: "Due day".tr, value: '${l.dueDay}'),
                  DsInfoRow(label: "re_lease_deposit".tr, value: money(l.deposit)),
                  if (l.startDate != null) DsInfoRow(label: "re_lease_start".tr, value: reOwnerDay(l.startDate!)),
                  DsInfoRow(label: "End".tr, value: l.endDate == null ? "No end date".tr : reOwnerDay(l.endDate!)),
                  if (l.status == ReLeaseStatus.ended && l.endReason.isNotEmpty) DsInfoRow(label: "Reason".tr, value: reIso(l.endReason)),
                ]),
              ),
              if (l.documentUrl.isNotEmpty) ...[
                const DsGap(DsSpace.sm),
                DsButton.secondary(label: "The signed lease".tr, icon: Icons.description_outlined, expand: true, onPressed: () => openReDocument(l.documentUrl)),
              ],
              DsSectionHeader(title: "Rents".tr, icon: Icons.calendar_month_outlined),
              if (!snap.hasData)
                const DsSkeletonList(itemCount: 2)
              else if (rents.isEmpty)
                Text("No rent yet: each month's rent shows here once it is due.".tr, style: t.bodySm.copyWith(color: c.textSecondary))
              else
                for (final ReLeaseRent r in rents) ReOwnerRentCard(key: ValueKey(r.id), rent: r, dueDay: l.dueDay, feePercent: fee),
            ],
          );
        },
      ),
      ),
    );
  }
}

/// One rent as the owner sees it: the month, the amount, the state, how it
/// was paid and, once paid, its parts.
class ReOwnerRentCard extends StatelessWidget {
  final ReLeaseRent rent;
  final int dueDay;

  /// The fee of the lease's mandate (a rent paid outside on an agency's
  /// management).
  final num? feePercent;

  const ReOwnerRentCard({super.key, required this.rent, required this.dueDay, this.feePercent});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReLeaseRent r = rent;
    String money(num v) => reRecordMoney(v, regionId: r.regionId, currency: r.currency);
    final DateTime? due = ReLeaseRules.dueOn(r.period, dueDay);
    final ReStatementLine? parts = r.isPaid ? ReStatementRules.line(r, feePercent: feePercent) : null;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(reMonthLabel(r.period), style: t.bodyStrong)),
          Text(money(r.amount), style: t.bodyStrong.tabular),
        ]),
        const DsGap(DsSpace.xxs),
        Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ReStateBadge(reRentBadge(r)),
          if (due != null && !r.isPaid) Text('Due on @date'.trParams({'date': reOwnerDay(due)}), style: t.caption.copyWith(color: c.textSecondary)),
          if (r.isPaid && r.paidAt != null) Text('Paid on @date'.trParams({'date': reOwnerDay(r.paidAt!)}), style: t.caption.copyWith(color: c.textSecondary)),
        ]),
        if (r.status == ReRentStatus.declared) ...[
          const DsGap(DsSpace.xs),
          Text("The tenant says it was paid another way: the agency or you confirm it in the Store panel.".tr, style: t.caption.copyWith(color: c.textSecondary)),
          if (r.paidOn.isNotEmpty) ReLabelled("Paid on (the tenant)".tr, reDayText(r.paidOn)),
          if (r.paymentMethod.isNotEmpty) ReLabelled("How".tr, reIso(r.paymentMethod)),
          if (r.proofUrl.isNotEmpty)
            Align(alignment: AlignmentDirectional.centerStart, child: DsButton.ghost(label: "The proof".tr, icon: Icons.attach_file_rounded, size: DsButtonSize.sm, onPressed: () => openReDocument(r.proofUrl))),
        ],
        if (r.rejectReason.isNotEmpty && !r.isPaid) ReLabelled("Declaration rejected".tr, reIso(r.rejectReason)),
        if (parts != null) ...[
          const DsGap(DsSpace.xs),
          ReLabelled("How it was paid".tr, [reViaLabel(r.paidVia), reIso(r.paymentMethod)].where((x) => x.isNotEmpty).join(' · ')),
          ReLabelled("Spideli's commission".tr, money(parts.commission)),
          if (r.agencyId.isNotEmpty) ReLabelled("The agency's fee".tr, money(parts.fee)),
          if (parts.repairs > 0) ReLabelled("Repairs".tr, money(parts.repairs)),
          ReLabelled("Your net".tr, money(parts.net), strong: true),
        ],
      ]),
    );
  }
}
