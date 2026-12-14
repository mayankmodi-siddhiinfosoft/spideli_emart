import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 5.5): the
/// requests the owner answers (`ownerId == uid` and no agency). For each: the
/// kind, the property, the date, the client's first name and initial and
/// phone (a Call button; hidden once the client cancelled), the message, the
/// preferred dates and the offered price. Answer with the flow of spec 2.8.
///
/// Archetype **A - list**. [standalone]: its own screen (from the company
/// owner's drawer, or a push); else the owner mode's page.
class ReOwnerRequestsScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerRequestsScreen({super.key, this.standalone = false});

  @override
  State<ReOwnerRequestsScreen> createState() => _ReOwnerRequestsScreenState();
}

class _ReOwnerRequestsScreenState extends State<ReOwnerRequestsScreen> {
  late Stream<List<ReRequest>> _requests = RealEstateOwnerService.requestsToAnswer();
  late Stream<List<ReProperty>> _properties = RealEstateOwnerService.myProperties();
  final Map<String, Future<ReClientContact?>> _clients = {};
  int _filter = 0;

  static const List<Set<String>> _filters = [
    {ReRequestStatus.newRequest},
    {ReRequestStatus.inProgress, ReRequestStatus.visitPlanned},
    ReRequestStatus.finals,
  ];

  Future<ReClientContact?> _client(String id) => _clients.putIfAbsent(id, () => RealEstateOwnerService.client(id));

  void _reload() => setState(() {
        _clients.clear();
        _requests = RealEstateOwnerService.requestsToAnswer();
        _properties = RealEstateOwnerService.myProperties();
      });

  Future<void> _answer(ReRequest r, String propertyTitle) async {
    final bool? sent = await DsBottomSheet.show<bool>(
      title: "Answer the request".tr,
      subtitle: [reOwnerKindLabel(r.kind), reIso(propertyTitle)].where((x) => x.isNotEmpty).join(' · '),
      child: _AnswerSheet(request: r, propertyTitle: propertyTitle),
    );
    if (sent == true) ShowToastDialog.showToast("Your answer was sent to the client.".tr);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body = StreamBuilder<List<ReProperty>>(
      stream: _properties,
      builder: (context, propertiesSnap) {
        final Map<String, ReProperty> properties = {for (final p in propertiesSnap.data ?? const <ReProperty>[]) p.id: p};
        return StreamBuilder<List<ReRequest>>(
          stream: _requests,
          builder: (context, snap) {
            if (snap.hasError) return DsErrorState(message: "Could not load the requests. Check your connection and try again.".tr, onRetry: _reload);
            if (!snap.hasData) return const DsSkeletonList(itemCount: 4);
            final List<ReRequest> all = snap.data!;
            final List<ReRequest> shown = all.where((r) => _filters[_filter].contains(r.status)).toList();
            int n(int i) => all.where((r) => _filters[i].contains(r.status)).length;
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.sm),
                child: DsSegmentedTabs(
                  index: _filter,
                  onChanged: (i) => setState(() => _filter = i),
                  segments: [DsSegment("re_tab_new".tr, count: n(0)), DsSegment("In progress".tr, count: n(1)), DsSegment("Closed".tr, count: n(2))],
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? DsEmptyState(
                        icon: Icons.assignment_outlined,
                        title: _filter == 0 ? "No new request".tr : "No request here".tr,
                        message: all.isEmpty ? "Clients' visit, rent and purchase requests on your properties show here.".tr : null,
                      )
                    : RefreshIndicator(
                        onRefresh: () async => _reload(),
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.xxxl),
                          itemCount: shown.length,
                          itemBuilder: (context, i) {
                            final ReRequest r = shown[i];
                            final ReProperty? p = properties[r.propertyId];
                            return _RequestCard(
                              key: ValueKey(r.id),
                              request: r,
                              property: p,
                              client: _client(r.clientId),
                              onAnswer: ReRules.nextAnswerStatuses(r.status).isEmpty ? null : () => _answer(r, p?.title ?? ''),
                            );
                          },
                        ),
                      ),
              ),
            ]);
          },
        );
      },
    );
    if (widget.standalone) return DsScaffold(title: "Requests received".tr, body: body);
    return body;
  }
}

