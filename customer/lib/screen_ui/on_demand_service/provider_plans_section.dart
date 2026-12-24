import 'package:customer/constant/constant.dart';
import 'package:customer/models/provider_subscription_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/on_demand_service/my_provider_subscriptions_screen.dart';
import 'package:customer/screen_ui/subscriptions/one_plan_widgets.dart';
import 'package:customer/screen_ui/subscriptions/store_plans_section.dart' show StorePlanPoints;
import 'package:customer/screen_ui/subscriptions/subscription_ui.dart';
import 'package:customer/service/provider_subscription_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/network_image_widget.dart';
import 'package:customer/utils/one_plan_rule.dart';
import 'package:customer/utils/provider_subscription_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Client point 114 (APP-SPEC-114-PROVIDER-SUBSCRIPTIONS section 4.2): the
// subscriptions a provider sells, on the provider's page and on each of its
// services' pages (23 Dec 2026, as the website does). Paying runs on the
// website's server API (ProviderSubscriptionPay); until it is wired,
// Subscribe shows the plan and says paying in the app is coming soon.
// APP-SPEC-114-2 (23 Dec 2026): one active plan at a time per provider
// (OnePlanRule): the box "Your plan with this provider", "Your current plan"
// on it, and no buy button on the provider's other plans until it ends.

/// "Monthly" or "Annual" (translated); a plan of another length in days.
String providerPlanPeriod(ProviderSubscriptionPlan plan) {
  final String? key = plan.periodKey;
  if (key != null) return key.tr;
  return plan.days > 0 ? "@d days".trParams({'d': '${plan.days}'}) : '';
}

/// The plan's price in its region's currency ([regionId]: a subscription's
/// own region, else the plan's), as "20000 FCFA".
String providerPlanPrice(ProviderSubscriptionPlan plan, {String? regionId}) =>
    Constant.amountShow(amount: plan.priceValue.toString(), currency: RegionService.currencyForRecord((regionId ?? '').isNotEmpty ? regionId : plan.regionId));

/// "20000 FCFA / Monthly".
String providerPlanPriceWithPeriod(ProviderSubscriptionPlan plan, {String? regionId}) {
  final String period = providerPlanPeriod(plan);
  final String price = providerPlanPrice(plan, regionId: regionId);
  return period.isEmpty ? price : '$price / $period';
}

/// A guest sees the plans but signs in to subscribe (spec 4.2): Log In opens
/// the sign-in, as the On-Demand Book Now does for a guest.
Future<void> askToSignInToSubscribe() async {
  final bool logIn = await DsDialog.confirm(title: "Please log in to subscribe".tr, confirmLabel: "Log In".tr, cancelLabel: "Cancel".tr, icon: Icons.login_rounded);
  if (logIn) Get.offAll(const LoginScreen());
}

/// The plan, with "coming soon" in place of paying (23 Dec 2026: paying in
/// the app waits for the website's server API, ProviderSubscriptionPay).
/// For anyone, guests too: nothing is bought, so no sign-in is asked.
/// Nothing is written and nothing is charged.
Future<void> showProviderPlanSheet(ProviderSubscriptionPlan plan, {String? providerName}) => DsBottomSheet.show<void>(
      title: plan.title.isEmpty ? '-' : plan.title,
      child: ProviderPlanDetails(plan: plan, providerName: providerName, footer: DsInlineAlert(tone: DsTone.info, icon: Icons.schedule_rounded, message: ProviderSubscriptionPay.comingSoon.tr)),
      actions: Builder(builder: (context) => DsButton.secondary(label: "Close".tr, expand: true, onPressed: () => Navigator.of(context).maybePop())),
    );

/// What the customer is offered: the price in the plan's currency with its
/// period, the description, what it includes, the provider and the
/// validity, then [footer].
class ProviderPlanDetails extends StatelessWidget {
  final ProviderSubscriptionPlan plan;
  final String? providerName;
  final Widget? footer;

  const ProviderPlanDetails({super.key, required this.plan, this.providerName, this.footer});

