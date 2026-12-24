import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/models/vendor_subscription_model.dart';
import 'package:customer/screen_ui/location_enable_screens/address_list_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/screen_ui/subscriptions/my_store_subscriptions_screen.dart';
import 'package:customer/screen_ui/subscriptions/one_plan_widgets.dart';
import 'package:customer/screen_ui/subscriptions/subscription_ui.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/network_image_widget.dart';
import 'package:customer/utils/one_plan_rule.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/store_subscription_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

/// Human text for a plan's schedule ("Daily · Mon - Sat · 07:00 - 09:00").
String storePlanScheduleText(VendorSubscriptionPlanModel plan) {
  final parts = <String>[];
  if (plan.frequency == VendorSubscriptionPlanModel.frequencyDaily) parts.add("Daily".tr);
  if (plan.frequency == VendorSubscriptionPlanModel.frequencyWeekly) parts.add("Weekly".tr);
  final days = plan.effectiveDeliveryDays;
  if (days.length == 7) {
    parts.add("Every day".tr);
  } else if (days.isNotEmpty) {
    parts.add(days.map((d) => storePlanDayName(d, short: true)).join(', '));
  }
  if (plan.timeSlot?.isSet == true) parts.add(plan.timeSlot!.label);
  return parts.join('  ·  ');
}

/// A stored delivery day ("Monday") in the app's language: "Mon" / "lun." /
/// "الاثنين" when [short], else "Monday" / "lundi". intl follows the app's
/// language (LocalizationService.followInIntl). They were English, 23 Dec 2026.
String storePlanDayName(String day, {bool short = false}) {
  final int i = VendorSubscriptionPlanModel.weekdays.indexOf(day);
  if (i < 0) return day.tr;
  final DateTime date = DateTime(2024, 1, 1).add(Duration(days: i)); // 1 January 2024 was a Monday
  return (short ? DateFormat.E() : DateFormat.EEEE()).format(date);
}

String storePlanItemsText(VendorSubscriptionPlanModel plan) => plan.items.map((i) => "${i.name} × ${i.quantity ?? '1'}").join(', ');

/// `plan_points` - what the customer is buying, one ticked line each
/// (APP-SPEC-WEB.md §11: "Plan points are listed, so the customer sees what
/// they are buying").
class StorePlanPoints extends StatelessWidget {
  final List<String> points;
  final int? maxLines;

  const StorePlanPoints({super.key, required this.points, this.maxLines});

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) return const SizedBox();
    final c = context.dsColors;
    final t = context.dsText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final point in points)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.xxs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.check_circle_rounded, size: 14, color: c.successStrong)),
                const DsGap(DsSpace.xs),
                Expanded(child: Text(point, maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis, style: t.bodySm)),
              ],
            ),
          ),
      ],
    );
  }
}

/// A store's plan, tapped on the store's page or "Subscribe again" in My
/// subscriptions: its details and "coming soon" while paying in the app waits
/// for the server's API (StorePlanPay, 23 Dec 2026: the phone no longer
/// records a purchase, APP-SPEC-STORE-PLANS-STORE-PAID 4.1); else the
/// subscribe screen.
void openStorePlan(VendorSubscriptionPlanModel plan, VendorModel vendor) {
  if (!StorePlanPay.available) {
    showStorePlanSheet(plan, vendor);
    return;
  }
  Get.to(() => StoreSubscribeScreen(plan: plan, vendor: vendor));
}

/// The plan, with "coming soon" in place of paying. For anyone, guests too:
/// nothing is bought. Nothing is written and nothing is charged.
Future<void> showStorePlanSheet(VendorSubscriptionPlanModel plan, VendorModel vendor) => DsBottomSheet.show<void>(
      title: (plan.title ?? '').isEmpty ? '-' : plan.title!,
      child: StorePlanDetails(
        plan: plan,
        vendor: vendor,
        footer: DsInlineAlert(tone: DsTone.info, icon: Icons.schedule_rounded, message: StorePlanPay.comingSoon.tr),
      ),
      actions: Builder(builder: (context) => DsButton.secondary(label: "Close".tr, expand: true, onPressed: () => Navigator.of(context).maybePop())),
    );

/// What the customer is offered: price and period, description, what it
/// includes, the store, the validity and the deliveries, then [footer].
class StorePlanDetails extends StatelessWidget {
  final VendorSubscriptionPlanModel plan;
  final VendorModel vendor;
  final Widget? footer;

