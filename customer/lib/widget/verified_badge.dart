import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/account_marks.dart';
import 'package:customer/service/verified_lookup.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:customer/widget/store_logo_badge.dart';

/// The green "Verified" badge shown right after the name of a verified
/// customer, driver, provider, store or worker (client point 111,
/// APP-SPEC-111-VERIFIED-BADGE.md section 1 "Visual Style"). Who is verified:
/// [VerifiedRules]. Shown only for a verified person: never while loading,
/// after an error or without access.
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

/// The [VerifiedBadge] once [future] says true; nothing while it runs, when
/// it says false or fails ([VerifiedLookup] answers false on a failed read).
class FutureVerifiedBadge extends StatelessWidget {
  const FutureVerifiedBadge({super.key, required this.future, this.size = 16, this.onDark = false});

  final Future<bool>? future;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: future,
    builder: (context, snapshot) => snapshot.data == true ? VerifiedBadge(size: size, onDark: onDark) : const SizedBox.shrink(),
  );
}

/// [child] (the name), then the [VerifiedBadge] once [future] says true: a
/// [VerifiedName] fed by a [VerifiedLookup] answer.
class FutureVerifiedName extends StatelessWidget {
  const FutureVerifiedName({super.key, required this.child, required this.future, this.size = 16, this.onDark = false, this.gap = 4});

  final Widget child;
  final Future<bool>? future;
  final double size;
  final bool onDark;
  final double gap;

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: future,
    builder: (context, snapshot) => VerifiedName(verified: snapshot.data == true, size: size, onDark: onDark, gap: gap, child: child),
  );
}

/// A store's name with its badge (Spideli F33: green, grey, or black when
/// its owner deleted the account): decided at once when the store document
/// settles it ([AccountMarks.storeNow]), otherwise once the owner's
/// `users/{author}` is read (cached for the session). The name alone while
/// loading.
class StoreAccountName extends StatelessWidget {
  const StoreAccountName({super.key, required this.child, required this.vendor, this.size = 16, this.onDark = false, this.logo = true});

  final Widget child;
  final VendorModel? vendor;
  final double size;
  final bool onDark;

  /// The store's small logo before its name, when it has one (spec F46).
  final bool logo;

  @override
  Widget build(BuildContext context) {
    final VendorModel? store = vendor;
    if (store == null) return child;
    final AccountMark? now = AccountMarks.storeNow(store);
    final Widget name = now != null
        ? AccountName(mark: now, size: size, onDark: onDark, child: child)
        : FutureAccountName(future: AccountMarks.store(store), size: size, onDark: onDark, child: child);
    if (!logo || !store.hasLogo) return name;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StoreLogoBadge.small(vendor: store),
        Flexible(child: name),
      ],
    );
  }
}
