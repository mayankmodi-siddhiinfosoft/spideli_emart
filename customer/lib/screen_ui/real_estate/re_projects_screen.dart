import 'package:customer/constant/constant.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/real_estate_records.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/real_estate/property_details_screen.dart';
import 'package:customer/screen_ui/real_estate/re_records_widgets.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/re_projects_service.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Real Estate, RE6 (APP-SPEC-RE6-PROJECTS-PRESALES section 3): the
// projects under construction and their units offered before completion.
// The Real Estate home's rail and "See all", a project's page (who follows
// it, its progress, its units; never its budget, spending, timeline or
// stages), a reservation request on an available unit, and the customer's
// pre-sale reservations (cancel while asked). Nothing is paid on Spideli.

/// "{n} unit(s) available · from {price}", or "Every unit is reserved or
/// sold" (RE6 3.1).
String reUnitsLine(ReProjectCard x) {
  if (x.available == 0) return "Every unit is reserved or sold".tr;
  final String n = '@n unit(s) available'.trParams({'n': '${x.available}'});
  if (x.from == null) return n;
  return '$n · ${'from @price'.trParams({'price': reMoney(x.from!, regionId: x.project.regionId, currency: x.project.currency)})}';
}

/// A guest signs in to reserve a unit (RE6 3.3).
Future<void> askToSignInToReserve() async {
  final bool logIn = await DsDialog.confirm(title: "Please log in to reserve a unit.".tr, confirmLabel: "Log In".tr, cancelLabel: "Cancel".tr, icon: Icons.login_rounded);
  if (logIn) Get.offAll(const LoginScreen());
}

/// A public project in a list (RE6 3.1): its cover, title, city, progress,
/// expected end, state and units. [width]: in the home's rail.
class ReProjectTile extends StatelessWidget {
  final ReProjectCard card;
  final double? width;

  const ReProjectTile({super.key, required this.card, this.width});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReProject p = card.project;
    final DateTime? expected = ReProjectRules.expectedOn(p);
    final Widget body = DsCard.outlined(
      padding: EdgeInsets.zero,
      margin: width == null ? const EdgeInsets.only(bottom: DsSpace.md) : EdgeInsets.zero,
      onTap: () => Get.to(() => ReProjectScreen(projectId: p.id, initial: p), preventDuplicates: false),
      semanticLabel: p.title,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Stack(children: [
          DsImage(url: p.cover, height: width == null ? 160 : 120, width: double.infinity, radius: 0, errorIcon: Icons.apartment_outlined),
          PositionedDirectional(top: DsSpace.sm, start: DsSpace.sm, child: ReStateBadge(reProjectBadge(p.status))),
        ]),
        Padding(
          padding: const EdgeInsets.all(DsSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(reIso(p.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm),
            if (p.city.isNotEmpty) Text(p.city, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary)),
            const DsGap(DsSpace.xs),
            ReProgressLine(progress: p.progress),
            if (expected != null) Text('Expected @month'.trParams({'month': reShortMonth(expected)}), style: t.caption.copyWith(color: c.textSecondary)),
            const DsGap(DsSpace.xxs),
            Text(reUnitsLine(card), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: card.available > 0 ? c.brandStrong : c.textSecondary, fontWeight: FontWeight.w600)),
          ]),
        ),
      ]),
    );
    return width == null ? body : SizedBox(width: width, child: body);
  }
}

/// The home's rail (RE6 3.1): "New projects and pre-sales" and See all.
class ReProjectsRail extends StatelessWidget {
  final List<ReProjectCard> projects;
  final String sectionId;

