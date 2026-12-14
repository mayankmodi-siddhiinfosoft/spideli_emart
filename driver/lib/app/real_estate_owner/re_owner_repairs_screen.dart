import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate, RE5b (APP-SPEC-RE5b-REPAIRS section 3.3): the
/// repairs an agency paid on the owner's properties, the ones waiting for
/// the owner first (approve: taken from the owner's share of the next rents
/// and paid to the agency; refuse with a note), the others read only; and
/// the tenants' reports on their properties, read only (the agency or the
/// owner answers them in the Store panel).
///
/// Archetype **A - list**. [standalone]: its own screen; else the owner
/// mode's page.
class ReOwnerRepairsScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerRepairsScreen({super.key, this.standalone = false});

  @override
  State<ReOwnerRepairsScreen> createState() => _ReOwnerRepairsScreenState();
}

class _ReOwnerRepairsScreenState extends State<ReOwnerRepairsScreen> {
  late Stream<List<ReRepair>> _repairs = ReOwnerRecordsService.myRepairs();
  late Stream<List<ReTicket>> _reports = ReOwnerRecordsService.reportsOnMyProperties();
  final Map<String, Future<ReAgency?>> _agencies = {};
  int _tab = 0;

  Future<ReAgency?> _agency(String id) => _agencies.putIfAbsent(id, () => ReOwnerRecordsService.agency(id));

  void _reload() => setState(() {
        _repairs = ReOwnerRecordsService.myRepairs();
        _reports = ReOwnerRecordsService.reportsOnMyProperties();
        _agencies.clear();
      });

  Future<void> _answer(ReRepair r, {required bool approve}) async {
    final bool? done = await DsBottomSheet.show<bool>(
      title: approve ? "Approve the repair".tr : "Refuse the repair".tr,
      subtitle: [reIso(r.title), reIso(r.propertyTitle)].where((x) => x.isNotEmpty).join(' · '),
      child: _RepairAnswerSheet(repair: r, approve: approve),
    );
    if (done == true) ShowToastDialog.showToast(approve ? "Repair approved.".tr : "Repair refused.".tr);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body = StreamBuilder<List<ReTicket>>(
      stream: _reports,
      builder: (context, reportsSnap) {
        return StreamBuilder<List<ReRepair>>(
          stream: _repairs,
          builder: (context, snap) {
            if (snap.hasError || reportsSnap.hasError) return DsErrorState(message: "Could not load the repairs. Check your connection and try again.".tr, onRetry: _reload);
            if (!snap.hasData || !reportsSnap.hasData) return const DsSkeletonList(itemCount: 3);
            final List<ReRepair> repairs = snap.data!;
            final List<ReTicket> reports = reportsSnap.data!;
            final int waiting = repairs.where((r) => r.waitingForOwner).length;
            final int open = reports.where((r) => !r.isClosed && r.status != ReTicketStatus.solved).length;
            final String me = ReOwnerRecordsService.uid;
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.sm),
                child: DsSegmentedTabs(
                  index: _tab,
                  onChanged: (i) => setState(() => _tab = i),
                  segments: [DsSegment("Repairs".tr, count: waiting), DsSegment("Tenants' reports".tr, count: open)],
                ),
              ),
              Expanded(
                child: _tab == 0
                    ? (repairs.isEmpty
                        ? DsEmptyState(icon: Icons.handyman_outlined, title: "No repair yet".tr, message: "The repairs the agency records on your properties show here.".tr)
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.xxxl),
                            children: [
                              if (waiting > 0) ...[
                                DsInlineAlert(tone: DsTone.info, message: "If you approve it, it is taken from your share of the next rents and paid to the agency.".tr),
                                const DsGap(DsSpace.md),
                              ],
                              for (final ReRepair r in repairs)
                                ReRepairCard(
                                  key: ValueKey(r.id),
                                  repair: r,
                                  agency: _agency(r.agencyId),
                                  onApprove: ReRepairRules.canAnswer(r, me) ? () => _answer(r, approve: true) : null,
                                  onRefuse: ReRepairRules.canAnswer(r, me) ? () => _answer(r, approve: false) : null,
                                ),
                            ],
                          ))
                    : (reports.isEmpty
                        ? DsEmptyState(icon: Icons.report_outlined, title: "No report yet".tr, message: "The problems your tenants report show here.".tr)
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.xxxl),
                            children: [
                              for (final ReTicket x in reports)
                                ReTicketCard(key: ValueKey(x.id), ticket: x, onTap: () => Get.to(() => ReOwnerTicketScreen(ticketId: x.id, initial: x), preventDuplicates: false)),
                            ],
                          )),
              ),
            ]);
          },
        );
      },
    );
    if (widget.standalone) return DsScaffold(title: "Repairs and reports".tr, body: body);
    return body;
  }
}

