import 'package:customer/models/real_estate_records.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/real_estate/re_records_widgets.dart';
import 'package:customer/screen_ui/real_estate/re_tickets_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/re_rentals_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// What a website page did: the lease or the rent as the server has it.
Map<String, dynamic>? _statusOf(String? status) => status == null ? null : {'status': status};

/// Opens the website's page of the tenant's lease (RE5 3.4: accept or refuse
/// it there, signed in with the app's account) and follows the lease until
/// it is answered. [action]: `accept` or `refuse`, the page's first step.
Future<void> openLeaseAnswerPage(ReLease lease, {required String action}) async {
  final Map<String, String>? headers;
  try {
    await TransactionGuard.requireOnline();
    headers = await websiteAuthHeaders();
  } catch (e) {
    debugPrint('real estate: lease page not opened (${e.runtimeType})');
    TransactionGuard.show(e);
    return;
  }
  final Uri page = ReLeaseRules.leasePage(lease.id, base: reSiteBase()).replace(queryParameters: {'action': action});
  final Map<String, dynamic>? result = await openWebsitePage(
    FinanceTopupScreen(
      topupId: lease.id,
      title: "Your lease".tr,
      barTitle: "Your lease".tr,
      page: page,
      leaveMessage: "If you already answered, your lease shows its new state in My rentals, even if you leave.".tr,
      status: ReRentalsService.lease(lease.id).map((l) => _statusOf(l?.status)),
      readNow: () async => _statusOf((await ReRentalsService.readLease(lease.id))?.status),
      headers: headers,
      isFinal: (d) => d != null && d['status'] != ReLeaseStatus.pending,
    ),
  );
  switch (result?['status']) {
    case ReLeaseStatus.active:
      ShowToastDialog.showToast("Your lease is active.".tr);
    case ReLeaseStatus.refused:
      ShowToastDialog.showToast("You refused the lease.".tr);
  }
}

/// Opens the website's page of the tenant's rent (RE5 3.4: pay it, or
/// declare it paid another way) and follows the rent until it is paid or
/// declared. [action]: `pay` or `declare`, the page's first step.
Future<void> openRentPage(ReLeaseRent rent, {required String action}) async {
  final Map<String, String>? headers;
  try {
    await TransactionGuard.requireOnline();
    headers = await websiteAuthHeaders();
  } catch (e) {
    debugPrint('real estate: rent page not opened (${e.runtimeType})');
    TransactionGuard.show(e);
    return;
  }
  final Uri page = ReLeaseRules.rentPage(rent.id, base: reSiteBase()).replace(queryParameters: {'action': action});
  final Map<String, dynamic>? result = await openWebsitePage(
    FinanceTopupScreen(
      topupId: rent.id,
      title: "Pay the rent".tr,
      barTitle: (action == 'declare' ? "Already paid another way?" : "Pay the rent").tr,
      page: page,
      leaveMessage: "If you already paid or declared it, the rent shows its new state in My rentals, even if you leave.".tr,
      status: ReRentalsService.rent(rent.id).map((r) => _statusOf(r?.status)),
      readNow: () async => _statusOf((await ReRentalsService.readRent(rent.id))?.status),
      headers: headers,
      isFinal: (d) => d != null && (d['status'] == ReRentStatus.paid || d['status'] == ReRentStatus.declared),
    ),
  );
  switch (result?['status']) {
    case ReRentStatus.paid:
      ShowToastDialog.showToast("Your rent is paid: your agency or landlord received it.".tr);
    case ReRentStatus.declared:
      ShowToastDialog.showToast("Your declaration was sent: your agency or landlord will confirm it.".tr);
  }
}

/// A rent push (RE5 3.5: `re_rent_reminder`, `re_rent_late`) opens the rent
/// while it is still to pay, else its lease.
Future<void> openRentFromPush({required String rentId, required String leaseId}) async {
  ReLeaseRent? rent;
  try {
    rent = await ReRentalsService.readRent(rentId);
  } catch (e) {
    debugPrint('real estate: rent of the push not read (${e.runtimeType})');
  }
  if (ReLeaseRules.pushOpensRent(rent)) {
    await Get.to(() => RentalRentScreen(rentId: rent!.id, initial: rent), preventDuplicates: false);
    return;
  }
  final String lease = (rent?.leaseId ?? '').isNotEmpty ? rent!.leaseId : leaseId;
  await Get.to(() => lease.isEmpty ? const MyRentalsScreen() : RentalLeaseScreen(leaseId: lease), preventDuplicates: false);
}