  const ReProjectsRail({super.key, required this.projects, required this.sectionId});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DsSectionHeader(
        title: "New projects and pre-sales".tr,
        icon: Icons.construction_rounded,
        actionLabel: "See all".tr,
        onAction: () => Get.to(() => ReProjectsScreen(sectionId: sectionId, initial: projects)),
      ),
      SizedBox(
        height: 296,
        child: ListView.separated(
          key: const Key('re_projects_rail'),
          scrollDirection: Axis.horizontal,
          itemCount: projects.length > 10 ? 10 : projects.length,
          separatorBuilder: (_, _) => const DsGap(DsSpace.md),
          itemBuilder: (context, i) => ReProjectTile(key: ValueKey(projects[i].project.id), card: projects[i], width: 260),
        ),
      ),
      const DsGap(DsSpace.md),
    ]);
  }
}

/// Every public project of the section (RE6 3.1 "See all"): under
/// construction first, then the latest.
///
/// Archetype **A - list**.
class ReProjectsScreen extends StatefulWidget {
  final String sectionId;
  final List<ReProjectCard>? initial;

  const ReProjectsScreen({super.key, required this.sectionId, this.initial});

  @override
  State<ReProjectsScreen> createState() => _ReProjectsScreenState();
}

class _ReProjectsScreenState extends State<ReProjectsScreen> {
  late Future<List<ReProjectCard>> _projects = widget.initial != null ? Future.value(widget.initial!) : ReProjectsService.projects(widget.sectionId);

  @override
  void initState() {
    super.initState();
    // The home's list shows at once; the latest replaces it when it comes
    // (a project accepted or hidden since the home opened).
    if (widget.initial != null) {
      ReProjectsService.projects(widget.sectionId).then((fresh) {
        if (mounted) {
          setState(() {
            _projects = Future.value(fresh);
          });
        }
      }, onError: (Object _) {});
    }
  }

  Future<void> _reload() async {
    final Future<List<ReProjectCard>> next = ReProjectsService.projects(widget.sectionId);
    setState(() {
      _projects = next;
    });
    await next.catchError((Object _) => <ReProjectCard>[]);
  }

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "New projects and pre-sales".tr,
      maxContentWidth: DsLayout.contentMax,
      body: FutureBuilder<List<ReProjectCard>>(
        future: _projects,
        builder: (context, snap) {
          if (snap.hasError) return DsErrorState(message: "Could not load the projects. Check your connection and try again.".tr, onRetry: _reload);
          if (!snap.hasData) return const DsSkeletonList(itemCount: 3);
          final List<ReProjectCard> list = snap.data!;
          if (list.isEmpty) return DsEmptyState(icon: Icons.construction_rounded, title: "No project yet".tr, message: "New projects and their units show here.".tr);
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
              children: [for (final ReProjectCard x in list) ReProjectTile(key: ValueKey(x.project.id), card: x)],
            ),
          );
        },
      ),
    );
  }
}

/// A project's page (RE6 3.2): photos, state, title, address, who follows
/// it (an agency with its verified mark, or the owner by first name), the
/// progress and the expected end, the description, and its units with a
/// reservation request on an available one.
///
/// Archetype **B - detail**.
class ReProjectScreen extends StatefulWidget {
  final String projectId;
  final ReProject? initial;

  const ReProjectScreen({super.key, required this.projectId, this.initial});

  @override
  State<ReProjectScreen> createState() => _ReProjectScreenState();
}

class _ReProjectScreenState extends State<ReProjectScreen> {
  late final Stream<ReProject?> _project = ReProjectsService.project(widget.projectId);
  late final Stream<List<RePresaleUnit>> _units = ReProjectsService.units(widget.projectId);
  late final Stream<List<ReReservation>> _mine = ReProjectsService.myReservations();
  late final Future<Map<String, String>> _types = RealEstateService.types().then((list) {
    final String language = Get.locale?.languageCode ?? 'en';
    return {for (final t in list) t.id: t.name(language)};
  }).catchError((Object _) => <String, String>{});
  Future<ReAgency?>? _agency;
  Future<ReOwnerPublic?>? _owner;

  void _readLister(ReProject p) {
    if (p.agencyId.isNotEmpty) {
      _agency ??= RealEstateService.agency(p.agencyId).catchError((Object _) => null);
    } else {
      _owner ??= RealEstateService.owner(p.ownerId).catchError((Object _) => null);
    }
  }

