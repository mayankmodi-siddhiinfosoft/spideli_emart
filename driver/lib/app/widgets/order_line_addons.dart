import 'package:driver/app/widgets/order_ui.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/models/cart_product_model.dart';
import 'package:driver/models/currency_model.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The add-ons of one order line, each with its OWN quantity (not the
/// product's), so the driver can check them at pickup and delivery.
///
/// With [showPrices] (order details) each add-on also shows its unit price and
/// subtotal under a header with their total; without it (the pickup / deliver
/// manifest) they are "name × qty" badges. A legacy line (no per-add-on
/// quantities) charged every add-on once per product unit, so each shows the
/// product's quantity and only the total is priced. Renders nothing for a line
/// without add-ons.
class OrderLineAddons extends StatelessWidget {
  final CartProductModel product;
  final CurrencyModel? currency;
  final bool showPrices;

  const OrderLineAddons({super.key, required this.product, this.currency, this.showPrices = true});

  @override
  Widget build(BuildContext context) {
    final List<CartAddon> lines = product.addonLines;
    if (lines.isEmpty) return const SizedBox.shrink();
    final c = context.dsColors;
    final t = context.dsText;

    if (!showPrices) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DsGap(DsSpace.md),
          Text("Addons".tr, style: t.labelSm),
          const DsGap(DsSpace.xs),
          Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.sm,
            children: [for (final CartAddon addon in lines) DsBadge(label: "${addon.name} × ${addon.quantity}", small: true)],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DsGap(DsSpace.md),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: Text("Addons".tr, style: t.labelSm)),
            const DsGap(DsSpace.md),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: OrderUi.valueColumnMin, maxWidth: OrderUi.valueColumnMax),
              child: Text(
                Constant.amountShow(currency: currency, amount: product.addonsTotal.toString()),
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyStrong.withColor(c.brandStrong).tabular,
              ),
            ),
          ],
        ),
        const DsGap(DsSpace.xs),
        for (final CartAddon addon in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DsBadge(label: "× ${addon.quantity}", small: true),
                const DsGap(DsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(addon.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySm),
                      if (product.hasAddonQuantities)
                        Text(
                          "${addon.quantity} × ${Constant.amountShow(currency: currency, amount: addon.price)}",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.caption.tabular,
                        ),
                    ],
                  ),
                ),
                if (product.hasAddonQuantities) ...[
                  const DsGap(DsSpace.sm),
                  Text(Constant.amountShow(currency: currency, amount: addon.subtotal.toString()), textAlign: TextAlign.end, style: t.bodySm.tabular),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