  @override
  Widget build(BuildContext context) {
    final String period = providerPlanPeriod(plan);
    final String provider = (providerName ?? '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProviderPlanThumb(photo: plan.photo, size: 56),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SubUi.price(context, providerPlanPrice(plan)),
                  if (period.isNotEmpty) ...[const DsGap(DsSpace.xs), DsBadge(label: period, tone: DsTone.brand, small: true)],
                ],
              ),
            ),
          ],
        ),
        if (plan.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.md), child: SubUi.body(context, plan.description)),
        if (plan.planPoints.isNotEmpty) ...[const DsGap(DsSpace.md), StorePlanPoints(points: plan.planPoints)],
        const DsGap(DsSpace.md),
        if (provider.isNotEmpty) SubUi.row(context, "Provider".tr, provider),
        if (period.isNotEmpty) SubUi.row(context, "Validity".tr, period),
        if (footer != null) ...[const DsGap(DsSpace.md), footer!],
      ],
    );
  }
}

/// The provider's enabled subscription plans on the provider's page (spec
/// 4.2.1): title, price in the plan's region currency, monthly or annual,
/// what it includes, its photo, and Subscribe. Nothing when the provider
/// sells none.
///
/// Archetype **A — rail**, as the store's Subscriptions section.
class ProviderPlansSection extends StatefulWidget {
  final String providerId;

  /// The provider's name for the subscribe screen (read there when null).
  final String? providerName;

  const ProviderPlansSection({super.key, required this.providerId, this.providerName});

  @override
  State<ProviderPlansSection> createState() => _ProviderPlansSectionState();
}

class _ProviderPlansSectionState extends State<ProviderPlansSection> {
  List<ProviderSubscriptionPlan> _plans = const [];

  /// The signed-in customer's subscriptions (spec 114-2: those with this
  /// provider decide what each plan offers); none for a guest.
  List<ProviderSubscription> _mine = const [];

