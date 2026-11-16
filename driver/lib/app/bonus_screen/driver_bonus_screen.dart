import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/driver_bonus_controller.dart';
import 'package:driver/models/currency_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/driver_bonus.dart';
import 'package:driver/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

/// Bonuses and level (client point 104): the driver's level, the targets of the
/// current week and month, and the periods that ended.
class DriverBonusScreen extends StatelessWidget {
  const DriverBonusScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetX<DriverBonusController>(
      init: DriverBonusController(),
      builder: (controller) {
        final CurrencyModel? currency = RegionService.currencyForRecord(controller.regionId);
        final List<DriverRuleProgress> rules = controller.progress.value.rules;
        final DateTime? updatedAt = controller.progress.value.updatedAt;
        return DsScaffold(
          title: "Bonuses".tr,
          body: DsAsync(
            isLoading: controller.isLoading.value,
            skeleton: const DsSkeletonList(itemCount: 4, carded: true),
            hasError: controller.loadFailed.value,
            error: DsErrorState(title: "Could not load your bonuses".tr, onRetry: controller.load),
            builder: (_) => RefreshIndicator(
              onRefresh: controller.load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(DsSpace.lg),
                children: [
                  _LevelCard(level: controller.level.value),
                  if (controller.paidToCompany.value) ...[
                    const DsGap(DsSpace.md),
                    DsInlineAlert(message: "Your bonuses are paid to your company.".tr),
                  ],
                  const DsGap(DsSpace.lg),
                  DsSectionHeader(title: "Current targets".tr),
                  const DsGap(DsSpace.sm),
                  if (rules.isEmpty)
                    DsEmptyState(icon: Icons.emoji_events_outlined, compact: true, title: "No bonus is running in your region right now".tr)
                  else ...[
                    for (final DriverRuleProgress rule in rules) ...[
                      _RuleCard(rule: rule, currency: currency),
                      const DsGap(DsSpace.md),
                    ],
                    if (updatedAt != null)
                      Text("Updated @date".trParams({'date': DateFormat('MMM dd, hh:mm a').format(updatedAt)}), style: context.dsText.caption),
                  ],
                  if (controller.results.isNotEmpty) ...[
                    const DsGap(DsSpace.xl),
                    DsSectionHeader(title: "Past results".tr),
                    const DsGap(DsSpace.sm),
                    for (final DriverBonusResult result in controller.results) ...[
                      _ResultRow(result: result),
                      const DsGap(DsSpace.sm),
                    ],
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The row of the side menu, with the driver's level. A store's own delivery
/// man and a company owner have none.
class DriverBonusTile extends StatelessWidget {
  const DriverBonusTile({super.key});

  static bool get isVisible {
    final UserModel? me = Constant.userModel;
    return DriverBonusRules.showsBonuses(vendorId: me?.vendorID, isOwner: me?.isOwner);
  }

  @override
  Widget build(BuildContext context) {
    return DsListTile(
      leadingIcon: Icons.emoji_events_outlined,
      leadingTone: DsTone.brand,
      title: "Bonuses".tr,
      trailing: DriverLevelBadge(level: DriverLevel.of(Constant.userModel?.driverLevel)),
      showChevron: true,
      onTap: () {
        Get.back();
        Get.to(() => const DriverBonusScreen());
      },
    );
  }
}

Color _levelColor(DriverLevel level) => switch (level) {
  DriverLevel.gold => const Color(0xFFB8860B),
  DriverLevel.silver => const Color(0xFF6B7A8F),
  DriverLevel.bronze => const Color(0xFFA9662A),
};

/// The level's name on its own colour.
class DriverLevelBadge extends StatelessWidget {
  final DriverLevel level;

  const DriverLevelBadge({super.key, required this.level});

  @override
  Widget build(BuildContext context) {
    final Color color = _levelColor(level);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: DsSpace.xxs),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(DsRadius.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.workspace_premium_rounded, size: 14, color: color),
          const DsGap(DsSpace.xxs),
          Text(level.label.tr, style: context.dsText.labelSm.withColor(color)),
        ],
      ),
    );
  }
}

class _LevelCard extends StatelessWidget {
  final DriverLevel level;

  const _LevelCard({required this.level});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final Color color = _levelColor(level);
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.14), shape: BoxShape.circle),
            child: Icon(Icons.workspace_premium_rounded, color: color),
          ),
          const DsGap(DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Your level".tr, style: t.caption),
                Text(level.label.tr, style: t.title.withColor(color)),
                const DsGap(DsSpace.xs),
                Text("Your level is set on the 1st of each month, from your trips, rating and cancellations of the month before.".tr, style: t.bodySm),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RuleCard extends StatelessWidget {
  final DriverRuleProgress rule;
  final CurrencyModel? currency;

  const _RuleCard({required this.rule, required this.currency});

  String _money(double value) => Constant.amountShow(currency: currency, amount: value.toString());

  /// A target or a count, in the rule's measure.
  String _measure(double value) => rule.byValue ? _money(value) : value.toInt().toString();

  String? get _notEligible => switch (rule.reason) {
    _ when rule.eligible => null,
    DriverBonusReasons.rating => "Your rating is below the minimum for this bonus.".tr,
    DriverBonusReasons.cancellation => "You cancelled too many trips for this bonus.".tr,
    DriverBonusReasons.level => "This bonus is for a higher level.".tr,
    _ => "You cannot earn this bonus at the moment.".tr,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final c = context.dsColors;
    final String? notEligible = _notEligible;
    final double? nextTarget = rule.nextTarget;
    final double? reached = rule.reachedBonus;
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(rule.name, style: t.titleSm)),
              const DsGap(DsSpace.sm),
              DsStatusChip(label: (rule.weekly ? "This week" : "This month").tr, tone: DsTone.brand),
            ],
          ),
          const DsGap(DsSpace.md),
          DsProgressBar(value: rule.ratio, tone: notEligible != null ? DsTone.neutral : (rule.allReached ? DsTone.success : DsTone.brand)),
          const DsGap(DsSpace.sm),
          if (rule.allReached)
            Text(
              reached == null ? "Highest target reached".tr : "Highest target reached: @amount".trParams({'amount': _money(reached)}),
              style: t.bodyStrong.withColor(c.tone(DsTone.success).strong),
            )
          else ...[
            Text(
              (rule.byValue ? "@done of @target" : "@done of @target trips").trParams({'done': _measure(rule.done), 'target': _measure(nextTarget!)}),
              style: t.bodyStrong,
            ),
            if (rule.nextBonus != null) Text("Reach this target to earn @amount".trParams({'amount': _money(rule.nextBonus!)}), style: t.bodySm),
            if (reached != null) Text("Already reached: @amount".trParams({'amount': _money(reached)}), style: t.bodySm),
          ],
          if (rule.tiers.length > 1) ...[
            const DsGap(DsSpace.md),
            Wrap(
              spacing: DsSpace.sm,
              runSpacing: DsSpace.xs,
              children: [
                for (final DriverBonusTier tier in rule.tiers)
                  DsBadge(
                    label: (rule.byValue ? "@target: @amount" : "@target trips: @amount").trParams({'target': _measure(tier.target), 'amount': _money(tier.bonus)}),
                    tone: rule.done >= tier.target ? DsTone.success : DsTone.neutral,
                  ),
              ],
            ),
          ],
          if (notEligible != null) ...[
            const DsGap(DsSpace.md),
            DsInlineAlert(tone: DsTone.warning, message: notEligible),
          ],
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  final DriverBonusResult result;

  const _ResultRow({required this.result});

  String get _period {
    final DriverBonusPeriod? period = DriverBonusPeriod.parse(result.periodKey);
    if (period == null) return result.periodKey;
    final int? month = period.month;
    return month != null
        ? "@month/@year".trParams({'month': month.toString().padLeft(2, '0'), 'year': '${period.year}'})
        : "Week @week, @year".trParams({'week': '${period.week}', 'year': '${period.year}'});
  }

  (String, DsTone) get _status => switch (result.status) {
    DriverBonusResult.paid => ("Paid".tr, DsTone.success),
    DriverBonusResult.capped => ("Reduced by the maximum".tr, DsTone.warning),
    DriverBonusResult.notEligible => ("Not eligible".tr, DsTone.danger),
    _ => ("Target not reached".tr, DsTone.neutral),
  };

  String? get _reason => switch (result.reason) {
    DriverBonusReasons.rating => "Your rating was below the minimum.".tr,
    DriverBonusReasons.cancellation => "You cancelled too many trips.".tr,
    DriverBonusReasons.level => "This bonus was for a higher level.".tr,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final c = context.dsColors;
    final CurrencyModel? currency = RegionService.currencyForRecord(result.regionId);
    final (String statusLabel, DsTone statusTone) = _status;
    final String? reason = _reason;
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(result.ruleName, style: t.bodyStrong)),
              if (result.credited) ...[
                const DsGap(DsSpace.sm),
                Text("+${Constant.amountShow(currency: currency, amount: result.bonus.toString())}", style: t.bodyStrong.withColor(c.tone(DsTone.success).strong)),
              ],
            ],
          ),
          const DsGap(DsSpace.xxs),
          Text(
            "$_period · ${"@count trips".trParams({'count': result.trips.toInt().toString()})} · ${Constant.amountShow(currency: currency, amount: result.value.toString())}",
            style: t.caption,
          ),
          const DsGap(DsSpace.xs),
          Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DsStatusChip(label: statusLabel, tone: statusTone),
              if (result.credited && result.paidToCompany) Text("Paid to your company".tr, style: t.caption),
              if (reason != null) Text(reason, style: t.caption),
            ],
          ),
        ],
      ),
    );
  }
}
