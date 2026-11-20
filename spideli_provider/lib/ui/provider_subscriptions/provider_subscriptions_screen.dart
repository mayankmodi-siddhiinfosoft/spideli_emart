import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/provider_subscriptions_controller.dart';
import 'package:spideliprovider/model/provider_subscription_model.dart';
import 'package:spideliprovider/model/provider_subscription_payment_model.dart';
import 'package:spideliprovider/model/provider_subscription_plan_model.dart';
import 'package:spideliprovider/services/provider_subscription_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/provider_subscriptions/add_edit_provider_plan_screen.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';

/// "Client Subscriptions" (client point 114, APP-SPEC-114 §4.1): the plans the
/// provider sells to their own clients (create, edit, enable / disable,
/// delete), their subscribers and their payments (read-only), the three tabs
/// of the provider panel. A drawer tab of the dashboard, which owns the app
/// bar; this screen has a Scaffold of its own for its button only, as the
/// coupon list does.
class ProviderSubscriptionsScreen extends StatefulWidget {
  const ProviderSubscriptionsScreen({super.key});

  @override
  State<ProviderSubscriptionsScreen> createState() => _ProviderSubscriptionsScreenState();
}

class _ProviderSubscriptionsScreenState extends State<ProviderSubscriptionsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this)..addListener(_onTab);
  }

  void _onTab() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTab);
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _addPlan(ProviderSubscriptionsController controller) async {
    if (!controller.hasZone) {
      if (await ProviderSubscriptionsController.askForZone()) await controller.loadZone();
      return;
    }
    final dynamic saved = await Get.to(() => const AddEditProviderPlanScreen());
    if (saved == true) await controller.loadPlans();
  }

  Future<void> _editPlan(ProviderSubscriptionsController controller, ProviderSubscriptionPlanModel plan) async {
    final dynamic saved = await Get.to(() => const AddEditProviderPlanScreen(), arguments: {'plan': plan});
    if (saved == true) await controller.loadPlans();
  }

  Future<void> _deletePlan(ProviderSubscriptionsController controller, ProviderSubscriptionPlanModel plan) async {
    final bool ok = await DsDialog.confirm(
      title: 'Delete this plan?'.tr,
      message: 'Clients who already subscribed keep their subscription until it ends.'.tr,
      confirmLabel: 'Delete'.tr,
      destructive: true,
    );
    if (ok) await controller.delete(plan);
  }

  @override
  Widget build(BuildContext context) {
    // Subscribes the page to theme changes.
    Provider.of<DarkThemeProvider>(context);
    return GetX<ProviderSubscriptionsController>(
      init: ProviderSubscriptionsController(),
      builder: (controller) {
        // Every observable is read here, where this GetX tracks it.
        final bool loading = controller.isLoading.value;
        final List<ProviderSubscriptionPlanModel> plans = controller.plans.toList();
        final List<ProviderSubscriptionModel> subscriptions = controller.subscriptions.toList();
        final List<ProviderSubscriptionPaymentModel> payments = controller.payments.toList();
        final Map<String, int> counts = Map<String, int>.of(controller.activeCounts);
        final bool countsKnown = !controller.subscriptionsFailed.value;
        final bool hasZone = controller.hasZone;
        final bool plansFailed = controller.plansFailed.value;
        final bool subscriptionsFailed = controller.subscriptionsFailed.value;
        final bool paymentsFailed = controller.paymentsFailed.value;

        return DsScaffold(
          maxContentWidth: null,
          body: Column(
            children: [
              DsTabBar(controller: _tabs, tabs: ['Plans'.tr, 'Subscribers'.tr, 'Payments'.tr]),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    _Tab(
                      loading: loading,
                      failed: plansFailed,
                      onRefresh: controller.load,
                      header: hasZone
                          ? null
                          : DsInlineAlert(
                              tone: DsTone.warning,
                              title: 'Choose your management zone'.tr,
                              message: 'Your plans are sold in your management zone, in its currency. Choose it on your profile before you create a plan.'.tr,
                              actionLabel: 'Edit Profile'.tr,
                              onAction: () async {
                                await ProviderSubscriptionsController.openProfile();
                                await controller.loadZone();
                              },
                            ),
                      empty: DsEmptyState(
                        icon: Icons.card_membership_outlined,
                        title: 'No subscription plans yet'.tr,
                        message: 'Create a monthly or annual plan for your clients. Only enabled plans are offered to them.'.tr,
                        compact: true,
                      ),
                      children: [
                        for (final ProviderSubscriptionPlanModel plan in plans)
                          _PlanCard(
                            plan: plan,
                            activeCount: countsKnown ? (counts[plan.id] ?? 0) : null,
                            onEdit: () => _editPlan(controller, plan),
                            onDelete: () => _deletePlan(controller, plan),
                            onToggle: (value) => controller.setEnabled(plan, value),
                          ),
                      ],
                    ),
                    _Tab(
                      loading: loading,
                      failed: subscriptionsFailed,
                      onRefresh: controller.load,
                      empty: DsEmptyState(
                        icon: Icons.group_outlined,
                        title: 'No subscribers yet'.tr,
                        message: 'Clients who subscribe to your plans appear here.'.tr,
                        compact: true,
                      ),
                      children: [for (final ProviderSubscriptionModel subscription in subscriptions) _SubscriberCard(subscription: subscription)],
                    ),
                    _Tab(
                      loading: loading,
                      failed: paymentsFailed,
                      onRefresh: controller.load,
                      empty: DsEmptyState(
                        icon: Icons.payments_outlined,
                        title: 'No payments yet'.tr,
                        message: 'What your clients pay for your plans appears here, with the commission and your earning.'.tr,
                        compact: true,
                      ),
                      children: [for (final ProviderSubscriptionPaymentModel payment in payments) _PaymentCard(payment: payment)],
                    ),
                  ],
                ),
              ),
            ],
          ),
          floatingActionButton: _tabs.index == 0 && !loading
              ? FloatingActionButton.extended(
                  onPressed: () => _addPlan(controller),
                  icon: const Icon(Icons.add_rounded),
                  label: Text('Add plan'.tr),
                )
              : null,
        );
      },
    );
  }
}

