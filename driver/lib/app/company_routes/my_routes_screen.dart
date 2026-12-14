import 'package:driver/app/company_routes/company_route_form_screen.dart';
import 'package:driver/app/company_routes/company_route_widgets.dart';
import 'package:driver/app/company_routes/handovers_screen.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4 3.1,
// 3.3), company B: its published routes with the kg booked of the room and
// the parcels other companies handed over on each; a route's page to answer
// them, cancel the route (Spideli refuses and refunds its parcels) or mark it
// completed once it left.
//
// Archetype **A - list** and **B - detail**.

class CrMyRoutesScreen extends StatefulWidget {
  const CrMyRoutesScreen({super.key});

  @override
  State<CrMyRoutesScreen> createState() => _CrMyRoutesScreenState();
}

class _CrMyRoutesScreenState extends State<CrMyRoutesScreen> {
  late final Stream<List<CrRoute>> _routes = CompanyRouteService.myRoutes();
  late final Stream<List<CrHandover>> _received = CompanyRouteService.received();
  late final Future<CrRegionSetting> _setting = CompanyRouteService.myRegionId().then(CompanyRouteService.regionSetting);

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "My routes".tr,
      actions: [DsIconButton(key: const Key('cr_open_handovers'), icon: Icons.swap_horiz_rounded, semanticLabel: "Handovers".tr, onPressed: () => Get.to(() => const CrHandoversScreen()))],
      floatingActionButton: FutureBuilder<CrRegionSetting>(
        future: _setting,
        builder: (context, s) => s.data?.enabled == true
            ? FloatingActionButton.extended(
                key: const Key('cr_add_route'),
                heroTag: 'cr_add_route',
                onPressed: () => Get.to(() => const CrRouteFormScreen()),
                icon: const Icon(Icons.add_road_rounded),
                label: Text("Publish a route".tr),
              )
            : const SizedBox.shrink(),
      ),
      body: StreamBuilder<List<CrHandover>>(
        stream: _received,
        builder: (context, received) => StreamBuilder<List<CrRoute>>(
          stream: _routes,
          builder: (context, snap) {
            if (snap.hasError) return DsErrorState(message: "Could not load your routes. Check your connection.".tr);
            if (!snap.hasData) return const DsSkeletonList(itemCount: 3);
            final List<CrRoute> routes = snap.data!;
            final List<CrHandover> handovers = received.data ?? const [];
            return ListView(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, 96),
              children: [
                FutureBuilder<CrRegionSetting>(
                  future: _setting,
                  builder: (context, s) => s.connectionState == ConnectionState.done && s.data?.enabled != true
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: DsSpace.md),
                          child: DsInlineAlert(tone: DsTone.warning, message: "Routes between companies are not offered in your region.".tr),
                        )
                      : const SizedBox.shrink(),
                ),
                if (routes.isEmpty)
                  DsEmptyState(
                    icon: Icons.alt_route_rounded,
                    title: "No route yet".tr,
                    message: "Publish the trips your vehicles make: other companies of your region hand you their parcels for them.".tr,
                  ),
                for (final CrRoute r in routes) _card(r, handovers.where((h) => h.routeId == r.id).toList()),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _card(CrRoute r, List<CrHandover> handovers) {
    final t = context.dsText;
    final int waiting = handovers.where((h) => h.status == CrHandoverStatus.requested).length;
    final int carried = handovers.where((h) => h.status == CrHandoverStatus.accepted || h.status == CrHandoverStatus.collected || h.status == CrHandoverStatus.delivered).length;
    return CrRouteCard(
      route: r,
      onTap: () => Get.to(() => CrRouteDetailScreen(routeId: r.id)),
      footer: handovers.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: DsSpace.sm),
              child: Wrap(
                spacing: DsSpace.xs,
                runSpacing: DsSpace.xs,
                children: [
                  if (waiting > 0) DsBadge(key: Key('cr_route_waiting_${r.id}'), label: '@n waiting'.trParams({'n': '$waiting'}), tone: DsTone.warning, small: true),
                  if (carried > 0) DsBadge(label: '@n carried'.trParams({'n': '$carried'}), tone: DsTone.success, small: true),
                  if (waiting == 0 && carried == 0) Text('@n handovers'.trParams({'n': '${handovers.length}'}), style: t.caption),
                ],
              ),
            ),
    );
  }
}

class CrRouteDetailScreen extends StatefulWidget {
  final String routeId;

  const CrRouteDetailScreen({super.key, required this.routeId});

  @override
  State<CrRouteDetailScreen> createState() => _CrRouteDetailScreenState();
}

class _CrRouteDetailScreenState extends State<CrRouteDetailScreen> {
  late final Stream<CrRoute?> _route = CompanyRouteService.watchRoute(widget.routeId);
  late final Stream<List<CrHandover>> _handovers = CompanyRouteService.routeHandovers(widget.routeId);
  bool _busy = false;

