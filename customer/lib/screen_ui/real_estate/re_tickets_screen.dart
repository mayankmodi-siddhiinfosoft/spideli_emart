import 'dart:io';

import 'package:customer/models/real_estate_records.dart';
import 'package:customer/screen_ui/carpool/carpool_vehicle_screen.dart';
import 'package:customer/screen_ui/real_estate/re_records_widgets.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/re_rentals_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// A report in the lease's list (RE5b 3.1): the subject, its state, repair
/// or complaint, urgent, the day and how many messages.
class ReTicketTile extends StatelessWidget {
  final ReTicket ticket;

  const ReTicketTile({super.key, required this.ticket});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReTicket x = ticket;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: () => Get.to(() => RentalTicketScreen(ticketId: x.id, initial: x), preventDuplicates: false),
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
          Text([if (x.createdAt != null) reDay(x.createdAt!), '@n message(s)'.trParams({'n': '${x.messagesRaw.length}'})].join(' · '), style: t.caption.copyWith(color: c.textSecondary)),
        ]),
      ]),
    );
  }
}

/// Photos picked for a report or a reply, with Add and remove.
class _PhotoPicker extends StatelessWidget {
  final List<File> photos;
  final int max;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;

  const _PhotoPicker({required this.photos, required this.max, required this.onAdd, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [
      for (int i = 0; i < photos.length; i++)
        Stack(clipBehavior: Clip.none, children: [
          ClipRRect(borderRadius: BorderRadius.circular(DsRadius.md), child: Image.file(photos[i], width: 72, height: 72, fit: BoxFit.cover)),
          PositionedDirectional(
            top: -6,
            end: -6,
            child: Material(
              color: c.surfaceRaised,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => onRemove(i),
                child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.close_rounded, size: 18, color: c.textPrimary, semanticLabel: "Remove".tr)),
              ),
            ),
          ),
        ]),
      if (photos.length < max)
        InkWell(
          key: const Key('re_photo_add'),
          onTap: onAdd,
          borderRadius: BorderRadius.circular(DsRadius.md),
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(border: Border.all(color: c.border), borderRadius: BorderRadius.circular(DsRadius.md)),
            child: Icon(Icons.add_a_photo_outlined, color: c.textSecondary, semanticLabel: "Add a photo".tr),
          ),
        ),
    ]);
  }
}

/// Spideli Real Estate, RE5b (APP-SPEC-RE5b-REPAIRS section 3.1): report a
/// problem on the tenant's active lease: a repair or a complaint, the
/// subject, what happens, urgent or not, up to 6 photos. The agency or the
/// landlord answers in the report.
///
/// Archetype **C - form**.
class ReportProblemScreen extends StatefulWidget {
  final ReLease lease;

  const ReportProblemScreen({super.key, required this.lease});

  @override
  State<ReportProblemScreen> createState() => _ReportProblemScreenState();
}

