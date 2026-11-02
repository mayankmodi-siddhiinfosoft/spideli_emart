import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// "Need anything else?" on checkout, under the cart's items: [onAddMore]
/// opens the cart's store so the customer adds to the same cart and comes
/// back to this checkout. Multivendor and e-commerce alike; checkout does not
/// show it for an empty cart.
class CheckoutAddMoreCard extends StatelessWidget {
  final VoidCallback onAddMore;

  const CheckoutAddMoreCard({super.key, required this.onAddMore});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Need anything else?".tr, style: t.titleSm),
                const DsGap(DsSpace.xxs),
                Text("Add more items, if you want.".tr, style: t.bodySecondary),
              ],
            ),
          ),
          const DsGap(DsSpace.md),
          DsButton.secondary(label: "Add more".tr, size: DsButtonSize.sm, color: c.brandStrong, onPressed: onAddMore),
        ],
      ),
    );
  }
}