  const StorePlanDetails({super.key, required this.plan, required this.vendor, this.footer});

  @override
  Widget build(BuildContext context) {
    final currency = RegionService.currencyForVendor(vendor);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SubUi.price(context, StoreSubscriptionService.priceWithPeriod(plan, currency)),
        if ((plan.description ?? '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.sm), child: SubUi.body(context, plan.description!)),
        if (plan.planPoints.isNotEmpty) ...[const DsGap(DsSpace.md), StorePlanPoints(points: plan.planPoints)],
        const DsGap(DsSpace.md),
        SubUi.row(context, "Store".tr, vendor.title ?? '-', valueTrailing: StoreVerifiedBadge(vendor: vendor)),
        SubUi.row(context, "Validity".tr, StoreSubscriptionService.periodLabel(plan.expiryDay).tr),
        if (plan.items.isNotEmpty) SubUi.row(context, "Each delivery".tr, storePlanItemsText(plan)),
        if (plan.hasSchedule) SubUi.row(context, "Delivery days".tr, storePlanScheduleText(plan)),
        if (footer != null) ...[const DsGap(DsSpace.md), footer!],
      ],
    );
  }
}

/// Store page section (spec 4.7 / 7.9): the store's enabled subscription
/// plans. Renders nothing when the store sells none (and the customer has
/// no active plan there).
///
/// APP-SPEC-114-2 (23 Dec 2026): one active plan per store at a time: the
/// box "Your plan with this store", "Your current plan" (disabled) on it, and
/// no buy button on the store's other plans until it ends.
///
/// Archetype **A — rail**: a horizontal card rail under a DS section header.
class StorePlansSection extends StatefulWidget {
  final VendorModel vendor;

  const StorePlansSection({super.key, required this.vendor});

  @override
  State<StorePlansSection> createState() => _StorePlansSectionState();
}

class _StorePlansSectionState extends State<StorePlansSection> {
  List<VendorSubscriptionPlanModel> _plans = [];

  /// The signed-in customer's store subscriptions; none for a guest.
  List<VendorSubscriptionModel> _mine = const [];

