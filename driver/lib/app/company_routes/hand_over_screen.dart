import 'package:driver/app/company_routes/company_route_widgets.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4 3.2),
// company A: "Hand over to another company". The published routes of other
// approved companies of the order's region, leaving later, with room for the
// parcel and going its way (start or stop-over near the parcel's place, a
// later stop-over or the end near its destination), with the price
// (price per kg × weight) and A's wallet balance. Choosing one creates the
// handover (`requested`); Spideli takes the price from A's wallet once the
// other company accepts.
//
// Archetype **A - list**.

class CrHandOverScreen extends StatefulWidget {
  final ParcelOrderModel order;

  const CrHandOverScreen({super.key, required this.order});

  @override
  State<CrHandOverScreen> createState() => _CrHandOverScreenState();
}

class _CrHandOverScreenState extends State<CrHandOverScreen> {
  late final TextEditingController _weight = TextEditingController(text: _initialWeight());
  late Future<List<({CrMatch match, UserModel owner})>> _routes = _find();
  late Future<num> _balance = CompanyRouteService.walletBalance();
  bool _sending = false;
  String? _weightError;

  ParcelOrderModel get _order => widget.order;

  String get _regionId => (_order.regionId ?? '').trim().isNotEmpty ? _order.regionId!.trim() : crMyRegionId();

  String get _currency => RegionService.currencyForRegion(_regionId)?.code ?? '';

  String _initialWeight() {
    final num? kg = CrRules.orderWeightKg(widget.order);
    // Rounded up to 0.1 kg: a light parcel never becomes 0 kg.
    return kg == null ? '' : CrRules.kgText(CrRules.kgUp(kg));
  }

  num? get _kg {
    final num? kg = ReMoney.parse(_weight.text);
    return kg != null && kg > 0 ? kg : null;
  }

  @override
  void dispose() {
    _weight.dispose();
    super.dispose();
  }

  Future<List<({CrMatch match, UserModel owner})>> _find() async {
    final num? kg = _kg;
    if (kg == null) return const [];
    return CompanyRouteService.candidates(_order, weightKg: kg, regionId: _regionId);
  }

  void _search() {
    FocusScope.of(context).unfocus();
    setState(() {
      _weightError = _kg == null ? "Enter the parcel's weight in kg.".tr : null;
      _routes = _find();
    });
  }