  Future<void> _reserve(ReProject p, RePresaleUnit u) async {
    if (Constant.userModel == null || ReProjectsService.uid.isEmpty) {
      await askToSignInToReserve();
      return;
    }
    final bool? sent = await DsBottomSheet.show<bool>(
      title: "Reserve this unit".tr,
      subtitle: [u.title, reMoney(u.price, regionId: p.regionId, currency: u.currency.isEmpty ? p.currency : u.currency)].join(' · '),
      child: _ReserveSheet(project: p, unit: u),
    );
    if (sent != true) return;
    await DsDialog.show<void>(
      DsDialog(
        title: "Reservation request sent".tr,
        message: (p.agencyId.isNotEmpty
                ? "Your reservation request is sent: the agency will contact you. Nothing is paid on Spideli."
                : "Your reservation request is sent: the owner will contact you. Nothing is paid on Spideli.")
            .tr,
        icon: Icons.mark_email_read_outlined,
        tone: DsTone.success,
        primaryLabel: "OK".tr,
        onPrimary: () => Get.back(),
      ),
    );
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
        if (p == null || !ReProjectRules.isPublic(p)) {
          return DsScaffold(
            title: "Project".tr,
            body: snap.connectionState == ConnectionState.waiting && p == null
                ? const DsSkeletonList(itemCount: 3)
                : DsEmptyState(icon: Icons.apartment_outlined, title: "This project is no longer available.".tr),
          );
        }
        _readLister(p);
        final DateTime? expected = ReProjectRules.expectedOn(p);
        final String me = ReProjectsService.uid;
        final bool own = me.isNotEmpty && p.ownerId == me;
        return DsScaffold(
          title: reIso(p.title),
          maxContentWidth: DsLayout.contentMax,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              if (p.photos.isNotEmpty) ...[
                GestureDetector(
                  onTap: () => Get.to(() => RePhotoViewer(photos: p.photos)),
                  child: DsImage(url: p.cover, height: 200, width: double.infinity, errorIcon: Icons.apartment_outlined, semanticLabel: p.title),
                ),
                if (p.photos.length > 1) ...[const DsGap(DsSpace.xs), RePhotoStrip(photos: p.photos.sublist(1), size: 56)],
                const DsGap(DsSpace.md),
              ],
              Align(alignment: AlignmentDirectional.centerStart, child: ReStateBadge(reProjectBadge(p.status))),
              const DsGap(DsSpace.xs),
              Text(reIso(p.title), style: t.title),
              if (p.address.isNotEmpty || p.city.isNotEmpty) Text([p.address, p.city].where((x) => x.isNotEmpty).join(', '), style: t.bodySm.copyWith(color: c.textSecondary)),
              const DsGap(DsSpace.md),
              _Lister(agency: _agency, owner: _owner, byAgency: p.agencyId.isNotEmpty),
              const DsGap(DsSpace.md),
              ReProgressLine(progress: p.progress),
              if (expected != null) Padding(padding: const EdgeInsets.only(top: DsSpace.xxs), child: Text('Expected @month'.trParams({'month': reShortMonth(expected)}), style: t.bodySm)),
              if (p.description.isNotEmpty) ...[const DsGap(DsSpace.md), Text(reIso(p.description), style: t.body)],
              DsSectionHeader(title: "re_project_units".tr, icon: Icons.door_front_door_outlined),
              if (own) ...[DsInlineAlert(tone: DsTone.info, message: "This is your own project.".tr), const DsGap(DsSpace.sm)],
              StreamBuilder<List<ReReservation>>(
                stream: _mine,
                builder: (context, mineSnap) => FutureBuilder<Map<String, String>>(
                  future: _types,
                  builder: (context, types) => StreamBuilder<List<RePresaleUnit>>(
                    stream: _units,
                    builder: (context, u) {
                      if (u.hasError) return Text("Could not load the units.".tr, style: t.bodySm.copyWith(color: c.danger));
                      if (!u.hasData) return const DsSkeletonList(itemCount: 2);
                      final List<RePresaleUnit> units = u.data!;
                      if (units.isEmpty) return Text("No unit offered yet.".tr, style: t.bodySm.copyWith(color: c.textSecondary));
                      final List<ReReservation> mine = mineSnap.data ?? const [];
                      return Column(children: [
                        for (final RePresaleUnit x in units)
                          _UnitCard(
                            key: ValueKey(x.id),
                            unit: x,
                            project: p,
                            typeName: types.data?[x.typeId] ?? '',
                            asked: ReProjectRules.alreadyAsked(mine, uid: me, unitId: x.id),
                            reservedForYou: mine.any((r) => r.clientId == me && r.unitId == x.id && r.status == ReReservationStatus.confirmed),
                            onReserve: !own && p.status == ReProjectStatus.active && x.available ? () => _reserve(p, x) : null,
                          ),
                      ]);
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Who follows the project (RE6 3.2): the agency's name and its verified
/// mark, or the owner's first name only and theirs.
class _Lister extends StatelessWidget {
  final Future<ReAgency?>? agency;
  final Future<ReOwnerPublic?>? owner;
  final bool byAgency;

  const _Lister({required this.agency, required this.owner, required this.byAgency});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    Widget card(String name, bool verified, String subtitle, String logo) => DsCard.outlined(
          padding: const EdgeInsets.all(DsSpace.md),
          child: Row(children: [
            DsAvatar(imageUrl: logo, name: name, size: 44),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text("Followed by".tr, style: t.caption.copyWith(color: c.textMuted)),
                Row(children: [
                  Flexible(child: Text(name, key: const Key('re_project_lister'), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm)),
                  if (verified) ...[const DsGap(DsSpace.xs), Icon(Icons.verified_rounded, size: 18, color: c.success, semanticLabel: "Verified".tr)],
                ]),
                Text(subtitle, style: t.bodySm.copyWith(color: c.textSecondary)),
              ]),
            ),
          ]),
        );
    if (byAgency) {
      return FutureBuilder<ReAgency?>(
        future: agency,
        builder: (context, a) => a.data == null ? const SizedBox.shrink() : card(a.data!.name, a.data!.isDocumentVerify, [("Real estate agency".tr), a.data!.city].where((x) => x.isNotEmpty).join(' · '), a.data!.logo),
      );
    }
    return FutureBuilder<ReOwnerPublic?>(
      future: owner,
      builder: (context, o) => card((o.data?.firstName ?? '').isNotEmpty ? o.data!.firstName : "Owner".tr, o.data?.verified ?? false, "Property owner".tr, ''),
    );
  }
}

/// A unit of the project (RE6 3.2): its title, type, area, bedrooms, price
/// and state, and Reserve on an available one.
class _UnitCard extends StatelessWidget {
  final RePresaleUnit unit;
  final ReProject project;
  final String typeName;
  final bool asked;

  /// The client's reservation on it is confirmed.
  final bool reservedForYou;
  final VoidCallback? onReserve;

  const _UnitCard({super.key, required this.unit, required this.project, required this.typeName, required this.asked, this.reservedForYou = false, this.onReserve});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final RePresaleUnit u = unit;
    final String facts = reUnitFacts(u, typeName);
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(reIso(u.title), style: t.bodyStrong)),
          ReStateBadge(reUnitBadge(u.status)),
        ]),
        if (facts.isNotEmpty) Text(facts, style: t.caption.copyWith(color: c.textSecondary)),
        const DsGap(DsSpace.xxs),
        Text(reMoney(u.price, regionId: project.regionId, currency: u.currency.isEmpty ? project.currency : u.currency), style: t.bodyStrong.copyWith(color: c.brandStrong).tabular),
        if (asked)
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.xs),
            child: Text(reservedForYou ? "This unit is reserved for you.".tr : "You have already asked to reserve this unit.".tr,
                key: Key('re_unit_asked_${u.id}'), style: t.caption.copyWith(color: reservedForYou ? c.successStrong : c.textSecondary)),
          )
        else if (onReserve != null) ...[
          const DsGap(DsSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DsButton.primary(key: Key('re_unit_reserve_${u.id}'), label: "Reserve".tr, icon: Icons.bookmark_add_outlined, size: DsButtonSize.sm, onPressed: onReserve),
          ),
        ],
      ]),
    );
  }
}