  OnePlanRule get _rule => OnePlanRule.forStore(_mine, widget.vendor.id ?? '', now: DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final plans = await StoreSubscriptionService.plansForStore(widget.vendor.id ?? '');
      if (mounted) setState(() => _plans = plans);
    } catch (_) {}
    if (Constant.userModel == null) return;
    try {
      final mine = await StoreSubscriptionService.mySubscriptions();
      if (mounted) setState(() => _mine = mine);
    } catch (_) {
      // Not read: the cards offer the plans; the server refuses a second
      // active plan of this store (APP-SPEC-114-2 section 5).
    }
  }

  @override
  Widget build(BuildContext context) {
    final OnePlanRule rule = _rule;
    if (_plans.isEmpty && !rule.hasActive) return const SizedBox();
    final c = context.dsColors;
    final t = context.dsText;
    final currency = RegionService.currencyForVendor(widget.vendor);
    String offeredTitle(String planId) => _plans.firstWhereOrNull((p) => p.id == planId)?.title ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DsSectionHeader(title: "Subscriptions".tr, icon: Icons.event_repeat_rounded, subtitle: "Get it delivered again and again.".tr),
        OnePlanBox(rule: rule, title: "Your plan with this store", titleOf: offeredTitle),
        if (_plans.isNotEmpty)
        SizedBox(
          height: 248,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: DsSpace.xs),
            itemCount: _plans.length,
            separatorBuilder: (context, index) => const DsGap(DsSpace.md),
            itemBuilder: (context, index) {
              final plan = _plans[index];
              final OnePlanOffer offer = rule.offerFor(plan.id ?? '');
              return DsFadeSlideIn(
                index: index,
                offset: const Offset(16, 0),
                child: SizedBox(
                  width: 254,
                  child: DsCard.outlined(
                    padding: const EdgeInsets.all(DsSpace.md),
                    onTap: offer == OnePlanOffer.buy ? () => openStorePlan(plan, widget.vendor) : null,
                    semanticLabel: plan.title ?? '-',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            DsIconWell(icon: Icons.event_repeat_rounded, tone: DsTone.brand, size: 36),
                            const DsGap(DsSpace.sm),
                            Expanded(child: Text(plan.title ?? '-', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm)),
                          ],
                        ),
                        const DsGap(DsSpace.sm),
                        SubUi.price(context, StoreSubscriptionService.priceWithPeriod(plan, currency)),
                        if (offer == OnePlanOffer.current) ...[const DsGap(DsSpace.xs), DsStatusChip(label: "Current plan".tr, tone: DsTone.success)],
                        const DsGap(DsSpace.xs),
                        if (plan.planPoints.isNotEmpty) StorePlanPoints(points: plan.planPoints.take(offer == OnePlanOffer.buy ? 2 : 1).toList(), maxLines: 1),
                        if (plan.planPoints.isEmpty && plan.items.isNotEmpty) Text(storePlanItemsText(plan), maxLines: offer == OnePlanOffer.buy ? 2 : 1, overflow: TextOverflow.ellipsis, style: t.bodySm),
                        if (plan.hasSchedule && offer == OnePlanOffer.buy)
                          Padding(
                            padding: const EdgeInsets.only(top: DsSpace.xxs),
                            child: Row(
                              children: [
                                Icon(Icons.schedule_rounded, size: 14, color: c.textMuted),
                                const DsGap(DsSpace.xs),
                                Expanded(child: Text(storePlanScheduleText(plan), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption)),
                              ],
                            ),
                          ),
                        const Spacer(),
                        switch (offer) {
                          OnePlanOffer.buy => Row(
                              children: [
                                Text("Subscribe".tr, style: t.label.withColor(c.brandStrong)),
                                const DsGap(DsSpace.xs),
                                Icon(Icons.arrow_forward_rounded, size: 16, color: c.brandStrong),
                              ],
                            ),
                          OnePlanOffer.current => const CurrentPlanButton(),
                          OnePlanOffer.wait => OnePlanWaitNote(rule: rule),
                        },
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Plan details, delivery address and start date, then payment.
///
/// Opened only once the server's API is wired (StorePlanPay.available): the
/// server records the purchase and moves the money (APP-SPEC-STORE-PLANS-
/// STORE-PAID 4.1, 5); the app never writes it. No early renewal any more
/// (APP-SPEC-114-2 section 4): the server refuses a plan of a store while one
/// of its plans is active.
///
/// Archetype **E — booking wizard**: plan summary, then the two choices the
/// customer makes (address, start date) as picker rows, with Continue in a
/// sticky bar.
class StoreSubscribeScreen extends StatefulWidget {
  final VendorSubscriptionPlanModel plan;
  final VendorModel vendor;

  const StoreSubscribeScreen({super.key, required this.plan, required this.vendor});

  @override
  State<StoreSubscribeScreen> createState() => _StoreSubscribeScreenState();
}

class _StoreSubscribeScreenState extends State<StoreSubscribeScreen> {
  ShippingAddress? _address;
  late DateTime _start;
  bool _paying = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _start = DateTime(now.year, now.month, now.day + 1);
    final selected = Constant.selectedLocation;
    if ((selected.address ?? '').isNotEmpty || selected.location != null) _address = selected;
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _pickAddress() async {
    final value = await Get.to(const AddressListScreen());
    if (value is ShippingAddress) setState(() => _address = value);
  }

  Future<void> _pickDate() async {
    final first = _today;
    final initial = _start.isBefore(first) ? first : _start;
    final picked = await showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: DateTime(initial.year + 1, initial.month, initial.day));
    if (picked != null) setState(() => _start = picked);
  }

  /// Hands the plan, the address and the start date to the server's API
  /// (StorePlanPay.start), which checks the plan (on, its price), the
  /// one-plan rule, takes the payment and records it; the app shows its
  /// answer and writes nothing.
  Future<void> _pay() async {
    if (_paying) return;
    if (Constant.userModel == null) {
      ShowToastDialog.showToast("Please log in to subscribe".tr);
      return;
    }
    if (_address == null) {
      ShowToastDialog.showToast("Please select a delivery address".tr);
      return;
    }
    setState(() => _paying = true);
    Map<String, dynamic>? answer;
    try {
      answer = await StorePlanPay.start(plan: widget.plan, vendor: widget.vendor, address: _address!, startDate: _start.isBefore(_today) ? _today : _start);
    } catch (e) {
      debugPrint('store plan: not paid: ${e.runtimeType}');
      answer = null;
    }
    if (!mounted) return;
    setState(() => _paying = false);
    if (answer?['state'] == 'completed') {
      ShowToastDialog.showToast("Subscribed successfully".tr);
      Get.off(() => const MyStoreSubscriptionsScreen());
      return;
    }
    final String message = '${answer?['message'] ?? ''}'.trim();
    ShowToastDialog.showToast(message.isNotEmpty ? message : "Payment not confirmed".tr);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final plan = widget.plan;
    final currency = RegionService.currencyForVendor(widget.vendor);
    final DateTime? end = plan.expiryDays > 0 ? _start.add(Duration(days: plan.expiryDays)) : null;
    return DsScaffold(
      title: "Subscribe".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        child: DsButton.primary(
          label: "Continue to payment".tr,
          size: DsButtonSize.lg,
          expand: true,
          icon: Icons.arrow_forward_rounded,
          loading: _paying,
          onPressed: _paying ? null : _pay,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: DsFadeSlideIn.stagger([
          if ((plan.photo ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.md),
              child: ClipRRect(borderRadius: DsRadius.brLg, child: NetworkImageWidget(imageUrl: plan.photo!, height: 170, width: double.infinity, fit: BoxFit.cover)),
            ),
          SubUi.card(
            context,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: SubUi.title(context, plan.title ?? '-')),
                    const DsGap(DsSpace.sm),
                    SubUi.price(context, StoreSubscriptionService.priceWithPeriod(plan, currency)),
                  ],
                ),
                if ((plan.description ?? '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.xs), child: SubUi.body(context, plan.description!)),
                if (plan.planPoints.isNotEmpty) ...[
                  const DsGap(DsSpace.md),
                  StorePlanPoints(points: plan.planPoints),
                ],
                const DsGap(DsSpace.md),
                SubUi.row(context, "Store".tr, widget.vendor.title ?? '-', valueTrailing: StoreVerifiedBadge(vendor: widget.vendor)),
                SubUi.row(context, "Validity".tr, StoreSubscriptionService.periodLabel(plan.expiryDay).tr),
                if (plan.items.isNotEmpty) SubUi.row(context, "Each delivery".tr, storePlanItemsText(plan)),
                if (plan.frequency != null) SubUi.row(context, "Frequency".tr, plan.frequency == VendorSubscriptionPlanModel.frequencyDaily ? "Daily".tr : "Weekly".tr),
                if (plan.effectiveDeliveryDays.isNotEmpty) SubUi.row(context, "Delivery days".tr, plan.effectiveDeliveryDays.map(storePlanDayName).join(', ')),
                if (plan.timeSlot?.isSet == true) SubUi.row(context, "Time slot".tr, plan.timeSlot!.label),
              ],
            ),
          ),
          SubUi.heading(context, "Delivery address".tr, icon: Icons.location_on_outlined),
          _PickerRow(
            icon: Icons.location_on_outlined,
            text: _address == null ? "Select a delivery address".tr : _address!.getFullAddress(),
            placeholder: _address == null,
            onTap: _pickAddress,
          ),
          SubUi.heading(context, "Start date".tr, icon: Icons.calendar_month_outlined),
          _PickerRow(
            icon: Icons.calendar_month_outlined,
            text: "${onePlanDay(_start)}${end == null ? '' : "  →  ${onePlanDay(end)}"}",
            onTap: _pickDate,
          ),
          const DsGap(DsSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 16, color: c.textMuted),
              const DsGap(DsSpace.sm),
              Expanded(
                child: Text(
                  "Payment is for one period. You can buy a plan of this store again once it ends. You can pause, skip a day or cancel from Profile > My subscriptions.".tr,
                  style: t.caption,
                ),
              ),
            ],
          ),
        ]),
      ),
    );
  }
}

/// Tappable address / date row.
class _PickerRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool placeholder;
  final VoidCallback onTap;

  const _PickerRow({required this.icon, required this.text, required this.onTap, this.placeholder = false});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: onTap,
      semanticLabel: text,
      child: Row(
        children: [
          DsIconWell(icon: icon, tone: DsTone.brand, size: 40),
          const DsGap(DsSpace.md),
          Expanded(child: Text(text, style: placeholder ? t.bodySecondary : t.bodyStrong)),
          const DsGap(DsSpace.sm),
          Icon(Icons.keyboard_arrow_right_rounded, color: c.textMuted),
        ],
      ),
    );
  }
}