  OnePlanRule get _rule => OnePlanRule.forProvider(_mine, widget.providerId, now: DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ProviderPlansSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.providerId != widget.providerId) _load();
  }

  Future<void> _load() async {
    try {
      final List<ProviderSubscriptionPlan> plans = await ProviderSubscriptionService.plansOf(widget.providerId);
      if (mounted) setState(() => _plans = plans);
    } catch (e) {
      // Not read this time: the page shows its services as before.
      debugPrint('provider subscription: plans not read: ${e.runtimeType}');
    }
    if (Constant.userModel == null) {
      if (mounted && _mine.isNotEmpty) setState(() => _mine = const []);
      return;
    }
    try {
      final List<ProviderSubscription> mine = await ProviderSubscriptionService.mySubscriptions();
      if (mounted) setState(() => _mine = mine);
    } catch (e) {
      // Not read: the cards offer the plans; the server refuses a second
      // active plan of this provider (spec 114-2 section 5).
      debugPrint('provider subscription: own subscriptions not read: ${e.runtimeType}');
    }
  }

  void _subscribe(ProviderSubscriptionPlan plan) {
    // Spec 114-2: no purchase while a plan of this provider is active.
    if (_rule.offerFor(plan.id) != OnePlanOffer.buy) return;
    if (!ProviderSubscriptionPay.available) {
      showProviderPlanSheet(plan, providerName: widget.providerName);
      return;
    }
    if (Constant.userModel == null) {
      askToSignInToSubscribe();
      return;
    }
    Get.to(() => ProviderSubscribeScreen(plan: plan, providerName: widget.providerName));
  }

  @override
  Widget build(BuildContext context) {
    final OnePlanRule rule = _rule;
    if (_plans.isEmpty && !rule.hasActive) return const SizedBox.shrink();
    String offeredTitle(String planId) => _plans.firstWhereOrNull((p) => p.id == planId)?.title ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DsSectionHeader(title: "Subscriptions".tr, icon: Icons.event_repeat_rounded, subtitle: "Monthly or annual plans from this provider".tr),
        OnePlanBox(rule: rule, title: "Your plan with this provider", titleOf: offeredTitle),
        if (_plans.isNotEmpty)
        SizedBox(
          height: 240,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: DsSpace.xs),
            itemCount: _plans.length,
            separatorBuilder: (context, index) => const DsGap(DsSpace.md),
            itemBuilder: (context, index) {
              final ProviderSubscriptionPlan plan = _plans[index];
              return DsFadeSlideIn(
                index: index,
                offset: const Offset(16, 0),
                child: SizedBox(width: 254, child: _PlanCard(plan: plan, rule: rule, onSubscribe: () => _subscribe(plan))),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One plan of the rail: Subscribe, or (spec 114-2 section 3) "Current
/// plan" with "Your current plan" disabled, or why it cannot be bought yet.
class _PlanCard extends StatelessWidget {
  final ProviderSubscriptionPlan plan;
  final OnePlanRule rule;
  final VoidCallback onSubscribe;

  const _PlanCard({required this.plan, required this.rule, required this.onSubscribe});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final String period = providerPlanPeriod(plan);
    final OnePlanOffer offer = rule.offerFor(plan.id);
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: offer == OnePlanOffer.buy ? onSubscribe : null,
      semanticLabel: plan.title.isEmpty ? null : plan.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProviderPlanThumb(photo: plan.photo),
              const DsGap(DsSpace.sm),
              Expanded(child: Text(plan.title.isEmpty ? '-' : plan.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm)),
            ],
          ),
          const DsGap(DsSpace.sm),
          Row(
            children: [
              Flexible(
                child: Text(providerPlanPrice(plan), maxLines: 1, overflow: TextOverflow.ellipsis, style: DsTypography.titleSm.copyWith(color: c.brandStrong).tabular),
              ),
              if (period.isNotEmpty) ...[const DsGap(DsSpace.xs), DsBadge(label: period, tone: DsTone.brand, small: true)],
            ],
          ),
          if (offer == OnePlanOffer.current) ...[const DsGap(DsSpace.xs), DsStatusChip(label: "Current plan".tr, tone: DsTone.success)],
          if (plan.planPoints.isNotEmpty) ...[
            const DsGap(DsSpace.xs),
            StorePlanPoints(points: plan.planPoints.take(offer == OnePlanOffer.buy ? 2 : 1).toList(), maxLines: 1),
          ],
          const Spacer(),
          switch (offer) {
            OnePlanOffer.buy => DsButton.tonal(label: "Subscribe".tr, icon: Icons.event_repeat_rounded, size: DsButtonSize.sm, expand: true, onPressed: onSubscribe),
            OnePlanOffer.current => const CurrentPlanButton(),
            OnePlanOffer.wait => OnePlanWaitNote(rule: rule),
          },
        ],
      ),
    );
  }
}

/// A plan's photo when it has one, else the subscription icon.
class ProviderPlanThumb extends StatelessWidget {
  final String photo;
  final double size;

  const ProviderPlanThumb({super.key, required this.photo, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final Widget icon = DsIconWell(icon: Icons.event_repeat_rounded, tone: DsTone.brand, size: size);
    if (photo.isEmpty) return icon;
    return ClipRRect(
      borderRadius: DsRadius.brSm,
      child: NetworkImageWidget(imageUrl: photo, width: size, height: size, fit: BoxFit.cover, errorWidget: icon),
    );
  }
}

/// The plan, then how to pay (spec 4.2.2 and section 2): the main wallet with
/// its balance, or a #92 gateway the website takes in the plan's region and
/// currency. Pay now hands the plan and the method to the server API
/// (ProviderSubscriptionPay.start). Opened only once that API is wired
/// (ProviderSubscriptionPay.available).
///
/// Archetype **C — checkout**, as the store's subscription checkout.
class ProviderSubscribeScreen extends StatefulWidget {
  final ProviderSubscriptionPlan plan;

  /// The provider's name (read here when null).
  final String? providerName;

  const ProviderSubscribeScreen({super.key, required this.plan, this.providerName});

  @override
  State<ProviderSubscribeScreen> createState() => _ProviderSubscribeScreenState();
}

class _ProviderSubscribeScreenState extends State<ProviderSubscribeScreen> {
  bool _loading = true;
  bool _paying = false;
  num? _balance;
  Set<String> _gateways = const {};
  String? _method;
  String? _providerName;

