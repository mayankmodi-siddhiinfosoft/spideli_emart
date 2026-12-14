import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_repairs_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the Store panel's projects page (RE6 4.3: the owner manages their
/// own projects there), in the app's browser view. Its address is the
/// Store app's (`settings/Version.storeUrl`).
Future<void> openReProjectsPanel() async {
  String base = '';
  try {
    base = await ReOwnerRecordsService.storePanelUrl();
  } catch (e) {
    debugPrint('real estate: store panel address not read: ${e.runtimeType}');
  }
  final Uri? uri = base.isEmpty ? null : Uri.tryParse('$base/property-owner/projects');
  bool opened = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
    opened = await launchUrl(uri, mode: LaunchMode.inAppBrowserView).catchError((Object _) => false);
  }
  if (!opened) ShowToastDialog.showToast("The Store panel could not be opened. Please try again later.".tr);
}

/// Spideli Real Estate, RE6 (APP-SPEC-RE6-PROJECTS-PRESALES section 4.1):
/// the owner's projects, an agency's waiting for their answer first; for
/// each its city, progress, state and who follows it. The owner manages
/// their own projects in the Store panel.
///
/// Archetype **A - list**. [standalone]: its own screen; else the owner
/// mode's page.
class ReOwnerProjectsScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerProjectsScreen({super.key, this.standalone = false});

  @override
  State<ReOwnerProjectsScreen> createState() => _ReOwnerProjectsScreenState();
}

class _ReOwnerProjectsScreenState extends State<ReOwnerProjectsScreen> {
  late Stream<List<ReProject>> _projects = ReOwnerRecordsService.myProjects();
  final Map<String, Future<ReAgency?>> _agencies = {};

  Future<ReAgency?> _agency(String id) => _agencies.putIfAbsent(id, () => ReOwnerRecordsService.agency(id));

  void _reload() => setState(() {
        _projects = ReOwnerRecordsService.myProjects();
        _agencies.clear();
      });

  @override
  Widget build(BuildContext context) {
    final Widget body = StreamBuilder<List<ReProject>>(
      stream: _projects,
      builder: (context, snap) {
        if (snap.hasError) return DsErrorState(message: "Could not load your projects. Check your connection and try again.".tr, onRetry: _reload);
        if (!snap.hasData) return const DsSkeletonList(itemCount: 3);
        final List<ReProject> projects = snap.data!;
        return ListView(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
          children: [
            DsInlineAlert(
              tone: DsTone.info,
              message: "You create and manage your own projects in the Store panel. An agency's project for you waits here for your answer.".tr,
              actionLabel: "Open the Store panel".tr,
              onAction: openReProjectsPanel,
            ),
            const DsGap(DsSpace.md),
            if (projects.isEmpty)
              DsEmptyState(compact: true, icon: Icons.apartment_outlined, title: "No project yet".tr, message: "Your construction projects show here.".tr)
            else
              for (final ReProject p in projects)
                _ProjectCard(
                  key: ValueKey(p.id),
                  project: p,
                  agency: p.agencyId.isEmpty ? null : _agency(p.agencyId),
                  onTap: () => Get.to(() => ReOwnerProjectScreen(projectId: p.id, initial: p), preventDuplicates: false),
                ),
          ],
        );
      },
    );
    if (widget.standalone) return DsScaffold(title: "My projects".tr, body: body);
    return body;
  }
}

class _ProjectCard extends StatelessWidget {
  final ReProject project;
  final Future<ReAgency?>? agency;
  final VoidCallback onTap;

