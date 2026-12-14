import 'package:driver/app/company_routes/company_route_widgets.dart';
import 'package:driver/app/parcel_screen/parcel_order_details.dart';
import 'package:driver/app/parcel_screen/parcel_tracking/parcel_scan_screen.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/services/parcel_tracking_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4 3.3,
// 3.4): the handovers of a company. Received (B): accept or refuse, choose
// the driver who collects the parcel once Spideli holds the payment. Sent
// (A): the status, what was taken from the wallet, cancel until collected.
// And the driver's side: the parcels to collect, and the card of the scan
// result that collects one.
//
// Archetype **A - list**.

String get _myRegionId => crMyRegionId();

String _amountOf(num? amount, String currency) => amount == null ? '' : crMoney(amount, regionId: _myRegionId, currency: currency);

class CrHandoversScreen extends StatefulWidget {
  /// 0: received, 1: sent.
  final int initialTab;

  const CrHandoversScreen({super.key, this.initialTab = 0});

  @override
  State<CrHandoversScreen> createState() => _CrHandoversScreenState();
}

class _CrHandoversScreenState extends State<CrHandoversScreen> {
  late int _tab = widget.initialTab;
  late final Stream<List<CrHandover>> _received = CompanyRouteService.received();
  late final Stream<List<CrHandover>> _sent = CompanyRouteService.sent();

  @override
  Widget build(BuildContext context) {
    return DsScaffold(
      title: "Handovers".tr,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.sm),
            child: DsSegmentedTabs(
              segments: [
                DsSegment("cr_tab_received".tr, icon: Icons.call_received_rounded),
                DsSegment("cr_tab_sent".tr, icon: Icons.call_made_rounded),
              ],
              index: _tab,
              onChanged: (i) => setState(() => _tab = i),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                _list(
                  _received,
                  empty: "No parcel handed over to you yet".tr,
                  emptyMessage: "Other companies of your region hand you their parcels on your published routes.".tr,
                  card: (h) => CrReceivedCard(key: ValueKey('cr_received_card_${h.id}'), handover: h),
                ),
                _list(
                  _sent,
                  empty: "You handed no order over".tr,
                  emptyMessage: "Open one of your company's parcel orders and choose Hand over to another company.".tr,
                  card: (h) => CrSentCard(key: ValueKey('cr_sent_card_${h.id}'), handover: h),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(Stream<List<CrHandover>> stream, {required String empty, required String emptyMessage, required Widget Function(CrHandover) card}) {
    return StreamBuilder<List<CrHandover>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) return DsErrorState(message: "Could not load the handovers. Check your connection.".tr);
        if (!snap.hasData) return const DsSkeletonList(itemCount: 3);
        final List<CrHandover> list = snap.data!;
        if (list.isEmpty) return DsEmptyState(icon: Icons.swap_horiz_rounded, title: empty, message: emptyMessage);
        return ListView(padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.xxxl), children: [for (final CrHandover h in list) card(h)]);
      },
    );
  }
}

/// The head of a handover card: the order, the other company, the status.
class _CrHead extends StatelessWidget {
  final CrHandover handover;
  final String companyId;
  final String template;

  const _CrHead({required this.handover, required this.companyId, required this.template});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("${'Order Id:'.tr} ${Constant.orderId(orderId: handover.orderId)}", style: t.titleSm),
              CrCompanyName(companyId, template: template, style: t.bodySm),
            ],
          ),
        ),
        const DsGap(DsSpace.sm),
        DsBadge(label: CrRules.statusLabel(handover).tr, tone: crHandoverTone(handover), small: true),
      ],
    );
  }
}

/// The route of a handover: "Douala → Yaoundé · Mon 14 Dec, 08:30".
class _CrRouteLine extends StatelessWidget {
  final String routeId;

