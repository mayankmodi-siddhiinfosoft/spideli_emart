import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/screen_ui/widgets/order_ui.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/rental_days.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Titled surface used by the rental confirmation and detail screens.
class RentalInfoCard extends StatelessWidget {
  final String? title;
  final IconData? icon;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;

  const RentalInfoCard({super.key, this.title, this.icon, required this.child, this.padding = const EdgeInsets.all(DsSpace.lg), this.margin});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsCard.outlined(
      padding: padding,
      margin: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Row(
              children: [
                if (icon != null) ...[Icon(icon, size: 16, color: c.brandStrong), const DsGap(DsSpace.sm)],
                Expanded(child: Text(title!.toUpperCase(), style: t.overline)),
              ],
            ),
            const DsGap(DsSpace.md),
          ],
          child,
        ],
      ),
    );
  }
}

/// One bill line. [emphasis] is the total row, [onTap] opens the tax details.
class RentalSummaryRow extends StatelessWidget {
  final String label;
  final String value;
  final bool emphasis;
  final bool underline;
  final DsTone? tone;
  final VoidCallback? onTap;

  const RentalSummaryRow({super.key, required this.label, required this.value, this.emphasis = false, this.underline = false, this.tone, this.onTap});

  @override
  Widget build(BuildContext context) {
    // Shared bill row / total row, so the rental bill lines up with the rest
    // of the app.
    if (emphasis) return OrderTotalRow(label: label, value: value, divider: false);
    return OrderMoneyRow(label: label, value: value, tone: tone, underline: underline, onTap: onTap);
  }
}

/// "By the day" (client point 112): a package, or a booking, by the day.
class RentalByDayBadge extends StatelessWidget {
  const RentalByDayBadge({super.key});

  @override
  Widget build(BuildContext context) => DsBadge(label: "By the day".tr, tone: DsTone.brand, icon: Icons.calendar_month_outlined, small: true);
}

/// A booking by the day, compact (booking list, checkout): the badge, the
/// days and the return date. Nothing for a booking by the hour.
class RentalDaysInfo extends StatelessWidget {
  final RentalOrderModel order;
  final EdgeInsetsGeometry padding;

  const RentalDaysInfo({super.key, required this.order, this.padding = const EdgeInsets.only(top: DsSpace.sm)});

  @override
  Widget build(BuildContext context) {
    if (!order.isDaily) return const SizedBox.shrink();
    final c = context.dsColors;
    final t = context.dsText;
    final DateTime? back = RentalDays.returnDateOf(order);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const RentalByDayBadge(),
              if (order.rentalDays != null) Text("${'Number of days'.tr}: ${order.rentalDays}", style: t.bodySm),
            ],
          ),
          if (back != null) ...[
            const DsGap(DsSpace.xxs),
            Row(
              children: [
                Icon(Icons.event_available_rounded, size: 13, color: c.textMuted),
                const DsGap(DsSpace.xs),
                Expanded(child: Text("${'Return date'.tr}: ${Constant.timestampToDateTime(Timestamp.fromDate(back))}", style: t.caption)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The customer's booking note, as plain text only (never HTML or rich
/// text). [maxLines] shortens it in lists.
class RentalNoteText extends StatelessWidget {
  final String note;
  final int? maxLines;

  const RentalNoteText({super.key, required this.note, this.maxLines});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.sticky_note_2_outlined, size: 14, color: c.textMuted)),
        const DsGap(DsSpace.xs),
        Expanded(
          child: Text(note, maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis, semanticsLabel: "${'Note'.tr}: $note", style: t.bodySm),
        ),
      ],
    );
  }
}

/// A "label → value" line of the rental package details.
class RentalDetailRow extends StatelessWidget {
  final String label;
  final String value;

  const RentalDetailRow({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return OrderMoneyRow(label: label, value: value, padding: const EdgeInsets.symmetric(vertical: DsSpace.sm));
  }
}

/// A payment gateway row inside the rental payment sheets.
class RentalPaymentRow extends StatelessWidget {
  final String image;
  final String name;
  final bool selected;
  final String? walletAmount;
  final VoidCallback onTap;

  const RentalPaymentRow({super.key, required this.image, required this.name, required this.selected, required this.onTap, this.walletAmount});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: InkWell(
        borderRadius: DsRadius.brMd,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: Colors.white, borderRadius: DsRadius.brSm, border: Border.all(color: c.border)),
                child: Padding(padding: EdgeInsets.all(name == "payFast" ? 0 : DsSpace.sm), child: Image.asset(image)),
              ),
              const DsGap(DsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(PaymentMethodLabel.of(name), textAlign: TextAlign.start, style: t.titleSm),
                    if (walletAmount != null) Text(walletAmount!, textAlign: TextAlign.start, style: t.bodyStrong.tabular.withColor(c.brandStrong)),
                  ],
                ),
              ),
              Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                size: 22,
                color: selected ? c.brand : c.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared chrome for the rental bottom sheets (grabber, title, close button).
class RentalSheetShell extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? footer;
  final bool showClose;

  const RentalSheetShell({super.key, required this.title, required this.child, this.footer, this.showClose = true});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Container(
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.lg),
      decoration: BoxDecoration(color: c.surfaceRaised, borderRadius: DsRadius.sheetTop),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(width: 40, height: 4, decoration: BoxDecoration(color: c.borderStrong, borderRadius: DsRadius.brPill)),
          ),
          const DsGap(DsSpace.md),
          Row(
            children: [
              Expanded(child: Text(title, style: t.title)),
              if (showClose)
                DsIconButton(
                  icon: Icons.close_rounded,
                  semanticLabel: "Close".tr,
                  onPressed: () => Get.back(),
                ),
            ],
          ),
          const DsGap(DsSpace.lg),
          Expanded(child: child),
          if (footer != null) ...[const DsGap(DsSpace.md), SafeArea(top: false, child: footer!)],
        ],
      ),
    );
  }
}