/// One tab: a skeleton while loading, a retry when its list could not be
/// read, else [header] (if any) and the cards, or [empty]; pull to refresh.
class _Tab extends StatelessWidget {
  final bool loading;
  final bool failed;
  final Future<void> Function() onRefresh;
  final Widget? header;
  final Widget empty;
  final List<Widget> children;

  const _Tab({required this.loading, required this.failed, required this.onRefresh, this.header, required this.empty, required this.children});

  @override
  Widget build(BuildContext context) {
    if (loading) return const DsSkeletonList(itemCount: 4);
    if (failed) return DsErrorState(onRetry: onRefresh);
    final DsLayout l = context.dsLayout;
    return RefreshIndicator(
      color: context.dsColors.brand,
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.md, l.gutter, DsSpace.huge + DsSpace.xxl),
        children: [
          if (header != null) DsResponsive(child: Padding(padding: const EdgeInsets.only(bottom: DsSpace.lg), child: header)),
          if (children.isEmpty)
            Padding(padding: const EdgeInsets.only(top: DsSpace.xxl), child: empty)
          else
            for (int i = 0; i < children.length; i++)
              DsFadeSlideIn(
                index: i,
                child: DsResponsive(child: Padding(padding: const EdgeInsets.only(bottom: DsSpace.md), child: children[i])),
              ),
        ],
      ),
    );
  }
}

/// A plan: photo, title, price per period, active subscribers and what the
/// client gets; edit, delete, and the switch that offers it to clients.
class _PlanCard extends StatelessWidget {
  final ProviderSubscriptionPlanModel plan;