/// The reservation request (RE6 3.3): an optional message; nothing is paid
/// on Spideli. Pops true once sent.
class _ReserveSheet extends StatefulWidget {
  final ReProject project;
  final RePresaleUnit unit;

  const _ReserveSheet({required this.project, required this.unit});

  @override
  State<_ReserveSheet> createState() => _ReserveSheetState();
}

class _ReserveSheetState extends State<_ReserveSheet> {
  final TextEditingController _message = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ReProjectsService.reserve(project: widget.project, unit: widget.unit, message: _message.text);
      Get.back(result: true);
    } on ReReservationException catch (e) {
      if (mounted) setState(() => _error = e.problem.message.tr);
    } catch (e) {
      debugPrint('real estate: reservation not sent: ${e.runtimeType}');
      if (mounted) setState(() => _error = reWriteError(e, fallback: "Your reservation request could not be sent. Please try again."));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsInlineAlert(
          tone: DsTone.info,
          message: (widget.project.agencyId.isNotEmpty
                  ? "Nothing is paid on Spideli: the agency contacts you to confirm it and arrange the rest."
                  : "Nothing is paid on Spideli: the owner contacts you to confirm it and arrange the rest.")
              .tr,
        ),
        const DsGap(DsSpace.md),
        DsTextField(
          key: const Key('re_reserve_message'),
          controller: _message,
          label: "Message (optional)".tr,
          minLines: 2,
          maxLines: 5,
          maxLength: ReProjectRules.messageMax,
          textCapitalization: TextCapitalization.sentences,
          directionFromText: true,
        ),
        if (_error != null) ...[
          const DsGap(DsSpace.sm),
          DsInlineAlert(key: const Key('re_reserve_error'), tone: DsTone.danger, message: _error!),
        ],
        const DsGap(DsSpace.md),
        DsButton.primary(key: const Key('re_reserve_send'), label: "Send the reservation request".tr, icon: Icons.send_rounded, expand: true, loading: _sending, onPressed: _sending ? null : _send),
      ],
    );
  }
}