class _ReportProblemScreenState extends State<ReportProblemScreen> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _description = TextEditingController();
  final List<File> _photos = [];
  String _kind = ReTicketKind.repair;
  bool _urgent = false;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _addPhoto() async {
    final File? f = await cpPickPhoto("Add a photo".tr);
    if (f != null && mounted) setState(() => _photos.add(f));
  }

  Future<void> _send() async {
    if (_sending) return;
    final ReTicketProblem? problem = ReTicketRules.reportProblem(
      lease: widget.lease,
      uid: ReRentalsService.uid,
      kind: _kind,
      title: _title.text,
      description: _description.text,
      photos: _photos.length,
    );
    if (problem != null) {
      setState(() => _error = problem.message.tr);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final String id = await ReRentalsService.report(lease: widget.lease, kind: _kind, title: _title.text, description: _description.text, urgent: _urgent, photos: List.of(_photos));
      ShowToastDialog.showToast("Your report was sent: your agency or landlord answers here.".tr);
      Get.off(() => RentalTicketScreen(ticketId: id), preventDuplicates: false);
    } on ReTicketException catch (e) {
      if (mounted) setState(() => _error = e.problem.message.tr);
    } catch (e) {
      debugPrint('real estate: report not sent: ${e.runtimeType}');
      if (mounted) setState(() => _error = reWriteError(e, fallback: "Your report could not be sent. Please try again."));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return DsScaffold(
      title: "Report a problem".tr,
      bottomBar: DsStickyBar(
        avoidKeyboard: true,
        child: DsButton.primary(key: const Key('re_report_send'), label: "Send the report".tr, icon: Icons.send_rounded, expand: true, loading: _sending, onPressed: _sending ? null : _send),
      ),
      body: AbsorbPointer(
        absorbing: _sending,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
          children: [
            if (widget.lease.propertyTitle.isNotEmpty) Text(reIso(widget.lease.propertyTitle), style: t.bodySm),
            const DsGap(DsSpace.md),
            DsFieldLabel("What is it?".tr, required: true),
            const DsGap(DsSpace.xs),
            DsSegmentedTabs(
              index: _kind == ReTicketKind.repair ? 0 : 1,
              onChanged: (i) => setState(() {
                _kind = i == 0 ? ReTicketKind.repair : ReTicketKind.complaint;
                _error = null;
              }),
              segments: [DsSegment("re_kind_repair".tr, icon: Icons.handyman_outlined), DsSegment("re_kind_complaint".tr, icon: Icons.feedback_outlined)],
            ),
            const DsGap(DsSpace.md),
            DsTextField(
              key: const Key('re_report_title'),
              controller: _title,
              label: "Subject".tr,
              requiredMark: true,
              maxLength: ReTicketRules.titleMax,
              textCapitalization: TextCapitalization.sentences,
              directionFromText: true,
            ),
            DsTextField(
              key: const Key('re_report_description'),
              controller: _description,
              label: "What happens?".tr,
              requiredMark: true,
              minLines: 3,
              maxLines: 8,
              maxLength: ReTicketRules.descriptionMax,
              textCapitalization: TextCapitalization.sentences,
              directionFromText: true,
            ),
            SwitchListTile(
              key: const Key('re_report_urgent'),
              contentPadding: EdgeInsets.zero,
              value: _urgent,
              onChanged: (v) => setState(() => _urgent = v),
              title: Text("Urgent".tr, style: t.bodyStrong),
              subtitle: Text("A leak, no water or no electricity, a door that does not lock.".tr, style: t.caption),
            ),
            const DsGap(DsSpace.sm),
            DsFieldLabel('Photos (@n at most)'.trParams({'n': '${ReTicketRules.photosMax}'})),
            const DsGap(DsSpace.xs),
            _PhotoPicker(photos: _photos, max: ReTicketRules.photosMax, onAdd: _addPhoto, onRemove: (i) => setState(() => _photos.removeAt(i))),
            if (_error != null) ...[
              const DsGap(DsSpace.md),
              DsInlineAlert(key: const Key('re_report_error'), tone: DsTone.danger, message: _error!),
            ],
          ],
        ),
      ),
    );
  }
}

/// One of the tenant's reports (RE5b 3.2): what happens, its photos and
/// state, the messages (the agency's or the landlord's on one side, the
/// tenant's on the other), a reply (a text and up to 4 photos; a solved
/// report opens again) and "Close the report". A closed report takes no
/// more messages.
///
/// Archetype **B - detail**.
class RentalTicketScreen extends StatefulWidget {
  final String ticketId;
  final ReTicket? initial;

  const RentalTicketScreen({super.key, required this.ticketId, this.initial});

  @override
  State<RentalTicketScreen> createState() => _RentalTicketScreenState();
}

class _RentalTicketScreenState extends State<RentalTicketScreen> {
  late final Stream<ReTicket?> _ticket = ReRentalsService.ticket(widget.ticketId);
  final TextEditingController _text = TextEditingController();
  final List<File> _photos = [];
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _addPhoto() async {
    final File? f = await cpPickPhoto("Add a photo".tr);
    if (f != null && mounted) setState(() => _photos.add(f));
  }