/// A repair (RE5b 3.3): the property, what was done, the cost, the day, who
/// paid, the agency, the invoice, and the state (what is still to take from
/// the rents, the owner's note).
class ReRepairCard extends StatelessWidget {
  final ReRepair repair;
  final Future<ReAgency?> agency;
  final VoidCallback? onApprove;
  final VoidCallback? onRefuse;

  const ReRepairCard({super.key, required this.repair, required this.agency, this.onApprove, this.onRefuse});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReRepair r = repair;
    String money(num v) => reRecordMoney(v, regionId: r.regionId, currency: r.currency);
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      borderColor: r.waitingForOwner ? c.warning : null,
      semanticLabel: r.title,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(reIso(r.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
              if (r.propertyTitle.isNotEmpty) Text(reIso(r.propertyTitle), style: t.bodySm.copyWith(color: c.textSecondary)),
            ]),
          ),
          const DsGap(DsSpace.sm),
          ReStateBadge(reRepairBadge(r.status)),
        ]),
        const DsGap(DsSpace.xs),
        Text(money(r.cost), style: t.bodyStrong.copyWith(color: c.brandStrong).tabular),
        if (r.description.isNotEmpty) Text(reIso(r.description), style: t.bodySm),
        if (r.doneOn.isNotEmpty) ReLabelled("Done on".tr, reDayText(r.doneOn)),
        if (r.paidBy.isNotEmpty) Text(rePaidByLabel(r.paidBy), style: t.bodySm.copyWith(color: c.textSecondary)),
        if (r.agencyId.isNotEmpty)
          FutureBuilder<ReAgency?>(
            future: agency,
            builder: (context, a) => a.data == null ? const SizedBox.shrink() : ReLabelled("Agency".tr, a.data!.name),
          ),
        if (r.status == ReRepairStatus.approved && r.remaining != null) ReLabelled("Still to take from the rents".tr, money(r.remaining!), strong: true),
        if (r.settledAt != null) ReLabelled("Repaid on".tr, reOwnerDay(r.settledAt!)),
        if (r.deductions.isNotEmpty) ...[
          const DsGap(DsSpace.xs),
          Text("Taken from the rents".tr, style: t.caption.copyWith(color: c.textSecondary, fontWeight: FontWeight.w600)),
          for (final ReRepairDeduction d in r.deductions) Text('${reMonthLabel(d.period)} · ${money(d.amount)} · ${reViaLabel(d.via)}', style: t.caption),
        ],
        if (r.ownerAnswerNote.isNotEmpty) ReLabelled("Your note".tr, reIso(r.ownerAnswerNote)),
        if (r.invoiceUrl.isNotEmpty)
          Align(alignment: AlignmentDirectional.centerStart, child: DsButton.ghost(label: "The invoice".tr, icon: Icons.receipt_long_outlined, size: DsButtonSize.sm, onPressed: () => openReDocument(r.invoiceUrl))),
        if (onApprove != null || onRefuse != null) ...[
          const DsGap(DsSpace.sm),
          Row(children: [
            if (onRefuse != null) Expanded(child: DsButton.secondary(key: Key('re_repair_refuse_${r.id}'), label: "Refuse".tr, icon: Icons.close_rounded, size: DsButtonSize.sm, onPressed: onRefuse)),
            if (onRefuse != null && onApprove != null) const DsGap(DsSpace.sm),
            if (onApprove != null) Expanded(child: DsButton.success(key: Key('re_repair_approve_${r.id}'), label: "Approve".tr, icon: Icons.check_rounded, size: DsButtonSize.sm, onPressed: onApprove)),
          ]),
        ],
      ]),
    );
  }
}