class _RequestCard extends StatelessWidget {
  final ReRequest request;
  final ReProperty? property;
  final Future<ReClientContact?> client;
  final VoidCallback? onAnswer;

  const _RequestCard({super.key, required this.request, required this.property, required this.client, required this.onAnswer});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReRequest r = request;
    final ReAnswer? answer = r.answer;
    Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.only(top: DsSpace.xxs),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '$label: ', style: t.bodySm.copyWith(color: c.textMuted)),
            TextSpan(text: value, style: t.bodySm.copyWith(color: c.textPrimary)),
          ])),
        );
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            DsImage(url: property?.cover ?? '', width: 48, height: 48, radius: DsRadius.md, errorIcon: Icons.home_work_outlined),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(reOwnerKindLabel(r.kind), style: t.titleSm),
                Text(property?.title.isNotEmpty == true ? property!.title : "Property".tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary)),
              ]),
            ),
            DsBadge(label: reOwnerRequestStatusLabel(r.status), tone: reOwnerRequestStatusTone(r.status), small: true),
          ]),
          const DsGap(DsSpace.sm),
          if (r.createdAt != null) line("Received".tr, reOwnerDayTime(r.createdAt!)),
          FutureBuilder<ReClientContact?>(
            future: client,
            builder: (context, snap) {
              final ReClientContact? who = snap.data;
              final bool showPhone = ReRules.showsClientPhone(r) && (who?.phone ?? '').isNotEmpty;
              return Padding(
                padding: const EdgeInsets.only(top: DsSpace.xxs),
                child: Row(children: [
                  Icon(Icons.person_outline_rounded, size: 18, color: c.textMuted),
                  const DsGap(DsSpace.xs),
                  Expanded(
                    child: Text(
                      [who?.shortName.isNotEmpty == true ? reIso(who!.shortName) : "Client".tr, if (showPhone) reIso(who!.phone)].join(' · '),
                      style: t.body.copyWith(color: c.textPrimary),
                    ),
                  ),
                  if (showPhone)
                    DsButton.tonal(
                      key: Key('re_call_${r.id}'),
                      label: "Call".tr,
                      icon: Icons.call_rounded,
                      size: DsButtonSize.sm,
                      onPressed: () => Constant.makePhoneCall(who!.phone),
                    ),
                ]),
              );
            },
          ),
          if (r.preferredSlots.isNotEmpty) line("Preferred dates".tr, r.preferredSlots.map(reOwnerSlot).join(' · ')),
          if (r.offeredPrice != null) line("Offered price".tr, reOwnerMoney(r.offeredPrice!, regionId: r.regionId, currency: r.currency)),
          if (r.message.isNotEmpty) line("Message".tr, reIso(r.message)),
          if (answer != null && (answer.text.isNotEmpty || answer.visitAt != null)) ...[
            const DsGap(DsSpace.sm),
            Container(
              padding: const EdgeInsets.all(DsSpace.sm),
              decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(DsRadius.md)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text("Your answer".tr, style: t.caption.copyWith(color: c.textMuted)),
                if (answer.visitAt != null) Text('Visit on @date'.trParams({'date': reOwnerDayTime(answer.visitAt!)}), style: t.bodyStrong),
                if (answer.text.isNotEmpty) Text(reIso(answer.text), style: t.body),
              ]),
            ),
          ],
          if (onAnswer != null) ...[
            const DsGap(DsSpace.sm),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: DsButton.primary(key: Key('re_answer_${r.id}'), label: "Answer".tr, icon: Icons.reply_rounded, size: DsButtonSize.sm, onPressed: onAnswer),
            ),
          ],
        ],
      ),
    );
  }
}

/// The answer (spec 2.8): the next status, the visit's date and time for
/// "Visit planned", a message to the client (required to refuse).
class _AnswerSheet extends StatefulWidget {
  final ReRequest request;
  final String propertyTitle;

  const _AnswerSheet({required this.request, required this.propertyTitle});

  @override
  State<_AnswerSheet> createState() => _AnswerSheetState();
}

