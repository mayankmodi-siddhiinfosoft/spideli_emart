import 'package:flutter/material.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/themes/ds/ds.dart';

/// A store's picture in a list row (client point 46): its company logo,
/// whole on white - a logo drawn for a light page stays readable in dark
/// theme, as on Store information - else its first photo filling the tile,
/// else the storefront icon.
class StoreTileImage extends StatelessWidget {
  final String? url;

  /// [url] is the store's logo, not one of its photos.
  final bool logo;
  final double size;
  final double radius;

  const StoreTileImage({super.key, required this.url, required this.logo, required this.size, this.radius = DsRadius.md});

  /// [store]'s logo, else its first photo.
  StoreTileImage.of(VendorModel store, {super.key, required this.size, this.radius = DsRadius.md})
      : url = store.logoOrPhoto,
        logo = store.hasLogo;

  @override
  Widget build(BuildContext context) {
    final Widget image = DsImage(url: url ?? '', width: size, height: size, radius: radius, fit: logo ? BoxFit.contain : BoxFit.cover, errorIcon: Icons.storefront_rounded);
    if (!logo) return image;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(color: Colors.white, child: image),
    );
  }
}