  ProviderSubscriptionPlan get _plan => widget.plan;

  List<String> get _methods => ProviderSubscriptionCheckouts.available(signedIn: Constant.userModel != null, gateways: _gateways);

  /// The wallet only when its balance covers the price; any listed gateway.
  bool _usable(String method) => method != ProviderSubscriptionCheckouts.wallet || ProviderSubscriptionCheckouts.walletCovers(_balance, _plan.priceValue);

  @override
  void initState() {
    super.initState();
    _providerName = widget.providerName;
    _load();
  }

  Future<void> _load() async {
    final Future<num?> balance = _balanceNow();
    final Future<Set<String>> gateways = _gatewaysNow();
    final Future<String?> name = (_providerName ?? '').trim().isNotEmpty ? Future.value(_providerName) : ProviderSubscriptionService.providerName(_plan.providerId);
    final num? b = await balance;
    final Set<String> g = await gateways;
    final String? n = await name;
    if (!mounted) return;
    setState(() {
      _balance = b;
      _gateways = g;
      _providerName = n;
      _method = _methods.where(_usable).firstOrNull;
      _loading = false;
    });
  }

  static Future<num?> _balanceNow() async {
    try {
      return await ProviderSubscriptionService.walletBalance().timeout(const Duration(seconds: 10)) ?? Constant.userModel?.walletAmount;
    } catch (_) {
      return Constant.userModel?.walletAmount;
    }
  }

  Future<Set<String>> _gatewaysNow() async {
    try {
      return await ProviderSubscriptionService.websiteGateways(_plan).timeout(const Duration(seconds: 15));
    } catch (_) {
      return const {};
    }
  }

  Future<void> _pay() async {
    if (_paying || _loading) return;
    if (Constant.userModel == null) {
      await askToSignInToSubscribe();
      return;
    }
    final String? method = _method;
    if (method == null || !_usable(method)) {
      ShowToastDialog.showToast("Please select payment method".tr);
      return;
    }
    setState(() => _paying = true);
    Map<String, dynamic>? last;
    try {
      last = await ProviderSubscriptionPay.start(plan: _plan, method: method);
    } catch (e) {
      // The purchase could not be started: nothing was charged.
      debugPrint('provider subscription: request not made: ${e.runtimeType}');
      if (mounted) setState(() => _paying = false);
      TransactionGuard.show(e, refused: "Could not start the payment. Check your connection and try again.");
      return;
    }
    if (!mounted) return;
    await _result(last);
    if (mounted) setState(() => _paying = false);
  }