class _AnswerSheetState extends State<_AnswerSheet> {
  final TextEditingController _text = TextEditingController();
  late final List<String> _choices = ReRules.nextAnswerStatuses(widget.request.status);
  late String _to = _choices.contains(ReRequestStatus.visitPlanned) && widget.request.kind == ReRequestKind.visit ? ReRequestStatus.visitPlanned : _choices.first;
  DateTime? _visitAt;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // A visit already planned is kept when the request is then set to done.
    _visitAt = widget.request.answer?.visitAt;
    final ReSlot? first = widget.request.preferredSlots.isEmpty ? null : widget.request.preferredSlots.first;
    if (_visitAt == null && first?.at != null && first!.time.isNotEmpty && first.at!.isAfter(RealEstateOwnerService.now())) _visitAt = first.at;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pickVisit() async {
    final DateTime now = RealEstateOwnerService.now();
    final DateTime start = _visitAt != null && _visitAt!.isAfter(now) ? _visitAt! : now;
    final DateTime? day = await showDatePicker(context: context, initialDate: start, firstDate: DateTime(now.year, now.month, now.day), lastDate: now.add(const Duration(days: 365)), helpText: "Visit date".tr);
    if (day == null || !mounted) return;
    final TimeOfDay? time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_visitAt ?? DateTime(now.year, now.month, now.day, 10)), helpText: "Visit time".tr);
    if (time == null || !mounted) return;
    setState(() {
      _visitAt = DateTime(day.year, day.month, day.day, time.hour, time.minute);
      _error = null;
    });
  }

  Future<void> _send() async {
    if (_sending) return;
    final DateTime? visit = _to == ReRequestStatus.visitPlanned ? _visitAt : null;
    final ReAnswerProblem? problem = ReRules.answerProblem(widget.request, uid: RealEstateOwnerService.uid, to: _to, text: _text.text, visitAt: visit, now: RealEstateOwnerService.now());
    if (problem != null) {
      setState(() => _error = problem.message.tr);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await RealEstateOwnerService.answer(widget.request, to: _to, text: _text.text, visitAt: visit, propertyTitle: widget.propertyTitle);
      Get.back(result: true);
    } on ReOwnerException catch (e) {
      if (mounted) setState(() => _error = e.message.tr);
    } catch (e) {
      debugPrint('real estate: answer not sent: ${e.runtimeType}');
      final String message = switch (TransactionGuard.failureOf(e)) {
        TransactionFailure.offline => "You are offline: nothing was sent.",
        TransactionFailure.unconfirmed => "We could not confirm your answer. Check the request before answering again.",
        _ => "Your answer could not be sent. Please try again.",
      };
      if (mounted) setState(() => _error = message.tr);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsFieldLabel("New status".tr, required: true),
        const DsGap(DsSpace.xs),
        Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [
          for (final String s in _choices)
            ChoiceChip(
              key: Key('re_answer_status_$s'),
              label: Text(reOwnerRequestStatusLabel(s)),
              selected: _to == s,
              onSelected: (_) => setState(() {
                _to = s;
                _error = null;
              }),
            ),
        ]),
        if (_to == ReRequestStatus.visitPlanned) ...[
          const DsGap(DsSpace.md),
          DsFieldLabel("Date and time of the visit".tr, required: true),
          const DsGap(DsSpace.xs),
          DsButton.secondary(
            key: const Key('re_answer_visit'),
            label: _visitAt == null ? "Choose the date and time".tr : reOwnerDayTime(_visitAt!),
            icon: Icons.event_rounded,
            expand: true,
            onPressed: _pickVisit,
          ),
        ],
        const DsGap(DsSpace.md),
        DsTextField(
          key: const Key('re_answer_text'),
          controller: _text,
          label: _to == ReRequestStatus.refused ? "Reason (sent to the client)".tr : "Message to the client".tr,
          requiredMark: _to == ReRequestStatus.refused,
          minLines: 2,
          maxLines: 5,
          maxLength: ReRules.messageMax,
          textCapitalization: TextCapitalization.sentences,
          directionFromText: true,
        ),
        if (_to == ReRequestStatus.refused) Text("The client sees this reason.".tr, style: t.caption),
        if (_error != null) ...[
          const DsGap(DsSpace.sm),
          DsInlineAlert(key: const Key('re_answer_error'), tone: DsTone.danger, message: _error!),
        ],
        const DsGap(DsSpace.md),
        DsButton.primary(key: const Key('re_answer_send'), label: "Send the answer".tr, icon: Icons.send_rounded, expand: true, loading: _sending, onPressed: _sending ? null : _send),
      ],
    );
  }
}