/// Spideli Real Estate, RE5 (APP-SPEC-RE5-LEASES-RENT section 3.1): the
/// tenant's leases, the ones waiting for their answer first: the property,
/// what is paid each month and on which day, the late rents, and what to do
/// next (review the lease, pay the rent, or view it).
///
/// Archetype **A - list**.
class MyRentalsScreen extends StatefulWidget {
  const MyRentalsScreen({super.key});

  @override
  State<MyRentalsScreen> createState() => _MyRentalsScreenState();
}

class _MyRentalsScreenState extends State<MyRentalsScreen> {
  late Stream<List<ReLease>> _leases = ReRentalsService.myLeases();
  late Stream<List<ReLeaseRent>> _rents = ReRentalsService.myRents();

  void _reload() => setState(() {
        _leases = ReRentalsService.myLeases();
        _rents = ReRentalsService.myRents();
      });

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "My rentals".tr,
      body: StreamBuilder<List<ReLeaseRent>>(
        stream: _rents,
        builder: (context, rentsSnap) => StreamBuilder<List<ReLease>>(
          stream: _leases,
          builder: (context, snap) {
            if (snap.hasError || rentsSnap.hasError) return DsErrorState(message: "Could not load your rentals. Check your connection and try again.".tr, onRetry: _reload);
            if (!snap.hasData || !rentsSnap.hasData) return const DsSkeletonList(itemCount: 3);
            final List<ReLease> leases = snap.data!;
            if (leases.isEmpty) {
              return DsEmptyState(
                icon: Icons.key_outlined,
                title: "No rental yet".tr,
                message: "When an agency or a landlord writes your lease, it shows here: you accept it, then pay each month's rent.".tr,
              );
            }
            final List<ReLeaseRent> rents = rentsSnap.data!;
            return ListView(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
              children: [
                for (final ReLease l in leases) _LeaseCard(key: ValueKey(l.id), lease: l, rents: rents.where((r) => r.leaseId == l.id).toList()),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LeaseCard extends StatelessWidget {
  final ReLease lease;
  final List<ReLeaseRent> rents;

  const _LeaseCard({super.key, required this.lease, required this.rents});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReLease l = lease;
    final int late = ReLeaseRules.lateCount(rents);
    final ReLeaseRent? toPay = l.status == ReLeaseStatus.active ? ReLeaseRules.rentToPay(rents) : null;
    void open() => Get.to(() => RentalLeaseScreen(leaseId: l.id, initial: l), preventDuplicates: false);
    final Widget action = l.status == ReLeaseStatus.pending
        ? DsButton.primary(key: Key('re_rental_review_${l.id}'), label: "Review the lease".tr, icon: Icons.rate_review_outlined, size: DsButtonSize.sm, onPressed: open)
        : toPay != null
            ? DsButton.primary(
                key: Key('re_rental_pay_${l.id}'),
                label: "Pay the rent".tr,
                icon: Icons.payments_outlined,
                size: DsButtonSize.sm,
                onPressed: () => Get.to(() => RentalRentScreen(rentId: toPay.id, initial: toPay, lease: l), preventDuplicates: false),
              )
            : DsButton.secondary(key: Key('re_rental_view_${l.id}'), label: "View".tr, size: DsButtonSize.sm, onPressed: open);
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: open,
      semanticLabel: l.propertyTitle,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(l.propertyTitle.isEmpty ? "Your rental".tr : reIso(l.propertyTitle), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm)),
          const DsGap(DsSpace.sm),
          ReStateBadge(reLeaseBadge(l.status)),
        ]),
        const DsGap(DsSpace.xxs),
        Text(reMonthlyLine(l), style: t.bodySm.copyWith(color: c.brandStrong, fontWeight: FontWeight.w600)),
        if (late > 0) ...[
          const DsGap(DsSpace.xs),
          Align(alignment: AlignmentDirectional.centerStart, child: DsBadge(key: Key('re_rental_late_${l.id}'), label: '@n late rent(s)'.trParams({'n': '$late'}), tone: DsTone.danger, icon: Icons.warning_amber_rounded, small: true)),
        ],
        const DsGap(DsSpace.sm),
        Align(alignment: AlignmentDirectional.centerEnd, child: action),
      ]),
    );
  }
}

/// One of the tenant's leases (RE5 3.2): its terms; while it waits for them,
/// accept or refuse it (on the website's page); then each month's rent, the
/// newest first, with Pay on a rent to pay; and the repairs and complaints
/// reported on it (RE5b 3.1).
///
/// Archetype **B - detail**.
class RentalLeaseScreen extends StatefulWidget {
  final String leaseId;
  final ReLease? initial;