  /// The answer once the purchase is over (spec 3.5): subscribed, not paid,
  /// paid and being recorded by the team, or not known yet.
  Future<void> _result(Map<String, dynamic>? last) async {
    final TopupStatus? status = TopupStatus.of(last?['status']);
    final bool ok = status == TopupStatus.completed || status == TopupStatus.paidNotCredited;
    final bool bad = status == TopupStatus.failed || status == TopupStatus.created;
    final String? reason = last == null ? null : FinanceTopups.failureReason(last);
    await DsDialog.show<void>(
      DsDialog(
        title: ProviderSubscriptionCheckouts.title(status).tr,
        message: [ProviderSubscriptionCheckouts.message(status).tr, if (reason != null) '${"Reason".tr}: $reason'].join('\n'),
        icon: ok ? Icons.check_circle_rounded : (bad ? Icons.error_outline_rounded : Icons.hourglass_top_rounded),
        tone: ok ? DsTone.success : (bad ? DsTone.danger : DsTone.info),
        primaryLabel: "Done".tr,
        onPrimary: () => Get.back(),
      ),
      barrierDismissible: false,
    );
    if (!mounted) return;
    switch (ProviderSubscriptionCheckouts.next(status)) {
      case CheckoutNext.showMine:
        Get.off(() => const MyProviderSubscriptionsScreen());
      case CheckoutNext.close:
        Get.back();
      case CheckoutNext.stay:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ProviderSubscriptionPlan plan = _plan;
    final String period = providerPlanPeriod(plan);
    final String provider = (_providerName ?? '').trim();
    final List<String> methods = _methods;
    return DsScaffold(
      title: "Subscribe".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        child: DsButton.primary(
          label: "Pay Now".tr,
          size: DsButtonSize.lg,
          expand: true,
          icon: Icons.lock_outline_rounded,
          loading: _paying,
          onPressed: _loading || _paying || _method == null ? null : _pay,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          if (plan.photo.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.md),
              child: ClipRRect(borderRadius: DsRadius.brLg, child: NetworkImageWidget(imageUrl: plan.photo, height: 170, width: double.infinity, fit: BoxFit.cover)),
            ),
          SubUi.card(
            context,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SubUi.title(context, plan.title.isEmpty ? '-' : plan.title),
                const DsGap(DsSpace.xs),
                SubUi.price(context, providerPlanPriceWithPeriod(plan)),
                if (plan.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.sm), child: SubUi.body(context, plan.description)),
                if (plan.planPoints.isNotEmpty) ...[
                  const DsGap(DsSpace.md),
                  StorePlanPoints(points: plan.planPoints),
                ],
                const DsGap(DsSpace.md),
                SubUi.row(context, "Provider".tr, provider.isEmpty ? '-' : provider),
                if (period.isNotEmpty) SubUi.row(context, "Validity".tr, period),
              ],
            ),
          ),
          SubUi.heading(context, "Payment Option".tr, icon: Icons.account_balance_wallet_outlined),
          if (_loading)
            const Padding(padding: EdgeInsets.all(DsSpace.lg), child: Center(child: CircularProgressIndicator()))
          else if (methods.isEmpty)
            DsInlineAlert(tone: DsTone.warning, icon: Icons.credit_card_off_outlined, message: "No payment method is available in your region.".tr)
          else
            for (final String m in methods) _methodRow(context, m),
          const DsGap(DsSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline_rounded, size: 16, color: c.textMuted),
              const DsGap(DsSpace.sm),
              Expanded(child: Text("You will confirm the payment on Spideli's secure page.".tr, style: t.caption)),
            ],
          ),
        ],
      ),
    );
  }

  /// One method: its logo and name, the wallet's balance, and the choice. A
  /// wallet short of the price stays listed, greyed out, with the reason.
  Widget _methodRow(BuildContext context, String method) {
    final c = context.dsColors;
    final bool wallet = method == ProviderSubscriptionCheckouts.wallet;
    final bool usable = _usable(method);
    final bool selected = _method == method;
    final String label = ProviderSubscriptionCheckouts.label(method).tr;
    final Widget row = DsCard.outlined(
      margin: EdgeInsets.only(bottom: usable ? DsSpace.sm : DsSpace.xxs),
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
      borderColor: selected ? c.brand : null,
      color: selected ? c.brandSoft : null,
      semanticLabel: label,
      onTap: usable && !_paying ? () => setState(() => _method = method) : null,
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: c.surface, borderRadius: DsRadius.brSm, border: Border.all(color: c.border)),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Image.asset(ProviderSubscriptionCheckouts.logo(method), errorBuilder: (context, error, stack) => Icon(Icons.payments_outlined, color: c.textMuted)),
            ),
          ),
          const DsGap(DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: selected ? DsTypography.label.copyWith(color: c.brandStrong) : DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
                if (wallet)
                  Text(
                    // The balance is account-level: shown in the customer's currency, as the other checkouts show it.
                    Constant.amountShow(amount: (_balance ?? 0).toString(), currency: RegionService.customerCurrency),
                    style: DsTypography.bodySm.copyWith(color: c.successStrong, fontWeight: FontWeight.w600).tabular,
                  ),
              ],
            ),
          ),
          Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: selected ? c.brand : c.textMuted),
        ],
      ),
    );
    if (usable) return row;
    return Semantics(
      enabled: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IgnorePointer(child: Opacity(opacity: 0.55, child: row)),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 66, end: DsSpace.sm, bottom: DsSpace.sm),
            child: Text("Insufficient wallet balance".tr, style: DsTypography.caption.copyWith(color: c.danger)),
          ),
        ],
      ),
    );
  }
}
