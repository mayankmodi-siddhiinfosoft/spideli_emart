import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/cart_product_model.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/themes/ds/ds.dart';

/// The add-ons of one order line, so the store packs exactly what was
/// ordered: each add-on with its OWN quantity (not the product's), its unit
/// price and subtotal, under a header with their total.
///
/// A legacy line (no per-add-on quantities) charged every add-on once per
/// product unit, so each shows the product's quantity and only the total is
/// priced. Renders nothing for a line without add-ons.
class OrderLineAddons extends StatelessWidget {
  final CartProductModel product;
  final CurrencyModel? currency;

  const OrderLineAddons({super.key, required this.product, required this.currency});

  @override
  Widget build(BuildContext context) {
    final List<CartAddon> lines = product.addonLines;
    if (lines.isEmpty) return const SizedBox.shrink();
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text("Addons".tr.toUpperCase(), style: t.overline)),
              Text(Constant.amountShow(currency: currency, amount: product.addonsTotal.toString()), style: t.labelSm.tabular.copyWith(color: c.brandStrong)),
            ],
          ),
          const DsGap(DsSpace.xs),
          for (final CartAddon addon in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.xxs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: 1),
                    decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brPill, border: Border.all(color: c.border)),
                    child: Text("×${addon.quantity}", style: t.labelSm.tabular),
                  ),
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
                    Text(Constant.amountShow(currency: currency, amount: addon.subtotal.toString()), style: t.bodySm.tabular),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