/// The customer's pre-sale reservations (RE6 3.4), the latest first: the
/// unit, its project (a link while public), the state, the day, the price
/// and the message; Cancel while it waits; the deposit once confirmed; the
/// answer once refused or cancelled.
class MyReservationsList extends StatefulWidget {
  const MyReservationsList({super.key});

  @override
  State<MyReservationsList> createState() => _MyReservationsListState();
}

class _MyReservationsListState extends State<MyReservationsList> {
  late Stream<List<ReReservation>> _reservations = ReProjectsService.myReservations();
  final Set<String> _cancelling = {};

  void _reload() => setState(() => _reservations = ReProjectsService.myReservations());

  Future<void> _cancel(ReReservation r) async {
    final bool sure = await DsDialog.confirm(
      title: "Cancel this reservation request?".tr,
      message: "The agency or the owner sees that you cancelled it.".tr,
      confirmLabel: "Cancel the reservation".tr,
      cancelLabel: "Keep it".tr,
      destructive: true,
    );
    if (!sure || !mounted) return;
    setState(() => _cancelling.add(r.id));
    try {
      await ReProjectsService.cancel(r);
      ShowToastDialog.showToast("Your reservation request was cancelled.".tr);
    } on StateError catch (e) {
      ShowToastDialog.showToast((e.message == 'not_requested' ? "This reservation was already answered: it can no longer be cancelled." : "It could not be cancelled. Please try again.").tr);
    } catch (e) {
      debugPrint('real estate: reservation not cancelled: ${e.runtimeType}');
      ShowToastDialog.showToast((TransactionGuard.failureOf(e) == TransactionFailure.offline ? "You are offline: nothing was changed." : "It could not be cancelled. Please try again.").tr);
    } finally {
      if (mounted) setState(() => _cancelling.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<List<ReReservation>>(
      stream: _reservations,
      builder: (context, snap) {
        if (snap.hasError) return DsErrorState(message: "Could not load your reservations. Check your connection and try again.".tr, onRetry: _reload);
        if (!snap.hasData) return const DsSkeletonList(itemCount: 3);
        final List<ReReservation> list = snap.data!;
        if (list.isEmpty) {
          return DsEmptyState(icon: Icons.bookmark_border_rounded, title: "No pre-sale reservation yet".tr, message: "Reserve a unit from a new project's page.".tr);
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
          children: [
            for (final ReReservation r in list)
              DsCard.outlined(
                key: ValueKey(r.id),
                margin: const EdgeInsets.only(bottom: DsSpace.md),
                padding: const EdgeInsets.all(DsSpace.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Text(reIso(r.unitTitle), style: t.titleSm)),
                    const DsGap(DsSpace.sm),
                    ReStateBadge(reReservationBadge(r.status)),
                  ]),
                  if (r.projectTitle.isNotEmpty)
                    InkWell(
                      onTap: () => Get.to(() => ReProjectScreen(projectId: r.projectId), preventDuplicates: false),
                      child: Text(reIso(r.projectTitle), style: t.bodySm.copyWith(color: c.brandStrong, decoration: TextDecoration.underline)),
                    ),
                  Text(
                    [if (r.createdAt != null) reDay(r.createdAt!), reMoney(r.price, regionId: r.regionId, currency: r.currency)].join(' · '),
                    style: t.caption.copyWith(color: c.textSecondary),
                  ),
                  if (r.message.isNotEmpty) ReLabelled("Your message".tr, reIso(r.message)),
                  const DsGap(DsSpace.xs),
                  if (r.status == ReReservationStatus.requested)
                    Text(
                      (r.agencyId.isNotEmpty ? "The agency will contact you to confirm it." : "The owner will contact you to confirm it.").tr,
                      style: t.bodySm,
                    ),
                  if (r.status == ReReservationStatus.confirmed) ...[
                    Text(
                      (r.agencyId.isNotEmpty
                              ? "The unit is reserved for you. The rest of the sale is arranged with the agency, outside Spideli."
                              : "The unit is reserved for you. The rest of the sale is arranged with the owner, outside Spideli.")
                          .tr,
                      style: t.bodySm,
                    ),
                    if (r.deposit != null && r.deposit!.amount > 0)
                      ReLabelled("re_reservation_deposit".tr, '@amount paid on @date'.trParams({'amount': reMoney(r.deposit!.amount, regionId: r.regionId, currency: r.currency), 'date': reDayText(r.deposit!.paidOn)}), strong: true),
                  ],
                  if ((r.status == ReReservationStatus.refused || r.status == ReReservationStatus.cancelled) && r.answer.isNotEmpty) ReLabelled("Answer".tr, reIso(r.answer)),
                  if (r.status == ReReservationStatus.requested && ReProjectRules.canCancel(r, ReProjectsService.uid)) ...[
                    const DsGap(DsSpace.sm),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: DsButton.secondary(
                        key: Key('re_reservation_cancel_${r.id}'),
                        label: "Cancel".tr,
                        icon: Icons.close_rounded,
                        size: DsButtonSize.sm,
                        loading: _cancelling.contains(r.id),
                        onPressed: _cancelling.contains(r.id) ? null : () => _cancel(r),
                      ),
                    ),
                  ],
                ]),
              ),
          ],
        );
      },
    );
  }
}
