import 'package:cached_network_image/cached_network_image.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/themes/responsive.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

class NetworkImageWidget extends StatelessWidget {
  final String imageUrl;
  final double? height;
  final double? width;
  final Widget? errorWidget;
  final BoxFit? fit;
  final double? borderRadius;
  final Color? color;

  final bool showShimmer;

  const NetworkImageWidget({
    super.key,
    this.height,
    this.width,
    this.fit,
    required this.imageUrl,
    this.borderRadius,
    this.errorWidget,
    this.color,
    this.showShimmer = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final w = width ?? Responsive.width(15, context);
    final h = height ?? Responsive.height(8, context);
    // No picture at all (a language or a document saved without one): the
    // fallback at once, without a failed load (24 Dec 2026, as Customer).
    if (!_isWebUrl(imageUrl)) return errorWidget ?? _fallback(isDark, w, h);
    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: fit ?? BoxFit.fitWidth,
      height: h,
      width: w,
      color: color,
      placeholder: (context, url) => showShimmer
          ? Shimmer.fromColors(
              baseColor: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
              highlightColor: isDark ? const Color(0xFF3A3A3A) : const Color(0xFFF5F5F5),
              child: Container(
                height: h,
                width: w,
                color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
              ),
            )
          : SizedBox(height: h, width: w),
      errorWidget: (context, url, error) => errorWidget ?? _fallback(isDark, w, h),
    );
  }

  static bool _isWebUrl(String url) {
    final String u = url.trim().toLowerCase();
    return u.startsWith('https://') || u.startsWith('http://');
  }

  /// The admin's placeholder picture, else a plain grey box with a picture
  /// icon. Before, an empty placeholder setting gave Flutter's red error box
  /// with "No host specified in URI file:///" on the language flags
  /// (emulator, 23 Dec 2026).
  Widget _fallback(bool isDark, double w, double h) {
    final Widget box = Container(
      height: h,
      width: w,
      alignment: Alignment.center,
      color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
      child: ExcludeSemantics(child: Icon(Icons.image_outlined, color: isDark ? Colors.white38 : Colors.black26)),
    );
    if (!_isWebUrl(Constant.placeHolderImage)) return box;
    return Image.network(Constant.placeHolderImage.trim(), fit: fit ?? BoxFit.fitWidth, height: h, width: w, errorBuilder: (context, error, stack) => box);
  }
}