  /// Null when the subscribers could not be read.
  final int? activeCount;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onToggle;

  const _PlanCard({required this.plan, required this.activeCount, required this.onEdit, required this.onDelete, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final String price = '${ProviderSubscriptionsController.money(num.tryParse(plan.price) ?? 0, plan.regionId)} / ${ProviderSubscriptionsController.periodLabel(plan.expiryDay)}';
    return DsCard.outlined(
      padding: EdgeInsets.zero,
      onTap: onEdit,
      semanticLabel: plan.title,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.xs, DsSpace.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedOpacity(
                  duration: DsMotion.of(context, DsMotion.base),
                  opacity: plan.isEnable ? 1 : 0.45,
                  child: DsImage(url: plan.photo, width: 72, height: 72, errorIcon: Icons.card_membership_outlined),
                ),
                const DsGap(DsSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(plan.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                      const DsGap(DsSpace.xs),
                      DsBadge(label: price, tone: DsTone.brand, icon: Icons.sell_outlined),
                      if (activeCount != null) _Line(icon: Icons.group_outlined, text: ProviderSubscriptionsController.subscribersLabel(activeCount!), color: c.brandStrong),
                      for (final String point in plan.planPoints) _Line(icon: Icons.check_circle_outline_rounded, text: point, color: c.textSecondary),
                    ],
                  ),
                ),
                Column(
                  children: [
                    DsIconButton(icon: Icons.edit_outlined, semanticLabel: 'Edit'.tr, onPressed: onEdit),
                    DsIconButton(icon: Icons.delete_outline_rounded, semanticLabel: 'Delete'.tr, color: c.dangerStrong, onPressed: onDelete),
                  ],
                ),
              ],
            ),
          ),
          Container(
            color: c.surfaceAlt,
            padding: const EdgeInsetsDirectional.fromSTEB(DsSpace.lg, DsSpace.xs, DsSpace.sm, DsSpace.xs),
            child: Row(
              children: [
                DsStatusChip(label: plan.isEnable ? 'Enabled'.tr : 'Disabled'.tr, tone: plan.isEnable ? DsTone.success : DsTone.neutral),
                const Spacer(),
                Switch.adaptive(value: plan.isEnable, onChanged: onToggle),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A client's subscription: who, the plan as bought, start, expiry and status
/// (a passed expiry date reads Expired).
class _SubscriberCard extends StatelessWidget {
  final ProviderSubscriptionModel subscription;

  const _SubscriberCard({required this.subscription});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final String status = subscription.statusAt(DateTime.now());
    final ProviderSubscriptionPlanModel? plan = subscription.plan;
    final String regionId = subscription.regionId.isNotEmpty ? subscription.regionId : (plan?.regionId ?? '');
    return DsCard.outlined(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: _ClientName(customerId: subscription.customerId)),
              const DsGap(DsSpace.sm),
              DsStatusChip(label: ProviderSubscriptionsController.statusLabel(status), tone: ProviderSubscriptionsController.statusTone(status)),
            ],
          ),
          const DsGap(DsSpace.md),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
            decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brMd),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _LabelValue(label: 'Plan'.tr, value: (plan?.title ?? '').isEmpty ? '-' : plan!.title),
                if (plan != null && plan.price.isNotEmpty)
                  _LabelValue(
                    label: 'Price'.tr,
                    value: '${ProviderSubscriptionsController.money(num.tryParse(plan.price) ?? 0, regionId)} / ${ProviderSubscriptionsController.periodLabel(plan.expiryDay)}',
                  ),
                _LabelValue(label: 'Start date'.tr, value: subscription.startDate == null ? '-' : timestampToDate(subscription.startDate!)),
                _LabelValue(
                  label: 'Expiry date'.tr,
                  value: subscription.expiryDate == null ? '-' : timestampToDate(subscription.expiryDate!),
                  valueColor: status == ProviderSubscriptionModel.expired ? c.dangerStrong : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A client's payment: what they paid, the platform's commission and what the
/// provider earned ("In wallet" once credited), the method and the date, as
/// the website's server recorded them.
class _PaymentCard extends StatelessWidget {
  final ProviderSubscriptionPaymentModel payment;

  const _PaymentCard({required this.payment});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    String money(num amount) => ProviderSubscriptionsController.money(amount, payment.regionId);
    return DsCard.outlined(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: _ClientName(customerId: payment.customerId)),
              const DsGap(DsSpace.sm),
              Text(money(payment.amount), style: t.titleSm.tabular.withColor(c.textPrimary)),
            ],
          ),
          const DsGap(DsSpace.md),
          Divider(height: 1, thickness: 1, color: c.divider),
          const DsGap(DsSpace.sm),
          _LabelValue(label: 'Plan'.tr, value: payment.planTitle.isEmpty ? '-' : payment.planTitle),
          _LabelValue(label: 'Amount'.tr, value: money(payment.amount)),
          _LabelValue(label: 'Admin commission'.tr, value: '- ${money(payment.adminCommission)}', valueColor: c.textSecondary),
          _LabelValue(
            label: 'Your earning'.tr,
            value: money(payment.earning),
            valueColor: c.successStrong,
            badge: payment.walletCredited ? DsBadge(label: 'In wallet'.tr, tone: DsTone.success, icon: Icons.account_balance_wallet_outlined, small: true) : null,
          ),
          _LabelValue(label: 'Payment method'.tr, value: ProviderSubscriptionsController.paymentMethodLabel(payment.paymentMethod)),
          _LabelValue(label: 'Date'.tr, value: payment.createdAt == null ? '-' : timestampToDateTime(payment.createdAt!)),
        ],
      ),
    );
  }
}