  const RentalLeaseScreen({super.key, required this.leaseId, this.initial});

  @override
  State<RentalLeaseScreen> createState() => _RentalLeaseScreenState();
}

class _RentalLeaseScreenState extends State<RentalLeaseScreen> {
  late Stream<ReLease?> _lease = ReRentalsService.lease(widget.leaseId);
  late Stream<List<ReLeaseRent>> _rents = ReRentalsService.myRents();
  late Stream<List<ReTicket>> _tickets = ReRentalsService.myTickets();

  void _reload() => setState(() {
        _lease = ReRentalsService.lease(widget.leaseId);
        _rents = ReRentalsService.myRents();
        _tickets = ReRentalsService.myTickets();
      });

  Future<void> _refuse(ReLease l) async {
    final bool ok = await DsDialog.confirm(
      title: "Refuse the lease?".tr,
      message: "The agency or the landlord is told that you refuse these terms.".tr,
      confirmLabel: "Refuse".tr,
      cancelLabel: "Back".tr,
      destructive: true,
      icon: Icons.cancel_outlined,
    );
    if (ok) await openLeaseAnswerPage(l, action: 'refuse');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<ReLease?>(
      stream: _lease,
      initialData: widget.initial,
      builder: (context, snap) {
        final ReLease? l = snap.data;
        if (l == null) {
          return DsScaffold(
            title: "Your lease".tr,
            body: snap.hasError
                ? DsErrorState(message: "Could not load your lease. Check your connection and try again.".tr, onRetry: _reload)
                : (snap.connectionState == ConnectionState.waiting ? const DsSkeletonList(itemCount: 3) : DsEmptyState(icon: Icons.key_off_outlined, title: "This lease is no longer available.".tr)),
          );
        }
        String money(num v) => reMoney(v, regionId: l.regionId, currency: l.currency);
        final bool waiting = ReLeaseRules.awaitsTenant(l, ReRentalsService.uid);
        final String ended = l.endedAt == null ? "Lease ended".tr : "Lease ended on @date".trParams({'date': reDay(l.endedAt!)});
        return DsScaffold(
          title: l.propertyTitle.isEmpty ? "Your lease".tr : reIso(l.propertyTitle),
          bottomBar: waiting
              ? DsStickyBar(
                  child: Row(children: [
                    Expanded(child: DsButton.secondary(key: const Key('re_lease_refuse'), label: "Refuse".tr, icon: Icons.close_rounded, onPressed: () => _refuse(l))),
                    const DsGap(DsSpace.sm),
                    Expanded(
                      flex: 2,
                      child: DsButton.primary(key: const Key('re_lease_accept'), label: "Accept the lease".tr, icon: Icons.check_rounded, onPressed: () => openLeaseAnswerPage(l, action: 'accept')),
                    ),
                  ]),
                )
              : null,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              Align(alignment: AlignmentDirectional.centerStart, child: ReStateBadge(reLeaseBadge(l.status))),
              if (waiting) ...[
                const DsGap(DsSpace.sm),
                DsInlineAlert(key: const Key('re_lease_waiting'), tone: DsTone.warning, message: "If these terms are right, accept the lease.".tr),
              ],
              // When and why it ended (RE5 2.1: endedAt, endReason).
              if (l.status == ReLeaseStatus.ended && (l.endReason.isNotEmpty || l.endedAt != null)) ...[
                const DsGap(DsSpace.sm),
                DsInlineAlert(key: const Key('re_lease_ended'), tone: DsTone.neutral, title: l.endReason.isEmpty ? null : ended, message: l.endReason.isEmpty ? ended : reIso(l.endReason)),
              ],
              DsSectionHeader(title: "The terms".tr, icon: Icons.description_outlined),
              DsCard.outlined(
                padding: const EdgeInsets.all(DsSpace.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ReTermRow("Rent".tr, money(l.rent)),
                  ReTermRow("Charges".tr, money(l.charges)),
                  ReTermRow("To pay each month".tr, money(l.monthly), strong: true),
                  ReTermRow("Due day".tr, '${l.dueDay}'),
                  ReTermRow("re_lease_deposit".tr, money(l.deposit)),
                  if (l.deposit > 0) Text("Paid directly to the agency or the landlord, not through Spideli.".tr, style: t.caption.copyWith(color: c.textSecondary)),
                  if (l.startDate != null) ReTermRow("re_lease_start".tr, reDay(l.startDate!)),
                  ReTermRow("End".tr, l.endDate == null ? "No end date".tr : reDay(l.endDate!)),
                ]),
              ),
              if (l.documentUrl.isNotEmpty) ...[
                const DsGap(DsSpace.sm),
                DsButton.secondary(key: const Key('re_lease_document'), label: "The signed lease".tr, icon: Icons.picture_as_pdf_outlined, expand: true, onPressed: () => openReLink(l.documentUrl)),
              ],
              if (l.status != ReLeaseStatus.pending) ...[
                DsSectionHeader(title: "Rents".tr, icon: Icons.calendar_month_outlined),
                StreamBuilder<List<ReLeaseRent>>(
                  stream: _rents,
                  builder: (context, r) {
                    if (r.hasError) return Text("Could not load the rents.".tr, style: t.bodySm.copyWith(color: c.danger));
                    if (!r.hasData) return const DsSkeletonList(itemCount: 2);
                    final List<ReLeaseRent> rents = r.data!.where((x) => x.leaseId == l.id).toList();
                    if (rents.isEmpty) return Text("No rent yet: each month's rent shows here once it is due.".tr, style: t.bodySm.copyWith(color: c.textSecondary));
                    return Column(children: [for (final ReLeaseRent x in rents) RentTile(key: ValueKey(x.id), rent: x, lease: l)]);
                  },
                ),
                DsSectionHeader(
                  title: "Repairs and complaints".tr,
                  icon: Icons.handyman_outlined,
                  actionLabel: ReTicketRules.canReport(l, ReRentalsService.uid) ? "Report a problem".tr : null,
                  onAction: ReTicketRules.canReport(l, ReRentalsService.uid) ? () => Get.to(() => ReportProblemScreen(lease: l)) : null,
                ),
                StreamBuilder<List<ReTicket>>(
                  stream: _tickets,
                  builder: (context, x) {
                    if (x.hasError) return Text("Could not load your reports.".tr, style: t.bodySm.copyWith(color: c.danger));
                    final List<ReTicket> mine = (x.data ?? const <ReTicket>[]).where((k) => k.leaseId == l.id).toList();
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (mine.isEmpty)
                        Text(
                          ReTicketRules.canReport(l, ReRentalsService.uid) ? "Something to repair, or a complaint? Report it: your agency or landlord answers here.".tr : "No report on this lease.".tr,
                          style: t.bodySm.copyWith(color: c.textSecondary),
                        )
                      else
                        for (final ReTicket k in mine) ReTicketTile(key: ValueKey(k.id), ticket: k),
                      if (ReTicketRules.canReport(l, ReRentalsService.uid)) ...[
                        const DsGap(DsSpace.sm),
                        DsButton.tonal(key: const Key('re_lease_report'), label: "Report a problem".tr, icon: Icons.add_comment_outlined, expand: true, onPressed: () => Get.to(() => ReportProblemScreen(lease: l))),
                      ],
                    ]);
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// A rent of the lease (RE5 3.2): the month, its due day, the amount, the
/// state, the agency's or the landlord's reason when a declaration was
/// rejected, and Pay while it is to pay.
class RentTile extends StatelessWidget {
  final ReLeaseRent rent;
  final ReLease lease;

  const RentTile({super.key, required this.rent, required this.lease});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReLeaseRent r = rent;
    final DateTime? due = ReLeaseRules.dueOn(r.period, lease.dueDay);
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: r.toPay ? () => Get.to(() => RentalRentScreen(rentId: r.id, initial: r, lease: lease), preventDuplicates: false) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(reMonthLabel(r.period), style: t.bodyStrong)),
          Text(reMoney(r.amount, regionId: r.regionId, currency: r.currency), style: t.bodyStrong.tabular),
        ]),
        if (due != null) Text('Due on @date'.trParams({'date': reDay(due)}), style: t.caption.copyWith(color: c.textSecondary)),
        const DsGap(DsSpace.xxs),
        Row(children: [
          Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: ReStateBadge(reRentBadge(r)))),
          if (r.toPay) DsButton.primary(key: Key('re_rent_pay_${r.id}'), label: "Pay".tr, size: DsButtonSize.sm, onPressed: () => Get.to(() => RentalRentScreen(rentId: r.id, initial: r, lease: lease), preventDuplicates: false)),
        ]),
        if (r.status == ReRentStatus.declared) Text("Your agency or landlord will confirm it.".tr, style: t.caption.copyWith(color: c.textSecondary)),
        if (r.rejectReason.isNotEmpty && !r.isPaid) ReLabelled("Declaration rejected".tr, reIso(r.rejectReason)),
      ]),
    );
  }
}