/// Approve (an optional note) or refuse (a note) a repair waiting for the
/// owner. Pops true once answered.
class _RepairAnswerSheet extends StatefulWidget {
  final ReRepair repair;
  final bool approve;

  const _RepairAnswerSheet({required this.repair, required this.approve});

  @override
  State<_RepairAnswerSheet> createState() => _RepairAnswerSheetState();
}

class _RepairAnswerSheetState extends State<_RepairAnswerSheet> {
  final TextEditingController _note = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    final ReRepairProblem? problem = ReRepairRules.answerProblem(widget.repair, ReOwnerRecordsService.uid, approve: widget.approve, note: _note.text);
    if (problem != null) {
      setState(() => _error = problem.message.tr);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ReOwnerRecordsService.answerRepair(widget.repair, approve: widget.approve, note: _note.text);
      Get.back(result: true);
    } catch (e) {
      debugPrint('real estate: repair not answered: ${e.runtimeType}');
      if (mounted) setState(() => _error = reActionError(e, fallback: "Your answer could not be sent. Please try again."));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ReRepair r = widget.repair;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsInlineAlert(
          tone: widget.approve ? DsTone.info : DsTone.warning,
          message: widget.approve
              ? 'If you approve it, @amount is taken from your share of the next rents and paid to the agency.'.trParams({'amount': reRecordMoney(r.cost, regionId: r.regionId, currency: r.currency)})
              : "The agency sees your note.".tr,
        ),
        const DsGap(DsSpace.md),
        DsTextField(
          key: const Key('re_repair_note'),
          controller: _note,
          label: widget.approve ? "Note (optional)".tr : "Why you refuse it".tr,
          requiredMark: !widget.approve,
          minLines: 2,
          maxLines: 4,
          maxLength: ReRepairRules.noteMax,
          textCapitalization: TextCapitalization.sentences,
          directionFromText: true,
        ),
        if (_error != null) ...[
          const DsGap(DsSpace.sm),
          DsInlineAlert(key: const Key('re_repair_error'), tone: DsTone.danger, message: _error!),
        ],
        const DsGap(DsSpace.md),
        widget.approve
            ? DsButton.success(key: const Key('re_repair_send'), label: "Approve".tr, icon: Icons.check_rounded, expand: true, loading: _sending, onPressed: _sending ? null : _send)
            : DsButton.danger(key: const Key('re_repair_send'), label: "Refuse".tr, icon: Icons.close_rounded, expand: true, loading: _sending, onPressed: _sending ? null : _send),
      ],
    );
  }
}

/// A tenant's report in a list: the subject, the kind, urgent, the state,
/// the property, the day and the messages.
class ReTicketCard extends StatelessWidget {
  final ReTicket ticket;
  final VoidCallback onTap;

  const ReTicketCard({super.key, required this.ticket, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReTicket x = ticket;
    final int n = x.messagesRaw.length;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: onTap,
      semanticLabel: x.title,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(reIso(x.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong)),
          const DsGap(DsSpace.sm),
          ReStateBadge(reTicketBadge(x.status)),
        ]),
        const DsGap(DsSpace.xxs),
        Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DsBadge(label: reTicketKindLabel(x.kind), tone: DsTone.neutral, small: true),
          if (x.urgent) DsBadge(label: "Urgent".tr, tone: DsTone.danger, icon: Icons.priority_high_rounded, small: true),
          Text(
            [reIso(x.propertyTitle), if (x.createdAt != null) reOwnerDay(x.createdAt!), '@n message(s)'.trParams({'n': '$n'})].where((s) => s.isNotEmpty).join(' · '),
            style: t.caption.copyWith(color: c.textSecondary),
          ),
        ]),
      ]),
    );
  }
}