/// The client's name, read once per client
/// ([ProviderSubscriptionService.clientName]).
class _ClientName extends StatefulWidget {
  final String customerId;

  const _ClientName({required this.customerId});

  @override
  State<_ClientName> createState() => _ClientNameState();
}

class _ClientNameState extends State<_ClientName> {
  late Future<String?> _name = ProviderSubscriptionService.clientName(widget.customerId);

  @override
  void didUpdateWidget(_ClientName oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId) _name = ProviderSubscriptionService.clientName(widget.customerId);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return FutureBuilder<String?>(
      future: _name,
      initialData: ProviderSubscriptionService.knownClientName(widget.customerId),
      builder: (context, snapshot) {
        final String? name = snapshot.data;
        final bool waiting = name == null && snapshot.connectionState != ConnectionState.done;
        return Row(
          children: [
            DsAvatar(name: name, size: 40),
            const DsGap(DsSpace.md),
            Expanded(
              child: waiting
                  ? Align(alignment: AlignmentDirectional.centerStart, child: DsShimmer(child: DsSkeleton.line(width: 120, height: 14)))
                  : Text(name ?? 'Unknown client'.tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm),
            ),
          ],
        );
      },
    );
  }
}

/// One "label ... value" line of a card, with an optional badge before the value.
class _LabelValue extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final Widget? badge;

  const _LabelValue({required this.label, required this.value, this.valueColor, this.badge});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: Text(label, style: t.bodySm.withColor(c.textSecondary))),
          const DsGap(DsSpace.md),
          if (badge != null) ...[badge!, const DsGap(DsSpace.sm)],
          Flexible(
            child: Text(value, textAlign: TextAlign.end, style: t.bodyStrong.tabular.withColor(valueColor ?? c.textPrimary)),
          ),
        ],
      ),
    );
  }
}

/// A small icon and one line of text under a plan's title.
class _Line extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;

  const _Line({required this.icon, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 14, color: color)),
          const DsGap(6),
          Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.dsText.caption.withColor(color))),
        ],
      ),
    );
  }
}