  Future<void> _reply(ReTicket x) async {
    if (_sending) return;
    final ReTicketProblem? problem = ReTicketRules.replyProblem(x, ReRentalsService.uid, text: _text.text, photos: _photos.length);
    if (problem != null) {
      setState(() => _error = problem.message.tr);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ReRentalsService.reply(x, text: _text.text, photos: List.of(_photos));
      if (mounted) {
        setState(() {
          _text.clear();
          _photos.clear();
        });
      }
      FocusManager.instance.primaryFocus?.unfocus();
    } on ReTicketException catch (e) {
      if (mounted) setState(() => _error = e.problem.message.tr);
    } catch (e) {
      debugPrint('real estate: reply not sent: ${e.runtimeType}');
      if (mounted) setState(() => _error = reWriteError(e, fallback: "Your message could not be sent. Please try again."));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _close(ReTicket x) async {
    final bool ok = await DsDialog.confirm(
      title: "Close the report?".tr,
      message: "Close it when the problem is solved: a closed report takes no more messages.".tr,
      confirmLabel: "Close the report".tr,
      cancelLabel: "Back".tr,
      icon: Icons.task_alt_rounded,
    );
    if (!ok) return;
    try {
      await ReRentalsService.close(x);
      ShowToastDialog.showToast("The report is closed.".tr);
    } on ReTicketException catch (e) {
      ShowToastDialog.showToast(e.problem.message.tr);
    } catch (e) {
      debugPrint('real estate: report not closed: ${e.runtimeType}');
      ShowToastDialog.showToast(reWriteError(e, fallback: "The report could not be closed. Please try again."));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<ReTicket?>(
      stream: _ticket,
      initialData: widget.initial,
      builder: (context, snap) {
        final ReTicket? x = snap.data;
        if (x == null) {
          return DsScaffold(
            title: "Report".tr,
            body: snap.connectionState == ConnectionState.waiting ? const DsSkeletonList(itemCount: 3) : DsEmptyState(icon: Icons.report_off_outlined, title: "This report is no longer available.".tr),
          );
        }
        final bool canReply = ReTicketRules.canReply(x, ReRentalsService.uid);
        return DsScaffold(
          title: reIso(x.title),
          actions: [
            if (canReply)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: DsSpace.sm),
                child: DsButton.ghost(key: const Key('re_ticket_close'), label: "Close the report".tr, size: DsButtonSize.sm, onPressed: () => _close(x)),
              ),
          ],
          bottomBar: canReply
              ? DsStickyBar(
                  avoidKeyboard: true,
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (_error != null) ...[DsInlineAlert(key: const Key('re_reply_error'), tone: DsTone.danger, message: _error!), const DsGap(DsSpace.xs)],
                    if (_photos.isNotEmpty) ...[
                      _PhotoPicker(photos: _photos, max: ReTicketRules.replyPhotosMax, onAdd: _addPhoto, onRemove: (i) => setState(() => _photos.removeAt(i))),
                      const DsGap(DsSpace.xs),
                    ],
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      DsIconButton(
                        key: const Key('re_reply_photo'),
                        icon: Icons.add_a_photo_outlined,
                        semanticLabel: "Add a photo".tr,
                        onPressed: _sending || _photos.length >= ReTicketRules.replyPhotosMax ? null : _addPhoto,
                      ),
                      const DsGap(DsSpace.xs),
                      Expanded(
                        child: DsTextField(
                          key: const Key('re_reply_text'),
                          controller: _text,
                          hint: "Write a message".tr,
                          minLines: 1,
                          maxLines: 4,
                          maxLength: ReTicketRules.replyMax,
                          bottomSpacing: 0,
                          textCapitalization: TextCapitalization.sentences,
                          directionFromText: true,
                        ),
                      ),
                      const DsGap(DsSpace.xs),
                      DsIconButton(key: const Key('re_reply_send'), icon: Icons.send_rounded, semanticLabel: "Send".tr, onPressed: _sending ? null : () => _reply(x)),
                    ]),
                  ]),
                )
              : null,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
                ReStateBadge(reTicketBadge(x.status)),
                DsBadge(label: reTicketKindLabel(x.kind), tone: DsTone.neutral, small: true),
                if (x.urgent) DsBadge(label: "Urgent".tr, tone: DsTone.danger, icon: Icons.priority_high_rounded, small: true),
              ]),
              const DsGap(DsSpace.xs),
              Text([reIso(x.propertyTitle), if (x.createdAt != null) reDayTime(x.createdAt!)].where((s) => s.isNotEmpty).join(' · '), style: t.bodySm.copyWith(color: c.textSecondary)),
              const DsGap(DsSpace.md),
              Text(reIso(x.description), style: t.body),
              if (x.photos.isNotEmpty) ...[const DsGap(DsSpace.sm), RePhotoStrip(photos: x.photos)],
              if (x.status == ReTicketStatus.solved) ...[
                const DsGap(DsSpace.md),
                DsInlineAlert(tone: DsTone.success, message: "Marked as solved. Not solved? Write a message: the report opens again.".tr),
              ],
              if (x.isClosed) ...[
                const DsGap(DsSpace.md),
                DsInlineAlert(tone: DsTone.neutral, message: "This report is closed: it takes no more messages.".tr),
              ],
              DsSectionHeader(title: "Messages".tr, icon: Icons.forum_outlined),
              if (x.messages.isEmpty)
                Text("No message yet: your agency or landlord answers here.".tr, style: t.bodySm.copyWith(color: c.textSecondary))
              else
                for (final ReTicketMessage m in x.messages) ReMessageBubble(message: m, mine: m.byTenant),
            ],
          ),
        );
      },
    );
  }
}
