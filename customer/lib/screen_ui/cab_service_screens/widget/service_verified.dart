import 'package:customer/models/user_model.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:customer/widget/verified_badge.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The green "Verified" badge on the Cab, Intercity, Parcel, Rental and On
/// Demand screens (client point 111). Unit tested in
/// test/verified_services_test.dart.
abstract final class ServiceVerified {
  /// Whether the driver of a ride, intercity ride, parcel or rental order is
  /// verified (`users/{driverId}.isDocumentVerify == true`,
  /// [VerifiedRules.documents]). Prefers [fresh], the `users/{driverId}`
  /// profile the screen already streams or reads, once it is loaded for this
  /// order's driver (its id matches [driverId]); until then, or when it is
  /// another person's, the order's [snapshot] (`driver` map, frozen when the
  /// driver accepted).
  static bool driver({UserModel? fresh, UserModel? snapshot, String? driverId}) {
    final String freshId = (fresh?.id ?? '').trim();
    final String orderDriver = (driverId ?? snapshot?.id ?? '').trim();
    if (freshId.isNotEmpty && (orderDriver.isEmpty || freshId == orderDriver)) {
      return VerifiedRules.documents(fresh?.isDocumentVerify);
    }
    return VerifiedRules.documents(snapshot?.isDocumentVerify);
  }

  /// A name that may wrap or is centred: the same `Text` as before when not
  /// [verified]; otherwise a `Text.rich` with the badge as a trailing span
  /// (after the name in reading order), keeping [style], [textAlign],
  /// [maxLines] and [overflow].
  static Widget nameText(String name, {required bool verified, TextStyle? style, TextAlign? textAlign, int? maxLines, TextOverflow? overflow, double size = 16, bool onDark = false}) {
    if (!verified) return Text(name, style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow);
    return Text.rich(
      TextSpan(children: [TextSpan(text: name), VerifiedBadge.span(size: size, onDark: onDark)]),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

/// The signed-in customer's own badge, after the name in a service home
/// header: `Row(mainAxisSize: min, [Flexible(name), SelfVerifiedBadge()])`.
/// Only this badge rebuilds, live from [VerifiedSelf.customer]; nothing (no
/// gap either) while the customer is not verified.
class SelfVerifiedBadge extends StatelessWidget {
  const SelfVerifiedBadge({super.key, this.size = 16, this.onDark = false});

  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => Obx(
    () => VerifiedSelf.customer.value
        ? Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: VerifiedBadge(size: size, onDark: onDark),
          )
        : const SizedBox.shrink(),
  );
}