/// A tenant's report on one of the owner's properties, read only: the
/// description, the photos and the messages (the tenant's on one side, the
/// agency's or the owner's on the other).
///
/// Archetype **B - detail**.
class ReOwnerTicketScreen extends StatefulWidget {
  final String ticketId;
  final ReTicket? initial;

  const ReOwnerTicketScreen({super.key, required this.ticketId, this.initial});

  @override
  State<ReOwnerTicketScreen> createState() => _ReOwnerTicketScreenState();
}

class _ReOwnerTicketScreenState extends State<ReOwnerTicketScreen> {
  late final Stream<List<ReTicket>> _reports = ReOwnerRecordsService.reportsOnMyProperties();

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<List<ReTicket>>(
      stream: _reports,
      builder: (context, snap) {
        final ReTicket? x = snap.data?.firstWhereOrNull((r) => r.id == widget.ticketId) ?? widget.initial;
        if (x == null) return DsScaffold(title: "Report".tr, body: const DsSkeletonList(itemCount: 3));
        return DsScaffold(
          title: reIso(x.title),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
                ReStateBadge(reTicketBadge(x.status)),
                DsBadge(label: reTicketKindLabel(x.kind), tone: DsTone.neutral, small: true),
                if (x.urgent) DsBadge(label: "Urgent".tr, tone: DsTone.danger, icon: Icons.priority_high_rounded, small: true),
              ]),
              const DsGap(DsSpace.sm),
              Text([reIso(x.propertyTitle), reIso(x.tenantName), if (x.createdAt != null) reOwnerDayTime(x.createdAt!)].where((s) => s.isNotEmpty).join(' · '), style: t.bodySm.copyWith(color: c.textSecondary)),
              const DsGap(DsSpace.md),
              Text(reIso(x.description), style: t.body),
              if (x.photos.isNotEmpty) ...[const DsGap(DsSpace.sm), RePhotoStrip(photos: x.photos)],
              const DsGap(DsSpace.md),
              DsInlineAlert(tone: DsTone.info, message: "You or the agency answer the tenant in the Store panel.".tr),
              DsSectionHeader(title: "Messages".tr, icon: Icons.forum_outlined),
              if (x.messages.isEmpty)
                Text("No message yet.".tr, style: t.bodySm.copyWith(color: c.textSecondary))
              else
                for (final ReTicketMessage m in x.messages) ReMessageBubble(message: m, mine: !m.byTenant),
            ],
          ),
        );
      },
    );
  }
}

/// A row of photo thumbnails; a tap opens the photo.
class RePhotoStrip extends StatelessWidget {
  final List<String> photos;

  const RePhotoStrip({super.key, required this.photos});

  @override
  Widget build(BuildContext context) => Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [
        for (final String url in photos)
          GestureDetector(onTap: () => openReDocument(url), child: DsImage(url: url, width: 72, height: 72, radius: DsRadius.md, errorIcon: Icons.image_not_supported_outlined)),
      ]);
}

/// A message of a report's thread: the tenant's on one side, the agency's,
/// the owner's or the admin's on the other ([mine]).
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
      'tenant' => m.name.isEmpty ? "The tenant".tr : m.name,
      'agency' => m.name.isEmpty ? "The agency".tr : m.name,
      'owner' => m.name.isEmpty ? "You".tr : m.name,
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
            Text([who, if (m.at != null) reOwnerDayTime(m.at!)].join(' · '), style: t.caption.copyWith(color: c.textSecondary, fontWeight: FontWeight.w600)),
            if (m.text.isNotEmpty) ...[const DsGap(DsSpace.xxs), Text(reIso(m.text), style: t.body)],
            if (m.photos.isNotEmpty) ...[const DsGap(DsSpace.xs), RePhotoStrip(photos: m.photos)],
          ]),
        ),
      ),
    );
  }
}
