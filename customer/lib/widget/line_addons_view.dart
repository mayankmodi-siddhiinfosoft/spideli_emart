import 'package:customer/constant/constant.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/quantity_stepper.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The add-ons of one cart / order line: each with its OWN quantity (not the
/// product's), unit price and subtotal, under a header with their total.
///
/// With [onQuantity] (the cart) every add-on gets a +/- stepper, 0 removing
/// it; without it (order details) the rows are read-only. A legacy line (no
/// per-add-on quantities) charged every add-on once per product unit, so each
/// shows the product's quantity and only the total is priced. Renders nothing
/// for a line without add-ons.
class LineAddonsView extends StatelessWidget {
  final CartProductModel product;
  final CurrencyModel? currency;
  final void Function(CartAddon addon, int quantity)? onQuantity;

  const LineAddonsView({super.key, required this.product, required this.currency, this.onQuantity});

  @override
  Widget build(BuildContext context) {
    final List<CartAddon> lines = product.addonLines;
    if (lines.isEmpty) return const SizedBox.shrink();
    final c = context.dsColors;
    final t = context.dsText;
    String money(String amount) => Constant.amountShow(amount: amount, currency: currency);

    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text("Addons".tr, style: t.labelSm)),
              Text(money(product.addonsTotal.toString()), style: t.label.tabular.withColor(c.brandStrong)),
            ],
          ),
          const DsGap(DsSpace.xs),
          if (!product.hasAddonQuantities)
            Wrap(
              spacing: DsSpace.xs,
              runSpacing: DsSpace.xs,
              children: [for (final CartAddon addon in lines) DsBadge(label: "${addon.name} × ${addon.quantity}")],
            )
          else
            for (final CartAddon addon in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(addon.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySm),
                          Text(
                            "${addon.quantity} × ${money(addon.price)} = ${money(addon.subtotal.toString())}",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.caption.tabular,
                          ),
                        ],
                      ),
                    ),
                    const DsGap(DsSpace.sm),
                    if (onQuantity != null)
                      QuantityStepper(
                        quantity: addon.quantity,
                        label: addon.name,
                        minQuantity: 0,
                        allowZero: true,
                        buttonSize: 28,
                        minHeight: 32,
                        onQuantity: (value) => onQuantity!(addon, value),
                        onRemove: () => onQuantity!(addon, addon.quantity - 1),
                        onAdd: () => onQuantity!(addon, addon.quantity + 1),
                      )
                    else
                      Text(money(addon.subtotal.toString()), style: t.bodySm.tabular),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