  const _ProjectCard({super.key, required this.project, this.agency, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReProject p = project;
    final bool waiting = ReProjectRules.waitingForOwner(p);
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      borderColor: waiting ? c.warning : null,
      onTap: onTap,
      semanticLabel: p.title,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DsImage(url: p.cover, width: 64, height: 64, radius: DsRadius.md, errorIcon: Icons.apartment_outlined),
          const DsGap(DsSpace.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
                if (waiting) DsBadge(label: "Waiting for your answer".tr, tone: DsTone.warning, small: true),
                if (p.forOwnerByAgency && p.ownerStatus == ReOwnerStatus.refused) DsBadge(label: "You refused it".tr, tone: DsTone.danger, small: true),
                ReStateBadge(reProjectBadge(p.status)),
                if (p.hidden) DsBadge(label: "Hidden by Spideli".tr, tone: DsTone.neutral, small: true),
              ]),
              const DsGap(DsSpace.xxs),
              Text(reIso(p.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
              if (p.city.isNotEmpty) Text(p.city, style: t.bodySm.copyWith(color: c.textSecondary)),
            ]),
          ),
        ]),
        const DsGap(DsSpace.sm),
        ReProgressLine(progress: p.progress),
        if (agency != null)
          FutureBuilder<ReAgency?>(
            future: agency,
            builder: (context, a) => a.data == null
                ? const SizedBox.shrink()
                : Padding(padding: const EdgeInsets.only(top: DsSpace.xs), child: Text('Followed by @agency'.trParams({'agency': reIso(a.data!.name)}), style: t.caption.copyWith(color: c.textSecondary))),
          ),
      ]),
    );
  }
}

/// One of the owner's projects (RE6 4.2): an agency's waiting for the
/// owner's answer (accept: it shows on spideli.com and here; refuse), then
/// everything read only: budget, spent, left, stages, updates, expenses
/// with their invoices, units and reservations (no client's phone).
///
/// Archetype **B - detail**.
class ReOwnerProjectScreen extends StatefulWidget {
  final String projectId;
  final ReProject? initial;

  const ReOwnerProjectScreen({super.key, required this.projectId, this.initial});

  @override
  State<ReOwnerProjectScreen> createState() => _ReOwnerProjectScreenState();
}

class _ReOwnerProjectScreenState extends State<ReOwnerProjectScreen> {
  late final Stream<ReProject?> _project = ReOwnerRecordsService.project(widget.projectId);
  late final Stream<List<ReProjectUpdate>> _updates = ReOwnerRecordsService.projectUpdates(widget.projectId);
  late final Stream<List<ReProjectExpense>> _expenses = ReOwnerRecordsService.projectExpenses(widget.projectId);
  late final Stream<List<RePresaleUnit>> _units = ReOwnerRecordsService.projectUnits(widget.projectId);
  late final Stream<List<ReReservation>> _reservations = ReOwnerRecordsService.projectReservations(widget.projectId);
  late final Future<ReAgency?> _agency = ReOwnerRecordsService.agency(widget.initial?.agencyId ?? '');
  late final Future<Map<String, String>> _types = RealEstateOwnerService.types().then((list) {
    final String language = Get.locale?.languageCode ?? 'en';
    return {for (final t in list) t.id: t.name(language)};
  }).catchError((Object _) => <String, String>{});
  bool _answering = false;