  Future<void> _setStatus(CrRoute r, String status) async {
    final bool cancel = status == CrRouteStatus.cancelled;
    final bool ok = await DsDialog.confirm(
      title: (cancel ? "Cancel this route?" : "Mark this route completed?").tr,
      message:
          (cancel
                  ? "Other companies can no longer hand parcels over on it. The parcels not collected yet are refused, and Spideli refunds the sending companies."
                  : "Do it once your vehicle arrived. Deliver the parcels you carry as usual.")
              .tr,
      confirmLabel: (cancel ? "Cancel the route" : "Mark completed").tr,
      cancelLabel: "Not now".tr,
      icon: cancel ? Icons.block_rounded : Icons.flag_outlined,
      destructive: cancel,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await CompanyRouteService.setRouteStatus(r.id, status);
      ShowToastDialog.showToast((cancel ? "Route cancelled." : "Route completed.").tr);
    } catch (e) {
      crShowError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<CrRoute?>(
      stream: _route,
      builder: (context, snap) {
        final CrRoute? r = snap.data;
        final String me = CompanyRouteService.uid;
        final bool canCancel = r != null && CrRules.canCancelRoute(r, me);
        final bool canComplete = r != null && CrRules.canCompleteRoute(r, me, CompanyRouteService.now());
        return DsScaffold(
          title: "Route".tr,
          bottomBar: canCancel || canComplete
              ? DsStickyBar(
                  child: Row(
                    children: [
                      if (canCancel)
                        Expanded(
                          child: DsButton.dangerTonal(
                            key: const Key('cr_cancel_route'),
                            label: "Cancel the route".tr,
                            icon: Icons.block_rounded,
                            loading: _busy,
                            onPressed: _busy ? null : () => _setStatus(r, CrRouteStatus.cancelled),
                          ),
                        ),
                      if (canCancel && canComplete) const DsGap(DsSpace.sm),
                      if (canComplete)
                        Expanded(
                          child: DsButton.primary(
                            key: const Key('cr_complete_route'),
                            label: "Mark completed".tr,
                            icon: Icons.flag_outlined,
                            loading: _busy,
                            onPressed: _busy ? null : () => _setStatus(r, CrRouteStatus.completed),
                          ),
                        ),
                    ],
                  ),
                )
              : null,
          body: snap.hasError
              ? DsErrorState(message: "Could not load this route. Check your connection.".tr)
              : !snap.hasData && snap.connectionState != ConnectionState.active
              ? const DsSkeletonDetail()
              : r == null
              ? DsEmptyState(icon: Icons.alt_route_rounded, title: "This route no longer exists.".tr)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
                  children: [
                    DsCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(r.departureAt == null ? '' : crWhen(r.departureAt!), style: t.titleSm)),
                              DsBadge(label: CrRules.routeStatusLabel(r.status).tr, tone: crRouteTone(r.status), small: true),
                            ],
                          ),
                          const DsGap(DsSpace.md),
                          DsRouteStops(
                            stops: [
                              if (r.from != null) DsRouteStop(kind: DsStopKind.pickup, label: "Leaving from".tr, address: r.from!.name),
                              for (int i = 0; i < r.stopOvers.length; i++) DsRouteStop(kind: DsStopKind.stop, label: 'Stop-over @n'.trParams({'n': '${i + 1}'}), address: r.stopOvers[i].name),
                              if (r.to != null) DsRouteStop(kind: DsStopKind.drop, label: "Going to".tr, address: r.to!.name),
                            ],
                          ),
                          const DsDivider(spacing: DsSpace.md),
                          CrLine("Room".tr, crKg(r.capacityKg)),
                          CrLine("Booked".tr, crKg(r.bookedKg)),
                          CrLine("Free room".tr, crKg(r.freeKg), strong: true),
                          CrLine("Price per kg".tr, crMoney(r.pricePerKg, regionId: r.regionId, currency: r.currency)),
                          if (r.notes.isNotEmpty) ...[const DsGap(DsSpace.sm), Text(r.notes, style: t.bodySm.copyWith(color: c.textSecondary))],
                        ],
                      ),
                    ),
                    const DsGap(DsSpace.lg),
                    DsSectionHeader(
                      title: "Parcels handed over".tr,
                      icon: Icons.inventory_2_outlined,
                      padding: const EdgeInsets.only(bottom: DsSpace.md),
                    ),
                    StreamBuilder<List<CrHandover>>(
                      stream: _handovers,
                      builder: (context, h) {
                        if (h.hasError) return DsErrorState(message: "Could not load the handovers. Check your connection.".tr);
                        if (!h.hasData) return const DsSkeletonList(itemCount: 2);
                        if (h.data!.isEmpty) {
                          return DsEmptyState(icon: Icons.inventory_2_outlined, title: "No parcel on this route yet".tr, compact: true);
                        }
                        return Column(children: [for (final CrHandover x in h.data!) CrReceivedCard(key: ValueKey('cr_received_card_${x.id}'), handover: x, showRoute: false)]);
                      },
                    ),
                  ],
                ),
        );
      },
    );
  }
}
