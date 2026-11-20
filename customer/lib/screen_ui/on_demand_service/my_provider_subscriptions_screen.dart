import 'package:customer/constant/constant.dart';
import 'package:customer/models/provider_subscription_model.dart';
import 'package:customer/screen_ui/on_demand_service/provider_plans_section.dart';
import 'package:customer/screen_ui/subscriptions/store_plans_section.dart' show StorePlanPoints;
import 'package:customer/screen_ui/subscriptions/subscription_ui.dart';
import 'package:customer/service/provider_subscription_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Profile > My provider subscriptions (client point 114, spec 4.2.3): the
/// plans the customer bought from service providers, newest first: the plan
/// as bought, the provider, the period and the status. Read only: the
/// website's server writes them at purchase, and nothing is automatic (the
/// provider serves the subscriber).
///
/// Archetype **F — history**, as Store subscriptions.
class MyProviderSubscriptionsScreen extends StatefulWidget {
  const MyProviderSubscriptionsScreen({super.key});

  @override
  State<MyProviderSubscriptionsScreen> createState() => _MyProviderSubscriptionsScreenState();
}

class _MyProviderSubscriptionsScreenState extends State<MyProviderSubscriptionsScreen> {
  bool _loading = true;
  List<ProviderSubscription> _subs = const [];

  /// The providers' names, by id (each read once: ProviderSubscriptionService.providerName).
  final Map<String, String?> _names = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// [quiet]: a pull to refresh keeps the list on screen meanwhile.
  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _loading = true);
    try {
      // Each price is shown in the currency of the region it was paid in.
      await RegionService.ensureLoaded();
      final List<ProviderSubscription> subs = await ProviderSubscriptionService.mySubscriptions();
      for (final String id in {for (final s in subs) s.providerId}..remove('')) {
        _names[id] = await ProviderSubscriptionService.providerName(id);
      }
      _subs = subs;
    } catch (e) {
      debugPrint('provider subscription: list not read: ${e.runtimeType}');
      ShowToastDialog.showToast("Could not load this. Check your connection and try again.".tr);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final DateTime now = DateTime.now();
    return DsScaffold(
      title: "My provider subscriptions".tr,
      maxContentWidth: DsLayout.contentMax,
      body: DsAsync(
        isLoading: _loading,
        skeleton: const DsSkeletonList(itemCount: 3, leading: false, trailing: false),
        builder: (_) => RefreshIndicator(
          onRefresh: () => _load(quiet: true),
          color: c.brand,
          child: _subs.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(DsSpace.lg),
                  children: [
                    DsEmptyState(
                      icon: Icons.event_repeat_rounded,
                      title: "Subscriptions".tr,
                      message: "You have no provider subscriptions yet. Providers that offer them show their plans on their page.".tr,
                    ),
                  ],
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.xxxl),
                  children: [
                    for (var i = 0; i < _subs.length; i++) DsFadeSlideIn(index: i, child: _card(context, _subs[i], now)),
                  ],
                ),
        ),
      ),
    );
  }

  DsTone _tone(String status) => switch (status) {
        ProviderSubscription.active => DsTone.success,
        ProviderSubscription.cancelled => DsTone.danger,
        _ => DsTone.neutral,
      };

  Widget _chip(String status) => switch (status) {
        ProviderSubscription.active => DsStatusChip(label: "Active".tr, tone: DsTone.success, pulse: true),
        ProviderSubscription.expired => DsStatusChip(label: "Expired".tr, tone: DsTone.neutral),
        ProviderSubscription.cancelled => DsStatusChip(label: "Cancelled".tr, tone: DsTone.danger),
        _ => DsStatusChip(label: status.capitalizeFirst ?? status, tone: DsTone.neutral),
      };

  Widget _card(BuildContext context, ProviderSubscription s, DateTime now) {
    final c = context.dsColors;
    final t = context.dsText;
    final ProviderSubscriptionPlan? plan = s.plan;
    final String status = s.statusAt(now);
    final String provider = (_names[s.providerId] ?? '').trim();
    final String title = plan == null || plan.title.isEmpty ? '-' : plan.title;
    return SubUi.card(
      context,
      borderColor: status == ProviderSubscription.active ? c.tone(_tone(status)).main : null,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProviderPlanThumb(photo: plan?.photo ?? ''),
              const DsGap(DsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SubUi.title(context, title),
                    const DsGap(DsSpace.xxs),
                    Text(provider.isEmpty ? "Service provider".tr : provider, style: t.bodySm),
                  ],
                ),
              ),
              const DsGap(DsSpace.sm),
              _chip(status),
            ],
          ),
          const DsGap(DsSpace.md),
          DsDivider(spacing: DsSpace.xs),
          const DsGap(DsSpace.sm),
          // The plan as bought: a later change of the plan does not alter it.
          if (plan != null) SubUi.row(context, "Price".tr, providerPlanPriceWithPeriod(plan, regionId: s.priceRegionId)),
          SubUi.row(
            context,
            "Period".tr,
            "${s.startDate == null ? '-' : Constant.timestampToDate(s.startDate!)}  →  ${s.expiryDate == null ? '-' : Constant.timestampToDate(s.expiryDate!)}",
          ),
          if (plan != null && plan.planPoints.isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.sm), child: StorePlanPoints(points: plan.planPoints)),
        ],
      ),
    );
  }
}