  Future<void> _answer(ReProject p, {required bool accept}) async {
    final bool ok = await DsDialog.confirm(
      title: accept ? "Accept the project?".tr : "Refuse the project?".tr,
      message: accept ? "It then shows on spideli.com, and you follow it here.".tr : "The agency sees that you refused it.".tr,
      confirmLabel: accept ? "Accept".tr : "Refuse".tr,
      destructive: !accept,
      icon: accept ? Icons.check_circle_outline_rounded : Icons.cancel_outlined,
    );
    if (!ok) return;
    setState(() => _answering = true);
    try {
      await ReOwnerRecordsService.answerProject(p, accept: accept);
      ShowToastDialog.showToast(accept ? "Project accepted.".tr : "Project refused.".tr);
    } catch (e) {
      debugPrint('real estate: project not answered: ${e.runtimeType}');
      ShowToastDialog.showToast(reActionError(e, fallback: "Your answer could not be sent. Please try again."));
    } finally {
      if (mounted) setState(() => _answering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<ReProject?>(
      stream: _project,
      initialData: widget.initial,
      builder: (context, snap) {
        final ReProject? p = snap.data;
        if (p == null) {
          return DsScaffold(
            title: "Project".tr,
            body: snap.connectionState == ConnectionState.waiting ? const DsSkeletonList(itemCount: 3) : DsEmptyState(icon: Icons.apartment_outlined, title: "This project is no longer available.".tr),
          );
        }
        String money(num v) => reRecordMoney(v, regionId: p.regionId, currency: p.currency);
        final bool waiting = ReProjectRules.waitingForOwner(p);
        final bool refused = p.forOwnerByAgency && p.ownerStatus == ReOwnerStatus.refused;
        final bool full = !waiting && !refused;
        final DateTime? expected = ReProjectRules.expectedOn(p);
        return DsScaffold(
          title: reIso(p.title),
          bottomBar: waiting && ReProjectRules.canAnswer(p, ReOwnerRecordsService.uid)
              ? DsStickyBar(
                  child: Row(children: [
                    Expanded(child: DsButton.secondary(key: const Key('re_project_refuse'), label: "Refuse".tr, icon: Icons.close_rounded, onPressed: _answering ? null : () => _answer(p, accept: false))),
                    const DsGap(DsSpace.sm),
                    Expanded(child: DsButton.primary(key: const Key('re_project_accept'), label: "Accept".tr, icon: Icons.check_rounded, loading: _answering, onPressed: _answering ? null : () => _answer(p, accept: true))),
                  ]),
                )
              : null,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              if (waiting)
                DsInlineAlert(
                  key: const Key('re_project_waiting'),
                  tone: DsTone.warning,
                  message: "An agency created this project for you. Accept it to follow it here (it then shows on spideli.com), or refuse it.".tr,
                ),
              if (refused) DsInlineAlert(tone: DsTone.danger, message: "You refused this project: it is not shown on spideli.com.".tr),
              if (p.status == ReProjectStatus.cancelled && p.cancelReason.isNotEmpty) DsInlineAlert(tone: DsTone.neutral, title: "Cancelled".tr, message: reIso(p.cancelReason)),
              if (waiting || refused || p.status == ReProjectStatus.cancelled) const DsGap(DsSpace.md),
              if (p.photos.isNotEmpty) ...[RePhotoStrip(photos: p.photos), const DsGap(DsSpace.md)],
              Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
                ReStateBadge(reProjectBadge(p.status)),
                if (p.hidden) DsBadge(label: "Hidden by Spideli".tr, tone: DsTone.neutral, small: true),
              ]),
              const DsGap(DsSpace.xs),
              Text([p.address, p.city].where((x) => x.isNotEmpty).join(', '), style: t.bodySm.copyWith(color: c.textSecondary)),
              if (p.agencyId.isNotEmpty)
                FutureBuilder<ReAgency?>(
                  future: _agency,
                  builder: (context, a) => a.data == null ? const SizedBox.shrink() : Text('Followed by @agency'.trParams({'agency': reIso(a.data!.name)}), style: t.bodySm),
                ),
              const DsGap(DsSpace.md),
              ReProgressLine(progress: p.progress),
              if (expected != null) Padding(padding: const EdgeInsets.only(top: DsSpace.xxs), child: Text('Expected @month'.trParams({'month': reShortMonth(expected)}), style: t.caption)),
              if (p.description.isNotEmpty) ...[const DsGap(DsSpace.md), Text(reIso(p.description), style: t.body)],
              if (p.agencyId.isEmpty) ...[
                const DsGap(DsSpace.md),
                DsButton.secondary(key: const Key('re_project_panel'), label: "Manage it in the Store panel".tr, icon: Icons.open_in_new_rounded, expand: true, onPressed: openReProjectsPanel),
              ],
              if (full) ...[
                DsSectionHeader(title: "Money".tr, icon: Icons.account_balance_wallet_outlined),
                StreamBuilder<List<ReProjectExpense>>(
                  stream: _expenses,
                  builder: (context, e) {
                    final num spent = ReProjectRules.spent(e.data ?? const []);
                    final num? left = ReProjectRules.left(p.budget, spent);
                    return DsCard.outlined(
                      padding: const EdgeInsets.all(DsSpace.md),
                      child: Column(children: [
                        DsInfoRow(label: "Budget".tr, value: p.budget == null ? "Not set".tr : money(p.budget!)),
                        DsInfoRow(label: "Spent".tr, value: money(spent)),
                        if (left != null) DsInfoRow(label: "Left".tr, value: money(left), emphasize: true, valueTone: left < 0 ? DsTone.danger : null),
                      ]),
                    );
                  },
                ),
                if (p.stages.isNotEmpty) ...[
                  DsSectionHeader(title: "Stages".tr, icon: Icons.stairs_outlined),
                  for (final ReProjectStage s in p.stages)
                    DsCard.outlined(
                      margin: const EdgeInsets.only(bottom: DsSpace.sm),
                      padding: const EdgeInsets.all(DsSpace.md),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text(reIso(s.title), style: t.bodyStrong),
                        const DsGap(DsSpace.xxs),
                        ReProgressLine(progress: s.progress),
                        if (s.plannedEnd.isNotEmpty) ReLabelled("Planned end".tr, reDayText(s.plannedEnd)),
                        if (s.doneOn.isNotEmpty) ReLabelled("Done on".tr, reDayText(s.doneOn)),
                        if (s.note.isNotEmpty) ReLabelled("Note".tr, reIso(s.note)),
                      ]),
                    ),
                ],
                DsSectionHeader(title: "Updates".tr, icon: Icons.timeline_rounded),
                StreamBuilder<List<ReProjectUpdate>>(
                  stream: _updates,
                  builder: (context, u) {
                    final List<ReProjectUpdate> list = u.data ?? const [];
                    if (u.hasError) return Text("Could not load the updates.".tr, style: t.bodySm.copyWith(color: c.danger));
                    if (list.isEmpty) return Text("No update yet.".tr, style: t.bodySm.copyWith(color: c.textSecondary));
                    final Map<String, String> stages = {for (final s in p.stages) s.id: s.title};
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final ReProjectUpdate x in list)
                        DsCard.outlined(
                          margin: const EdgeInsets.only(bottom: DsSpace.sm),
                          padding: const EdgeInsets.all(DsSpace.md),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Text(
                              [if (x.at != null) reOwnerDay(x.at!), stages[x.stageId] ?? '', if (x.progress != null) '@p % done'.trParams({'p': '${x.progress}'})].where((s) => s.isNotEmpty).join(' · '),
                              style: t.caption.copyWith(color: c.textSecondary, fontWeight: FontWeight.w600),
                            ),
                            if (x.text.isNotEmpty) Text(reIso(x.text), style: t.body),
                            if (x.photos.isNotEmpty) ...[const DsGap(DsSpace.xs), RePhotoStrip(photos: x.photos)],
                          ]),
                        ),
                    ]);
                  },
                ),
                DsSectionHeader(title: "Expenses".tr, icon: Icons.receipt_long_outlined),
                StreamBuilder<List<ReProjectExpense>>(
                  stream: _expenses,
                  builder: (context, e) {
                    final List<ReProjectExpense> list = e.data ?? const [];
                    if (e.hasError) return Text("Could not load the expenses.".tr, style: t.bodySm.copyWith(color: c.danger));
                    if (list.isEmpty) return Text("No expense yet.".tr, style: t.bodySm.copyWith(color: c.textSecondary));
                    return DsCard.outlined(
                      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
                      child: Column(children: [
                        for (final ReProjectExpense x in list)
                          DsListTile(
                            padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                            title: reIso(x.title),
                            subtitle: reDayText(x.date),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              Text(reRecordMoney(x.amount, regionId: p.regionId, currency: x.currency.isEmpty ? p.currency : x.currency), style: t.bodyStrong.tabular),
                              if (x.invoiceUrl.isNotEmpty) DsIconButton(icon: Icons.receipt_long_outlined, semanticLabel: "The invoice".tr, onPressed: () => openReDocument(x.invoiceUrl)),
                            ]),
                          ),
                      ]),
                    );
                  },
                ),
                DsSectionHeader(title: "re_project_units".tr, icon: Icons.door_front_door_outlined),
                FutureBuilder<Map<String, String>>(
                  future: _types,
                  builder: (context, types) => StreamBuilder<List<RePresaleUnit>>(
                    stream: _units,
                    builder: (context, u) {
                      final List<RePresaleUnit> list = u.data ?? const [];
                      if (list.isEmpty) return Text("No unit offered yet.".tr, style: t.bodySm.copyWith(color: c.textSecondary));
                      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (final RePresaleUnit x in list)
                          DsCard.outlined(
                            margin: const EdgeInsets.only(bottom: DsSpace.sm),
                            padding: const EdgeInsets.all(DsSpace.md),
                            child: Row(children: [
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(reIso(x.title), style: t.bodyStrong),
                                  Text(reUnitFacts(x, types.data?[x.typeId] ?? ''), style: t.caption.copyWith(color: c.textSecondary)),
                                  Text(reRecordMoney(x.price, regionId: p.regionId, currency: x.currency.isEmpty ? p.currency : x.currency), style: t.bodySm.copyWith(color: c.brandStrong, fontWeight: FontWeight.w600)),
                                ]),
                              ),
                              ReStateBadge(reUnitBadge(x.status)),
                            ]),
                          ),
                      ]);
                    },
                  ),
                ),
                DsSectionHeader(title: "Reservations".tr, icon: Icons.bookmark_added_outlined),
                StreamBuilder<List<ReReservation>>(
                  stream: _reservations,
                  builder: (context, r) {
                    final List<ReReservation> list = r.data ?? const [];
                    if (list.isEmpty) return Text("No reservation yet.".tr, style: t.bodySm.copyWith(color: c.textSecondary));
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final ReReservation x in list)
                        DsCard.outlined(
                          margin: const EdgeInsets.only(bottom: DsSpace.sm),
                          padding: const EdgeInsets.all(DsSpace.md),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Row(children: [
                              Expanded(child: Text(reIso(x.unitTitle), style: t.bodyStrong)),
                              ReStateBadge(reReservationBadge(x.status)),
                            ]),
                            Text([reIso(x.clientName), if (x.createdAt != null) reOwnerDay(x.createdAt!), reRecordMoney(x.price, regionId: p.regionId, currency: x.currency)].where((s) => s.isNotEmpty).join(' · '),
                                style: t.caption.copyWith(color: c.textSecondary)),
                            if (x.message.isNotEmpty) Text(reIso(x.message), style: t.bodySm),
                            if (x.deposit != null && x.deposit!.amount > 0)
                              ReLabelled("re_reservation_deposit".tr, '@amount paid on @date'.trParams({'amount': reRecordMoney(x.deposit!.amount, regionId: p.regionId, currency: x.currency), 'date': reDayText(x.deposit!.paidOn)})),
                            if (x.answer.isNotEmpty) ReLabelled("re_reservation_answer".tr, reIso(x.answer)),
                          ]),
                        ),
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

/// A unit's type, area and bedrooms ("Apartment · 85 m² · 3 bedroom(s)").
/// The type and the area in their own isolates in Arabic ([reIso]): else
/// "m² · 3" ran together left to right and read "85 3 · m²" (AVD, 11 Dec 2026).
String reUnitFacts(RePresaleUnit u, String typeName) => [
      reIso(typeName),
      if (u.area != null && u.area! > 0) reIso('${rePlainNumber(u.area!)} m²'),
      if (u.bedrooms != null && u.bedrooms! > 0) '@n bedroom(s)'.trParams({'n': '${u.bedrooms}'}),
    ].where((s) => s.isNotEmpty).join(' · ');
