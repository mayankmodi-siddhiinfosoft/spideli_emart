import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The green "Verified" badge shown right after the name of a verified
/// customer, driver, provider, store or worker (client point 111,
/// APP-SPEC-111-VERIFIED-BADGE.md section 1 "Visual Style"). Who is verified:
/// `VerifiedRules` (lib/utils/verified_rules.dart). Shown only for a verified
/// person: never while loading, after an error or without access.
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key, this.size = 16, this.onDark = false});

  /// Client point 111 colour `#0FBF00`, the same as the admin panel's
  /// `.spideli-verified-badge`, and identical in light and dark. A documented
  /// exception to the design system's colour-token rule: the client asked for
  /// this exact green and no token holds it.
  static const Color color = Color(0xFF0FBF00);

  /// About the name's font size (body 14, titleSm 16, title 18, headline 20-22).
  final double size;

  /// The name is white text over a brand gradient or a dark photo: the icon
  /// sits on a small white disc so the green reads.
  final bool onDark;

  /// The badge inside a `Text.rich` (a name that may wrap, or centred text),
  /// after the name's own span.
  static InlineSpan span({double size = 16, bool onDark = false}) => WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: VerifiedBadge(size: size, onDark: onDark),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final String label = 'Verified'.tr;
    final Widget icon = Icon(Icons.verified, size: onDark ? size * 0.86 : size, color: color, semanticLabel: label);
    return Tooltip(
      key: const ValueKey('verified-badge'),
      message: label,
      excludeFromSemantics: true,
      child: onDark
          ? Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: icon,
            )
          : icon,
    );
  }
}

/// [child] (the existing name widget) followed by the [VerifiedBadge] when
/// [verified]; the name unchanged otherwise, so the layout stays as it was.
/// The name shrinks (keeping its maxLines / ellipsis), the badge stays fully
/// visible. Wrap this in the `Expanded` / `Flexible` the name had.
class VerifiedName extends StatelessWidget {
  const VerifiedName({super.key, required this.child, required this.verified, this.size = 16, this.onDark = false, this.gap = 4});

  final Widget child;
  final bool verified;
  final double size;
  final bool onDark;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (!verified) return child;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: child),
        SizedBox(width: gap),
        VerifiedBadge(size: size, onDark: onDark),
      ],
    );
  }
}
