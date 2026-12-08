import 'package:customer/models/vendor_model.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// A store's company logo (client point 46: "the logo should be displayed on
/// the company's profile page"; spec F46): shown whole, never cropped, in a
/// white square, beside the store's name on its page ([size] about 72) and
/// before its name in the store lists ([StoreLogoBadge.small], about 24). A
/// store without a logo, or whose logo does not load, shows nothing - not
/// even the [gap] after it.
class StoreLogoBadge extends StatelessWidget {
  final VendorModel vendor;
  final double size;

  /// Space after the logo, only while it is shown.
  final double gap;

  const StoreLogoBadge({super.key, required this.vendor, this.size = pageSize, this.gap = 0});

  /// The small logo before a store's name in a list.
  const StoreLogoBadge.small({super.key, required this.vendor, this.gap = 6}) : size = listSize;

  static const double pageSize = 72;
  static const double listSize = 24;

  @override
  Widget build(BuildContext context) {
    if (!vendor.hasLogo) return const SizedBox.shrink();
    final bool small = size <= 32;
    final BorderRadius radius = small ? BorderRadius.circular(6) : DsRadius.brMd;
    return Semantics(
      image: true,
      label: "Store logo".tr,
      child: Image.network(
        vendor.logo!.trim(),
        width: size,
        height: size,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        // A logo that does not load is hidden (spec F46 §3.2).
        errorBuilder: (context, error, stack) => const SizedBox.shrink(),
        frameBuilder: (context, child, frame, synchronous) => Padding(
          padding: EdgeInsetsDirectional.only(end: gap),
          child: Container(
            width: size,
            height: size,
            // White in both themes: most logos are drawn for a light background.
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: radius,
              border: Border.all(color: small ? context.dsColors.border : Colors.white, width: small ? 1 : 2),
              boxShadow: small ? null : DsShadows.sm(context),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ),
      ),
    );
  }
}