  const _CrRouteLine(this.routeId);

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return FutureBuilder<CrRoute?>(
      future: crRoute(routeId),
      builder: (context, r) {
        final CrRoute? route = r.data;
        if (route == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: DsSpace.xs),
          child: Row(
            children: [
              Icon(Icons.alt_route_rounded, size: 16, color: c.iconDefault),
              const DsGap(DsSpace.xs),
              Expanded(
                child: Text([route.label, if (route.departureAt != null) crWhen(route.departureAt!)].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySm),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A handover to company B (spec 3.3): accept or refuse it, then choose the
/// driver who collects the parcel (or scan it yourself) once paid.
class CrReceivedCard extends StatefulWidget {
  final CrHandover handover;
  final bool showRoute;

  const CrReceivedCard({super.key, required this.handover, this.showRoute = true});

  @override
  State<CrReceivedCard> createState() => _CrReceivedCardState();
}

class _CrReceivedCardState extends State<CrReceivedCard> {
  bool _busy = false;

  CrHandover get _h => widget.handover;

  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      ShowToastDialog.showToast(done.tr);
    } catch (e) {
      crShowError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _answer(bool accept) async {
    // The handover this card shows now: the list may change while the
    // dialog is open.
    final String id = _h.id;
    final bool ok = await DsDialog.confirm(
      title: (accept ? "Accept this parcel?" : "Refuse this parcel?").tr,
      message:
          (accept
                  ? "Your route keeps room for it. Spideli takes the price from the sending company's wallet and pays you when the order is delivered."
                  : "The sending company keeps its order and may hand it to another company.")
              .tr,
      confirmLabel: (accept ? "cr_accept" : "Refuse").tr,
      icon: accept ? Icons.check_circle_outline_rounded : Icons.block_rounded,
      destructive: !accept,
    );
    if (!ok || !mounted) return;
    await _run(() => CompanyRouteService.answer(id, accept: accept), accept ? "Parcel accepted." : "Parcel refused.");
  }

  Future<void> _chooseDriver() async {
    final String handoverId = _h.id;
    final Object? id = await DsBottomSheet.show<Object>(
      title: "Who collects the parcel?".tr,
      child: _CrDriverSheet(current: _h.assignedDriverId),
    );
    if (id is! String || id.isEmpty || !mounted) return;
    await _run(() => CompanyRouteService.assignDriver(handoverId, id), "Driver chosen.");
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final String me = CompanyRouteService.uid;
    final bool paid = _h.status == CrHandoverStatus.accepted && _h.isPaid;
    final bool canScan = paid && (_h.assignedDriverId.isEmpty || _h.assignedDriverId == me);
    return DsCard.outlined(
      key: Key('cr_received_${_h.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CrHead(handover: _h, companyId: _h.fromOwnerId, template: 'From @company'),
          if (widget.showRoute) _CrRouteLine(_h.routeId),
          const DsGap(DsSpace.sm),
          CrLine("Parcel weight".tr, crKg(_h.weightKg)),
          if (_h.amount != null) CrLine("Price".tr, _amountOf(_h.amount, _h.currency)),
          if (_h.ownerEarning != null) CrLine("Your earning".tr, _amountOf(_h.ownerEarning, _h.currency), strong: true),
          // Before the server prices it (when B accepts, spec 2.3): the price
          // the route gives and what B earns, so that B answers knowing them.
          if (_h.amount == null && _h.status == CrHandoverStatus.requested) _CrExpectedMoney(handover: _h),
          if (_h.assignedDriverId.isNotEmpty)
            FutureBuilder<UserModel?>(future: crProfile(_h.assignedDriverId), builder: (context, d) => CrLine("Driver".tr, _h.assignedDriverId == me ? "You".tr : (d.data?.fullName() ?? '...'))),
          const DsGap(DsSpace.xs),
          if (CrRules.refundReasonText(_h) != null)
            Text(CrRules.refundReasonText(_h)!.tr, key: Key('cr_refund_reason_${_h.id}'), style: t.bodySm.copyWith(color: c.textSecondary)),
          Text(
            CrRules.carrierText(_h).trParams({'amount': _amountOf(_h.ownerEarning ?? _h.amount, _h.currency)}),
            key: Key('cr_carrier_text_${_h.id}'),
            style: t.bodySm.copyWith(color: c.textSecondary),
          ),
          if (CrRules.canAnswer(_h, me)) ...[
            const DsGap(DsSpace.md),
            Row(
              children: [
                Expanded(
                  child: DsButton.dangerTonal(key: Key('cr_refuse_${_h.id}'), label: "Refuse".tr, icon: Icons.close_rounded, onPressed: _busy ? null : () => _answer(false)),
                ),
                const DsGap(DsSpace.sm),
                Expanded(
                  child: DsButton.primary(key: Key('cr_accept_${_h.id}'), label: "cr_accept".tr, icon: Icons.check_rounded, loading: _busy, onPressed: _busy ? null : () => _answer(true)),
                ),
              ],
            ),
          ],
          if (CrRules.canAssignDriver(_h, me)) ...[
            const DsGap(DsSpace.md),
            Row(
              children: [
                Expanded(
                  child: DsButton.secondary(
                    key: Key('cr_assign_${_h.id}'),
                    label: (_h.assignedDriverId.isEmpty ? "Choose the driver" : "Change the driver").tr,
                    icon: Icons.person_search_outlined,
                    loading: _busy,
                    onPressed: _busy ? null : _chooseDriver,
                  ),
                ),
                if (canScan) ...[
                  const DsGap(DsSpace.sm),
                  Expanded(
                    child: DsButton.primary(
                      key: Key('cr_scan_${_h.id}'),
                      label: "Scan to collect".tr,
                      icon: Icons.qr_code_scanner_rounded,
                      onPressed: () => Get.to(() => ParcelScanScreen(expectedOrderId: _h.orderId, labelOnly: true)),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The price and B's earning of a requested handover, from its route and
/// the region's commission (the server sets the real ones when B accepts).
class _CrExpectedMoney extends StatefulWidget {
  final CrHandover handover;

  const _CrExpectedMoney({required this.handover});

  @override
  State<_CrExpectedMoney> createState() => _CrExpectedMoneyState();
}

class _CrExpectedMoneyState extends State<_CrExpectedMoney> {
  // Read once per card (the card is keyed by its handover).
  late final Future<({num price, num earning, String currency})?> _money = _load().catchError((Object e) {
    debugPrint('company routes: price not read (${e.runtimeType})');
    return null;
  });

  CrHandover get handover => widget.handover;

  Future<({num price, num earning, String currency})?> _load() async {
    final CrRoute? route = await crRoute(handover.routeId);
    if (route == null) return null;
    final int decimals = crDecimals(route.currency);
    final num price = CrRules.price(route, handover.weightKg, decimals: decimals);
    final CrRegionSetting setting = await CompanyRouteService.regionSetting(route.regionId);
    return (price: price, earning: CrRules.earning(price, setting, decimals: decimals), currency: route.currency);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<({num price, num earning, String currency})?>(
      future: _money,
      builder: (context, s) {
        final m = s.data;
        if (m == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CrLine("Price".tr, _amountOf(m.price, m.currency)),
            CrLine("Your earning".tr, _amountOf(m.earning, m.currency), strong: true),
          ],
        );
      },
    );
  }
}

/// B's drivers, to choose who collects a parcel.
class _CrDriverSheet extends StatefulWidget {
  final String current;

  const _CrDriverSheet({required this.current});

  @override
  State<_CrDriverSheet> createState() => _CrDriverSheetState();
}

class _CrDriverSheetState extends State<_CrDriverSheet> {
  late final Future<List<UserModel>> _drivers = CompanyRouteService.myDrivers();

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      child: FutureBuilder<List<UserModel>>(
        future: _drivers,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const DsSkeletonList(itemCount: 3);
          if (snap.hasError) return DsErrorState(message: "Could not load your drivers. Check your connection.".tr);
          final List<UserModel> drivers = snap.data ?? const [];
          if (drivers.isEmpty) {
            return DsEmptyState(icon: Icons.person_off_outlined, title: "You have no driver yet".tr, message: "Add drivers to your company, or scan the parcel yourself.".tr, compact: true);
          }
          return ListView(
            shrinkWrap: true,
            children: [
              for (final UserModel d in drivers)
                DsListTile(
                  key: Key('cr_driver_${d.id}'),
                  title: d.fullName(),
                  subtitle: [d.countryCode ?? '', d.phoneNumber ?? ''].join(' ').trim(),
                  leadingIcon: d.id == widget.current ? Icons.check_circle_rounded : Icons.person_outline_rounded,
                  leadingTone: d.id == widget.current ? DsTone.success : DsTone.neutral,
                  onTap: () => Get.back(result: d.id),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// A handover of company A (spec 3.2): the status, what was paid, Cancel
/// until the parcel is collected, and the order.
class CrSentCard extends StatefulWidget {
  final CrHandover handover;

  const CrSentCard({super.key, required this.handover});

  @override
  State<CrSentCard> createState() => _CrSentCardState();
}

class _CrSentCardState extends State<CrSentCard> {
  bool _busy = false;

  CrHandover get _h => widget.handover;

  Future<void> _cancel() async {
    final String id = _h.id;
    final bool ok = await DsDialog.confirm(
      title: "Cancel this handover?".tr,
      message: "If Spideli already took the price from your wallet, it is refunded within 10 minutes.".tr,
      confirmLabel: "Cancel the handover".tr,
      cancelLabel: "Keep it".tr,
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await CompanyRouteService.cancel(id);
      ShowToastDialog.showToast("Handover cancelled.".tr);
    } catch (e) {
      crShowError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openOrder() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ParcelOrderModel? o = await ParcelTrackingService.getById(_h.orderId);
      if (o == null) {
        ShowToastDialog.showToast("This order no longer exists.".tr);
      } else {
        Get.to(() => const ParcelOrderDetails(), arguments: o);
      }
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
    return DsCard.outlined(
      key: Key('cr_sent_${_h.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: _openOrder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CrHead(handover: _h, companyId: _h.toOwnerId, template: 'To @company'),
          _CrRouteLine(_h.routeId),
          const DsGap(DsSpace.sm),
          CrLine("Parcel weight".tr, crKg(_h.weightKg)),
          if (_h.amount != null) CrLine("Price".tr, _amountOf(_h.amount, _h.currency), strong: true),
          const DsGap(DsSpace.xs),
          if (CrRules.refundReasonText(_h) != null)
            Text(CrRules.refundReasonText(_h)!.tr, key: Key('cr_refund_reason_${_h.id}'), style: t.bodySm.copyWith(color: c.textSecondary)),
          Text(
            CrRules.senderText(_h).trParams({'amount': _amountOf(_h.amount, _h.currency)}),
            key: Key('cr_sender_text_${_h.id}'),
            style: t.bodySm.copyWith(color: _h.status == CrHandoverStatus.paymentFailed ? c.dangerStrong : c.textSecondary),
          ),
          if (CrRules.canCancel(_h, CompanyRouteService.uid)) ...[
            const DsGap(DsSpace.md),
            DsButton.dangerTonal(key: Key('cr_cancel_${_h.id}'), label: "Cancel the handover".tr, icon: Icons.close_rounded, loading: _busy, onPressed: _busy ? null : _cancel),
          ],
        ],
      ),
    );
  }
}

/// B's driver: the parcels its company chose it to collect (spec 3.4).
class CrCollectionsScreen extends StatefulWidget {
  const CrCollectionsScreen({super.key});

  @override
  State<CrCollectionsScreen> createState() => _CrCollectionsScreenState();
}

class _CrCollectionsScreenState extends State<CrCollectionsScreen> {
  late final Stream<List<CrHandover>> _list = CompanyRouteService.toCollect();

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsScaffold(
      title: "Parcels to collect".tr,
      body: StreamBuilder<List<CrHandover>>(
        stream: _list,
        builder: (context, snap) {
          if (snap.hasError) return DsErrorState(message: "Could not load the parcels. Check your connection.".tr);
          if (!snap.hasData) return const DsSkeletonList(itemCount: 3);
          final List<CrHandover> list = snap.data!;
          if (list.isEmpty) {
            return DsEmptyState(
              icon: Icons.inventory_2_outlined,
              title: "No parcel to collect".tr,
              message: "Parcels other companies hand over to yours show here when your company chooses you to collect them.".tr,
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              for (final CrHandover h in list)
                DsCard.outlined(
                  key: Key('cr_collect_${h.id}'),
                  margin: const EdgeInsets.only(bottom: DsSpace.md),
                  padding: const EdgeInsets.all(DsSpace.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _CrHead(handover: h, companyId: h.fromOwnerId, template: 'From @company'),
                      _CrRouteLine(h.routeId),
                      const DsGap(DsSpace.sm),
                      CrLine("Parcel weight".tr, crKg(h.weightKg)),
                      FutureBuilder<UserModel?>(
                        future: crProfile(h.fromOwnerId),
                        builder: (context, o) {
                          final String phone = [o.data?.countryCode ?? '', o.data?.phoneNumber ?? ''].join(' ').trim();
                          return phone.isEmpty ? const SizedBox.shrink() : CrLine("Phone".tr, phone);
                        },
                      ),
                      const DsGap(DsSpace.xs),
                      Text(
                        h.status == CrHandoverStatus.collected
                            ? "Collected: deliver the order as usual.".tr
                            : h.isPaid
                            ? "Scan the parcel's QR code when the sending company gives it to you.".tr
                            : "Wait until Spideli takes the payment (within 10 minutes), then scan again.".tr,
                        style: t.bodySm.copyWith(color: c.textSecondary),
                      ),
                      if (h.status == CrHandoverStatus.accepted && h.isPaid) ...[
                        const DsGap(DsSpace.md),
                        DsButton.primary(
                          key: Key('cr_collect_scan_${h.id}'),
                          label: "Scan to collect".tr,
                          icon: Icons.qr_code_scanner_rounded,
                          expand: true,
                          onPressed: () => Get.to(() => ParcelScanScreen(expectedOrderId: h.orderId, labelOnly: true)),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The scan result of an order handed over to the driver's company (spec
/// 3.4): collect it (the handover `collected`, the order theirs with its
/// "Collected" step), or why not yet. [fallback] when there is no handover.
class CrCollectCard extends StatefulWidget {
  final ParcelOrderModel order;
  final ValueChanged<ParcelOrderModel> onCollected;
  final Widget fallback;

  /// The parcel was scanned (QR) or its label's tracking number typed: the
  /// proof of the collection (D20). False for a bare order id.
  final bool fromLabel;

  const CrCollectCard({super.key, required this.order, required this.onCollected, required this.fallback, this.fromLabel = true});

  @override
  State<CrCollectCard> createState() => _CrCollectCardState();
}

class _CrCollectCardState extends State<CrCollectCard> {
  late final Future<CrHandover?> _handover = CompanyRouteService.handoverFor(widget.order).catchError((Object e) {
    debugPrint('company routes: handover not read (${e.runtimeType})');
    return null;
  });
  bool _busy = false;

  Future<void> _collect(CrHandover h) async {
    if (_busy) return;
    setState(() => _busy = true);
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      await CompanyRouteService.collect(h.id, widget.order.id!);
      final ParcelOrderModel? fresh = await ParcelTrackingService.getById(widget.order.id!);
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Parcel collected: deliver it as usual.".tr);
      if (fresh != null) widget.onCollected(fresh);
    } catch (e) {
      ShowToastDialog.closeLoader();
      crShowError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return FutureBuilder<CrHandover?>(
      future: _handover,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const DsSkeletonList(itemCount: 1);
        final CrHandover? h = snap.data;
        if (h == null) return widget.fallback;
        final CrCollect check = CrRules.collectCheck(
          h,
          {'id': widget.order.id, 'status': widget.order.status},
          uid: CompanyRouteService.uid,
          companyId: CompanyRouteService.companyIdOf(CompanyRouteService.me),
        );
        return DsCard(
          key: const Key('cr_collect_card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text("Handed over to your company".tr, style: t.titleSm.w700),
              CrCompanyName(h.fromOwnerId, template: 'From @company', style: t.bodySm),
              const DsGap(DsSpace.sm),
              CrLine("Parcel weight".tr, crKg(h.weightKg)),
              const DsGap(DsSpace.md),
              if (check == CrCollect.ok && !widget.fromLabel)
                DsInlineAlert(
                  key: const Key('cr_collect_label'),
                  tone: DsTone.warning,
                  icon: Icons.qr_code_scanner_rounded,
                  message: "To collect it, scan the parcel's QR code or type the tracking number printed on its label.".tr,
                )
              else if (check == CrCollect.ok)
                DsSlideToConfirm(key: const Key('cr_collect_slide'), label: "Collect the parcel".tr, icon: Icons.inventory_2_outlined, tone: DsTone.brand, onConfirmed: () => _collect(h))
              else
                DsInlineAlert(
                  key: const Key('cr_collect_problem'),
                  tone: check == CrCollect.notPaid || check == CrCollect.notAccepted ? DsTone.warning : DsTone.neutral,
                  message: CompanyRouteService.collectProblem(check).tr,
                ),
            ],
          ),
        );
      },
    );
  }
}
