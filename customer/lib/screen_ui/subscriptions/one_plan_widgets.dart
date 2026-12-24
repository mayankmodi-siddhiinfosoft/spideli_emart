import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:customer/constant/constant.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/one_plan_rule.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// APP-SPEC-114-2 (one active plan at a time, 23 Dec 2026), section 3: what
// the plans of a provider (its page, its services' pages) and of a store
// (its page) show while the customer has an active plan there.

/// A day as the subscription screens show it ("Jan 22, 2027").
String onePlanDay(DateTime d) => Constant.timestampToDate(Timestamp.fromDate(d));

/// Spec 3.3: why another plan of this provider or store cannot be bought
/// now (a translated text).
String onePlanWaitText(OnePlanRule rule) {
  final DateTime? until = rule.until;
  if (until == null) return "You already have an active plan here. It does not end.".tr;
  return "You already have an active plan here. You can buy another one after @date.".trParams({'date': onePlanDay(until)});
}

/// Spec 3.1: the box "Your plan with this provider" (or "...with this
/// store", [title]): the title and end date of each active plan. Nothing
/// without one.
class OnePlanBox extends StatelessWidget {
  final OnePlanRule rule;

  /// "Your plan with this provider" or "Your plan with this store" (a
  /// translation key).
  final String title;

  /// The title of a plan whose subscription has none (the plan as offered).
  final String Function(String planId)? titleOf;

  const OnePlanBox({super.key, required this.rule, required this.title, this.titleOf});

  @override
  Widget build(BuildContext context) {
    if (!rule.hasActive) return const SizedBox.shrink();
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.md),
      child: DsCard.tinted(
        tone: DsTone.success,
        padding: const EdgeInsets.all(DsSpace.md),
        semanticLabel: title.tr,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DsIconWell(icon: Icons.verified_outlined, tone: DsTone.success, size: 36),
            const DsGap(DsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title.tr, style: t.label),
                  for (final ActivePlan p in rule.active) ...[
                    const DsGap(DsSpace.xs),
                    Text(_title(p), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                    Text(p.expiry == null ? "Never expires".tr : "Valid until @date".trParams({'date': onePlanDay(p.expiry!)}), style: t.caption.tabular),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _title(ActivePlan p) {
    if (p.title.trim().isNotEmpty) return p.title.trim();
    final String offered = (titleOf?.call(p.planId) ?? '').trim();
    return offered.isEmpty ? '-' : offered;
  }
}

/// Spec 3.2: the active plan's button, "Your current plan", disabled.
class CurrentPlanButton extends StatelessWidget {
  const CurrentPlanButton({super.key});

  @override
  Widget build(BuildContext context) =>
      DsButton.tonal(label: "Your current plan".tr, icon: Icons.check_circle_outline_rounded, size: DsButtonSize.sm, expand: true, onPressed: null);
}

/// Spec 3.3: in place of the buy button on the provider's or store's other
/// plans.
class OnePlanWaitNote extends StatelessWidget {
  final OnePlanRule rule;

  const OnePlanWaitNote({super.key, required this.rule});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Icons.info_outline_rounded, size: 14, color: c.textMuted)),
        const DsGap(DsSpace.xs),
        Expanded(child: Text(onePlanWaitText(rule), maxLines: 4, overflow: TextOverflow.ellipsis, style: t.caption)),
      ],
    );
  }
}