  Future<void> _handOver(CrMatch m, UserModel owner) async {
    final num? kg = _kg;
    if (kg == null || _sending) return;
    final String company = CompanyRouteService.companyName(owner);
    final num price = CrRules.price(m.route, kg, decimals: crDecimals(m.route.currency));
    final String amount = crMoney(price, regionId: m.route.regionId, currency: m.route.currency);
    final bool ok = await DsDialog.confirm(
      title: "Hand this order over?".tr,
      message: "@company carries @kg for @amount. Spideli takes the price from your wallet once @company accepts.".trParams({'company': company, 'kg': crKg(kg), 'amount': amount}),
      confirmLabel: "Hand over".tr,
      icon: Icons.swap_horiz_rounded,
    );
    if (!ok || !mounted) return;
    setState(() => _sending = true);
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      await CompanyRouteService.handOver(_order, m.route, kg);
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Request sent to @company.".trParams({'company': company}));
      Get.back(result: true);
    } catch (e) {
      ShowToastDialog.closeLoader();
      crShowError(e);
      if (mounted) {
        setState(() {
          _routes = _find();
          _balance = CompanyRouteService.walletBalance();
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsScaffold(
      title: "Hand over to another company".tr,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          DsCard.outlined(
            padding: const EdgeInsets.all(DsSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text("${'Order Id:'.tr} ${Constant.orderId(orderId: _order.id ?? '')}", style: t.titleSm),
                const DsGap(DsSpace.xs),
                Text(AddressFormat.join([AddressFormat.clean(_order.sender?.address), AddressFormat.clean(_order.receiver?.address)], separator: ' → '), style: t.bodySm),
                const DsGap(DsSpace.md),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: DsTextField(
                        key: const Key('cr_weight'),
                        controller: _weight,
                        label: "Parcel weight (kg)".tr,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                        errorText: _weightError,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _search(),
                        bottomSpacing: 0,
                      ),
                    ),
                    const DsGap(DsSpace.sm),
                    Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: DsButton.secondary(key: const Key('cr_find_routes'), label: "Find routes".tr, icon: Icons.search_rounded, onPressed: _search),
                    ),
                  ],
                ),
                const DsGap(DsSpace.md),
                FutureBuilder<num>(
                  future: _balance,
                  builder: (context, b) => Row(
                    children: [
                      Icon(Icons.account_balance_wallet_outlined, size: 18, color: c.iconDefault),
                      const DsGap(DsSpace.xs),
                      Expanded(
                        child: Text(
                          b.hasData ? 'Your wallet: @amount'.trParams({'amount': crMoney(b.data!, regionId: _regionId, currency: _currency)}) : "Your wallet: ...".tr,
                          key: const Key('cr_wallet_balance'),
                          style: t.bodyStrong,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const DsGap(DsSpace.md),
          FutureBuilder<List<({CrMatch match, UserModel owner})>>(
            future: _routes,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return const DsSkeletonList(itemCount: 3);
              if (snap.hasError) {
                return DsErrorState(message: "Could not load the routes. Check your connection and try again.".tr, onRetry: _search);
              }
              final list = snap.data ?? const [];
              if (list.isEmpty) {
                return DsEmptyState(
                  icon: Icons.alt_route_rounded,
                  title: "No route goes this order's way".tr,
                  message: "Routes of other companies in your region show here when they leave later, have room for the parcel and pass near its pickup and its destination.".tr,
                  compact: true,
                );
              }
              return FutureBuilder<num>(
                future: _balance,
                builder: (context, b) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DsSectionHeader(
                      title: "Routes going its way".tr,
                      icon: Icons.alt_route_rounded,
                      padding: const EdgeInsets.only(bottom: DsSpace.md),
                    ),
                    for (final route in list) _routeCard(context, route.match, route.owner, b.data),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _routeCard(BuildContext context, CrMatch m, UserModel owner, num? balance) {
    final t = context.dsText;
    final c = context.dsColors;
    final num kg = _kg ?? 0;
    final num price = CrRules.price(m.route, kg, decimals: crDecimals(m.route.currency));
    final bool low = balance != null && balance < price;
    final List<CrPoint> points = m.route.points;
    return CrRouteCard(
      route: m.route,
      company: CompanyRouteService.companyName(owner),
      priceLine: crMoney(price, regionId: m.route.regionId, currency: m.route.currency),
      footer: Padding(
        padding: const EdgeInsets.only(top: DsSpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (m.located)
              Text('Gets on at @from, off at @to'.trParams({'from': points[m.pickupIndex].name, 'to': points[m.dropoffIndex].name}), style: t.caption.copyWith(color: c.textSecondary))
            else
              Text("This order has no map position: check the route goes its way.".tr, style: t.caption.copyWith(color: c.warningStrong)),
            if (low) ...[const DsGap(DsSpace.xs), DsInlineAlert(tone: DsTone.warning, message: "Your wallet is lower than the price: top it up before the company accepts, or the payment fails.".tr)],
            const DsGap(DsSpace.sm),
            DsButton.primary(key: Key('cr_hand_over_${m.route.id}'), label: "Hand over".tr, icon: Icons.swap_horiz_rounded, loading: _sending, onPressed: _sending ? null : () => _handOver(m, owner)),
          ],
        ),
      ),
    );
  }
}

/// On A's parcel order (spec 3.2): its handover to another company (the
/// status, the price taken from the wallet, Cancel until collected) or
/// "Hand over to another company". Shown to the order's approved company
/// owner, in a region where routes between companies are on.
class CrOrderHandoverBlock extends StatefulWidget {
  final ParcelOrderModel order;

  const CrOrderHandoverBlock({super.key, required this.order});

  @override
  State<CrOrderHandoverBlock> createState() => _CrOrderHandoverBlockState();
}

class _CrOrderHandoverBlockState extends State<CrOrderHandoverBlock> {
  late final bool _mine = CompanyRouteService.isApprovedOwner(Constant.userModel) && (widget.order.carrierOwnerId ?? '').trim() == CompanyRouteService.uid && (widget.order.id ?? '').isNotEmpty;
  late final Stream<List<CrHandover>>? _handovers = _mine ? CompanyRouteService.orderHandovers(widget.order.id!) : null;
  late final Future<CrRegionSetting>? _setting = _mine ? CompanyRouteService.regionSetting(_regionId) : null;
  final Map<String, Future<UserModel?>> _owners = {};
  bool _busy = false;

  String get _regionId => (widget.order.regionId ?? '').trim().isNotEmpty ? widget.order.regionId!.trim() : crMyRegionId();

  Future<UserModel?> _owner(String id) => _owners.putIfAbsent(id, () => CompanyRouteService.profile(id));

  Future<void> _cancel(CrHandover h) async {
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
      await CompanyRouteService.cancel(h.id);
      ShowToastDialog.showToast("Handover cancelled.".tr);
    } catch (e) {
      crShowError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_mine) return const SizedBox.shrink();
    return FutureBuilder<CrRegionSetting>(
      future: _setting,
      builder: (context, setting) => StreamBuilder<List<CrHandover>>(
        stream: _handovers,
        builder: (context, snap) {
          final List<CrHandover> all = snap.data ?? const [];
          final CrHandover? latest = all.isEmpty ? null : all.first;
          final bool enabled = setting.data?.enabled == true;
          final String? problem = CrRules.handOverProblem(widget.order, uid: CompanyRouteService.uid, open: all);
          if (latest == null && (!enabled || problem != null)) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.lg),
            child: DsFormSection(
              title: "Company route".tr,
              icon: Icons.swap_horiz_rounded,
              children: [
                if (latest != null) _handover(context, latest),
                if (enabled && problem == null) ...[
                  if (latest != null) const DsGap(DsSpace.sm),
                  DsButton.primary(
                    key: const Key('cr_open_hand_over'),
                    label: (latest == null ? "Hand over to another company" : "Hand over again").tr,
                    icon: Icons.swap_horiz_rounded,
                    expand: true,
                    onPressed: () => Get.to(() => CrHandOverScreen(order: widget.order)),
                  ),
                  const DsGap(DsSpace.md),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _handover(BuildContext context, CrHandover h) {
    final t = context.dsText;
    final String amount = h.amount == null ? '' : crMoney(h.amount!, regionId: _regionId, currency: h.currency);
    return Column(
      key: Key('cr_order_handover_${h.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FutureBuilder<UserModel?>(
          future: _owner(h.toOwnerId),
          builder: (context, o) => Row(
            children: [
              Expanded(child: Text('Handed over to @company'.trParams({'company': o.data == null ? '...' : CompanyRouteService.companyName(o.data)}), style: t.bodyStrong)),
              DsBadge(label: CrRules.statusLabel(h).tr, tone: crHandoverTone(h), small: true),
            ],
          ),
        ),
        const DsGap(DsSpace.xs),
        CrLine("Parcel weight".tr, crKg(h.weightKg)),
        if (CrRules.refundReasonText(h) != null) Text(CrRules.refundReasonText(h)!.tr, key: const Key('cr_refund_reason'), style: t.bodySm),
        Text(CrRules.senderText(h).trParams({'amount': amount}), key: const Key('cr_sender_text'), style: t.bodySm),
        if (CrRules.canCancel(h, CompanyRouteService.uid)) ...[
          const DsGap(DsSpace.sm),
          DsButton.dangerTonal(key: const Key('cr_cancel_handover'), label: "Cancel the handover".tr, icon: Icons.close_rounded, loading: _busy, onPressed: _busy ? null : () => _cancel(h)),
        ],
        const DsGap(DsSpace.sm),
      ],
    );
  }
}