/// A rent to pay (RE5 3.3): the amount, its due day, late or not, the reason
/// a declaration was rejected; pay it with Spideli (the agency or the
/// landlord receives it at once in their wallet) or say it was paid another
/// way, both on the website's page.
///
/// Archetype **B - detail**.
class RentalRentScreen extends StatefulWidget {
  final String rentId;
  final ReLeaseRent? initial;

  /// Its lease (its due day); read when not given.
  final ReLease? lease;

  const RentalRentScreen({super.key, required this.rentId, this.initial, this.lease});

  @override
  State<RentalRentScreen> createState() => _RentalRentScreenState();
}

class _RentalRentScreenState extends State<RentalRentScreen> {
  late final Stream<ReLeaseRent?> _rent = ReRentalsService.rent(widget.rentId);
  late final Stream<ReLease?> _lease = widget.lease != null ? Stream.value(widget.lease) : ReRentalsService.lease(widget.initial?.leaseId ?? '');

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<ReLease?>(
      stream: _lease,
      initialData: widget.lease,
      builder: (context, leaseSnap) => StreamBuilder<ReLeaseRent?>(
        stream: _rent,
        initialData: widget.initial,
        builder: (context, snap) {
          final ReLeaseRent? r = snap.data;
          if (r == null) {
            return DsScaffold(
              title: "Pay the rent".tr,
              body: snap.connectionState == ConnectionState.waiting ? const DsSkeletonList(itemCount: 2) : DsEmptyState(icon: Icons.receipt_long_outlined, title: "This rent is no longer available.".tr),
            );
          }
          final ReLease? l = leaseSnap.data;
          final DateTime? due = l == null ? null : ReLeaseRules.dueOn(r.period, l.dueDay);
          return DsScaffold(
            title: reMonthLabel(r.period),
            bottomBar: r.toPay
                ? DsStickyBar(
                    child: DsButton.primary(key: const Key('re_rent_pay_spideli'), label: "Pay with Spideli".tr, icon: Icons.account_balance_wallet_outlined, expand: true, onPressed: () => openRentPage(r, action: 'pay')),
                  )
                : null,
            body: ListView(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
              children: [
                if (r.propertyTitle.isNotEmpty) Text(reIso(r.propertyTitle), style: t.bodySm.copyWith(color: c.textSecondary)),
                const DsGap(DsSpace.xs),
                Text(reMoney(r.amount, regionId: r.regionId, currency: r.currency), key: const Key('re_rent_amount'), style: t.headline.tabular),
                if (due != null) Text('Due on @date'.trParams({'date': reDay(due)}), style: t.bodySm),
                const DsGap(DsSpace.sm),
                Align(alignment: AlignmentDirectional.centerStart, child: ReStateBadge(reRentBadge(r))),
                if (r.status == ReRentStatus.late) ...[
                  const DsGap(DsSpace.sm),
                  DsInlineAlert(tone: DsTone.danger, message: "This rent is late: pay it as soon as you can.".tr),
                ],
                if (r.rejectReason.isNotEmpty && !r.isPaid) ...[
                  const DsGap(DsSpace.sm),
                  DsInlineAlert(tone: DsTone.warning, title: "Your declaration was rejected".tr, message: reIso(r.rejectReason)),
                ],
                if (r.status == ReRentStatus.declared) ...[
                  const DsGap(DsSpace.sm),
                  DsInlineAlert(tone: DsTone.info, message: "You said it was paid another way: your agency or landlord will confirm it.".tr),
                ],
                if (r.toPay) ...[
                  const DsGap(DsSpace.lg),
                  DsInlineAlert(tone: DsTone.info, title: "Pay with Spideli".tr, message: "Your agency or landlord receives it at once in their Spideli wallet.".tr),
                  DsSectionHeader(title: "Already paid another way?".tr, icon: Icons.receipt_outlined),
                  Text("Say how and when you paid, with a photo or a PDF of the proof: your agency or landlord confirms it.".tr, style: t.bodySm.copyWith(color: c.textSecondary)),
                  const DsGap(DsSpace.sm),
                  DsButton.secondary(key: const Key('re_rent_declare'), label: "I already paid it".tr, icon: Icons.fact_check_outlined, expand: true, onPressed: () => openRentPage(r, action: 'declare')),
                ],
                // F65: a paid rent is a receipt: Spideli's signature at its end.
                if (r.isPaid) const ReceiptSignatureBlock(),
              ],
            ),
          );
        },
      ),
    );
  }
}
