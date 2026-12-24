import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import '../constant/constant.dart';

class NetworkImageWidget extends StatelessWidget {
  final String imageUrl;
  final double? height;
  final double? width;
  final Widget? errorWidget;
  final BoxFit? fit;
  final double? borderRadius;
  final Color? color;

  final bool showShimmer;

  const NetworkImageWidget({super.key, this.height, this.width, this.fit, required this.imageUrl, this.borderRadius, this.errorWidget, this.color, this.showShimmer = true});

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    // No picture at all (a store or an advert saved without one): the
    // fallback at once, without a failed load (23 Dec 2026).
    if (!_isWebUrl(imageUrl)) return errorWidget ?? _fallback(isDark);
    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: fit ?? BoxFit.fitWidth,
      height: height,
      width: width,
      color: color,
      placeholder: (context, url) => showShimmer
          ? Shimmer.fromColors(
              baseColor: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
              highlightColor: isDark ? const Color(0xFF3A3A3A) : const Color(0xFFF5F5F5),
              child: Container(
                height: height,
                width: width,
                color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
              ),
            )
          : SizedBox(height: height, width: width),
      errorWidget: (context, url, error) => errorWidget ?? _fallback(isDark),
    );
  }

  static bool _isWebUrl(String url) {
    final String u = url.trim().toLowerCase();
    return u.startsWith('https://') || u.startsWith('http://');
  }

  /// The admin's placeholder picture, else a plain grey box with a picture
  /// icon. Before, an empty placeholder setting gave Flutter's error box with
  /// "No host specified in URI file:///" on cards (emulator, 23 Dec 2026).
  Widget _fallback(bool isDark) {
    final Widget box = Container(
      height: height,
      width: width,
      alignment: Alignment.center,
      color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE0E0E0),
      child: ExcludeSemantics(child: Icon(Icons.image_outlined, color: isDark ? Colors.white38 : Colors.black26)),
    );
    if (!_isWebUrl(Constant.placeHolderImage)) return box;
    return Image.network(Constant.placeHolderImage.trim(), fit: fit ?? BoxFit.fitWidth, height: height, width: width, errorBuilder: (context, error, stack) => box);
  }
}
