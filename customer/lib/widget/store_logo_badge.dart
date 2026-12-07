import 'package:customer/models/vendor_model.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// A store's company logo on its page (client point 46: "the logo should be
/// displayed on the company's profile page"): shown whole, never cropped, in
/// a rounded white square that reads over any cover photo. A store without a
/// logo shows nothing.
class StoreLogoBadge extends StatelessWidget {
  final VendorModel vendor;
  final double size;

  const StoreLogoBadge({super.key, required this.vendor, this.size = 60});

  @override
  Widget build(BuildContext context) {
    if (!vendor.hasLogo) return const SizedBox.shrink();
    return Container(
      width: size,
      height: size,
      // White in both themes: most logos are drawn for a light background.
      decoration: BoxDecoration(color: Colors.white, borderRadius: DsRadius.brMd, border: Border.all(color: Colors.white, width: 2), boxShadow: DsShadows.md(context)),
      clipBehavior: Clip.antiAlias,
      child: DsImage(url: vendor.logo, width: size, height: size, radius: 0, fit: BoxFit.contain, errorIcon: Icons.storefront_outlined, semanticLabel: "Store logo".tr),
    );
  }
}
