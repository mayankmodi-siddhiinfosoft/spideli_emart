import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/verified_names.dart';
import 'package:customer/service/verified_self.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

export 'package:customer/screen_ui/multi_vendor_service/verified_names.dart' show MarkBuilder, AccountMarks, AccountMark, AccountBadge, AccountName, FutureAccountName, FutureAccountBadge;

/// The badge after a name on the Cab, Intercity, Parcel, Rental and On Demand
/// screens: green (client point 111), grey (not verified), black (the
/// account was deleted, Spideli F33). Unit tested in
/// test/verified_services_test.dart.
abstract final class ServiceVerified {
  /// The mark of the driver of a ride, intercity ride, parcel or rental
  /// order. [looked]: the server read of `users/{driverId}`
  /// ([AccountMarks.documents]); deleted wins. Otherwise [fresh], the
  /// `users/{driverId}` profile the screen already streams or reads, once it
  /// is loaded for this order's driver (its id matches [driverId], else the
  /// [snapshot]'s id), so an approval shows live; until then [looked]. The
  /// order's own `driver` snapshot is frozen when the driver accepted: its
  /// flag is never used (nothing while loading).
  static AccountMark driver({UserModel? fresh, UserModel? snapshot, String? driverId, AccountMark looked = AccountMark.none}) {
    if (looked == AccountMark.deleted) return AccountMark.deleted;
    final String freshId = (fresh?.id ?? '').trim();
    final String orderDriver = (driverId ?? snapshot?.id ?? '').trim();
    if (freshId.isNotEmpty && (orderDriver.isEmpty || freshId == orderDriver)) {
      return fresh?.isDocumentVerify == true ? AccountMark.verified : AccountMark.unverified;
    }
    return looked;
  }

  /// The id of the order's driver: [driverId], else its [snapshot]'s.
  static String driverIdOf({UserModel? snapshot, String? driverId}) {
    final String id = (driverId ?? '').trim();
    return id.isNotEmpty ? id : (snapshot?.id ?? '').trim();
  }

  /// A name that may wrap or is centred: the same `Text` as before for
  /// [AccountMark.none]; otherwise a `Text.rich` with the badge as a trailing
  /// span (after the name in reading order), keeping [style], [textAlign],
  /// [maxLines] and [overflow].
  static Widget nameText(String name, {required AccountMark mark, TextStyle? style, TextAlign? textAlign, int? maxLines, TextOverflow? overflow, double size = 16, bool onDark = false}) {
    if (mark == AccountMark.none) return Text(name, style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow);
    return Text.rich(
      TextSpan(children: [TextSpan(text: name), AccountBadge.span(mark, size: size, onDark: onDark)]),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

/// Builds with the mark of the driver of a ride, intercity ride, parcel or
/// rental order ([ServiceVerified.driver]): [fresh] (read by the caller, in
/// its observer, so a change rebuilds it) and the server read of
/// `users/{driverId}` (one Future per driver for the session).
class DriverMarkBuilder extends StatelessWidget {
  const DriverMarkBuilder({super.key, this.fresh, this.snapshot, this.driverId, required this.builder});

  final UserModel? fresh;
  final UserModel? snapshot;
  final String? driverId;
  final Widget Function(BuildContext context, AccountMark mark) builder;

  @override
  Widget build(BuildContext context) => MarkBuilder(
    future: AccountMarks.documents(ServiceVerified.driverIdOf(snapshot: snapshot, driverId: driverId)),
    builder: (context, looked) => builder(context, ServiceVerified.driver(fresh: fresh, snapshot: snapshot, driverId: driverId, looked: looked)),
  );
}

/// The signed-in customer's own badge, after the name in a service home
/// header: `Row(mainAxisSize: min, [Flexible(name), SelfVerifiedBadge()])`.
/// Only this badge rebuilds, live from [VerifiedSelf.mark]: green or grey,
/// nothing (no gap either) until the profile is loaded.
class SelfVerifiedBadge extends StatelessWidget {
  const SelfVerifiedBadge({super.key, this.size = 16, this.onDark = false});

  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => Obx(() {
    final AccountMark mark = VerifiedSelf.mark.value;
    return mark == AccountMark.none
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: AccountBadge(mark: mark, size: size, onDark: onDark),
          );
  });
}
