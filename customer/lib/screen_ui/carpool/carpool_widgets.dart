import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/utils/utils.dart';
import 'package:customer/widget/place_picker/location_picker_screen.dart';
import 'package:customer/widget/place_picker/selected_location_model.dart';
import 'package:geocoding/geocoding.dart' show Placemark;
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reMoney;
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

// Spideli Carpool for people: what the search, the ride page, My trips and
// the driver's screens share. Prices in the ride's currency, the labels of
// statuses and payments, the refund reasons as sentences (spec 3.4), the
// terms, the route, the seats stepper, the ride card and the sign-in a
// guest is asked for.

/// The website the booking page opens on: spideli.com. A .qa build on the
/// local emulators may name a local stand-in (CARPOOL_SITE_URL); any other
/// build always opens spideli.com.
String cpSiteBase() {
  if (!const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) return CpRules.siteBase;
  const String local = String.fromEnvironment('CARPOOL_SITE_URL');
  return local.isEmpty ? CpRules.siteBase : local;
}

/// [amount] in [currency] of [regionId] (whole numbers for XAF, XOF, GNF
/// and RWF).
String cpMoney(num amount, {required String regionId, required String currency}) => reMoney(amount, regionId: regionId, currency: currency);

/// "Mon 14 Dec, 08:30" (the year when it is not this one).
String cpWhen(DateTime d) {
  final DateTime local = d.toLocal();
  return DateFormat(local.year == DateTime.now().year ? 'EEE d MMM, HH:mm' : 'EEE d MMM yyyy, HH:mm').format(local);
}

/// "Mon 14 Dec 2026".
String cpDay(DateTime d) => DateFormat('EEE d MMM yyyy').format(d.toLocal());

/// "08:30".
String cpTime(DateTime d) => DateFormat('HH:mm').format(d.toLocal());

/// "1 seat", "3 seats".
String cpSeats(int n) => n == 1 ? "1 seat".tr : '@n seats'.trParams({'n': '$n'});

/// "24 hours", "1 hour".
String cpHours(int hours) => hours == 1 ? "1 hour".tr : '@hours hours'.trParams({'hours': '$hours'});

/// The terms of a booking (spec 3.4).
String cpTerms(int freeCancelHours) => [
  "You pay when you book; Spideli keeps the money until the ride is done.".tr,
  "Refunded in full if the driver refuses, does not answer before departure or cancels.".tr,
  freeCancelHours == 0
      ? "Free cancellation until departure; later, not refunded.".tr
      : 'Free cancellation until @time before departure; later, not refunded.'.trParams({'time': cpHours(freeCancelHours)}),
].join(' ');

/// A ride's status; a published ride whose departure has passed ([departed])
/// takes no more bookings, even if its driver has not started it yet.
String cpRideStatusLabel(String status, {bool departed = false}) => switch (status) {
  CpRideStatus.published => departed ? "Booking closed".tr : "Open for booking".tr,
  CpRideStatus.ongoing => "On the way".tr,
  CpRideStatus.completed => "Completed".tr,
  CpRideStatus.cancelled => "Cancelled".tr,
  _ => status,
};

DsTone cpRideStatusTone(String status, {bool departed = false}) => switch (status) {
  CpRideStatus.published => departed ? DsTone.warning : DsTone.brand,
  CpRideStatus.ongoing => DsTone.info,
  CpRideStatus.completed => DsTone.success,
  CpRideStatus.cancelled => DsTone.danger,
  _ => DsTone.neutral,
};

/// A booking's status, as its passenger or ([forDriver]) its driver reads it.
String cpBookingStatusLabel(CpBooking b, {bool forDriver = false}) => switch (b.status) {
  CpBookingStatus.requested => (forDriver ? "New request" : "Waiting for the driver").tr,
  CpBookingStatus.accepted => (forDriver ? "cp_booking_accepted" : "Accepted by the driver").tr,
  CpBookingStatus.refused => (b.refusedBy == 'system' ? (forDriver ? "Not answered in time" : "No answer from the driver") : (forDriver ? "Refused" : "Refused by the driver")).tr,
  CpBookingStatus.cancelled => (b.cancelledBy == 'passenger' ? (forDriver ? "Cancelled by the passenger" : "Cancelled by you") : "cp_booking_cancelled").tr,
  CpBookingStatus.completed => "cp_booking_completed".tr,
  _ => b.status,
};

DsTone cpBookingStatusTone(String status) => switch (status) {
  CpBookingStatus.requested => DsTone.warning,
  CpBookingStatus.accepted => DsTone.success,
  CpBookingStatus.refused => DsTone.danger,
  CpBookingStatus.completed => DsTone.brand,
  _ => DsTone.neutral,
};

/// Where a booking's money is (spec 3.4): held, refunded, paid to the driver.
String cpPaymentLabel(String paymentStatus, {bool forDriver = false}) => switch (paymentStatus) {
  CpPayment.paid => "Paid, kept by Spideli".tr,
  CpPayment.refunded => (forDriver ? "Refunded to the passenger" : "Refunded to your wallet").tr,
  CpPayment.settled => (forDriver ? "Paid to you" : "Paid to the driver").tr,
  _ => paymentStatus.isEmpty ? '' : paymentStatus,
};

DsTone cpPaymentTone(String paymentStatus) => switch (paymentStatus) {
  CpPayment.refunded => DsTone.info,
  CpPayment.settled => DsTone.success,
  _ => DsTone.neutral,
};

IconData cpPaymentIcon(String paymentStatus) => switch (paymentStatus) {
  CpPayment.refunded => Icons.undo_rounded,
  CpPayment.settled => Icons.check_circle_outline_rounded,
  _ => Icons.lock_clock_outlined,
};

/// The refund reason as a sentence (spec 3.4); for a passenger's cancel not
/// refunded yet, whether it will be ([freeCancelHours] known). Null when
/// there is nothing to say.
String? cpRefundSentence(CpBooking b, {bool forDriver = false, int? freeCancelHours}) {
  if (b.paymentStatus == CpPayment.refunded) {
    return switch (b.refundReason) {
      CpRefundReason.refused => "Refunded in full: the driver refused the booking.".tr,
      CpRefundReason.noAnswer => "Refunded in full: the driver did not answer before departure.".tr,
      CpRefundReason.driverCancelled => "Refunded in full: the driver cancelled the ride.".tr,
      CpRefundReason.rideCancelled => "Refunded in full: the ride was cancelled.".tr,
      CpRefundReason.passengerCancelled => (forDriver ? "Refunded in full: the passenger cancelled in time." : "Refunded in full: you cancelled in time.").tr,
      CpRefundReason.cancelled => "Refunded in full: the booking was cancelled.".tr,
      _ => "Refunded in full.".tr,
    };
  }
  if (b.status == CpBookingStatus.cancelled && b.cancelledBy == 'passenger' && b.paymentStatus != CpPayment.refunded) {
    if (b.paymentStatus == CpPayment.settled) {
      return (forDriver ? "Cancelled late by the passenger: paid to you." : "Not refunded: you cancelled after the free cancellation time.").tr;
    }
    final DateTime? at = b.cancelledAt, departure = b.departureAt;
    if (at == null || departure == null || freeCancelHours == null) return null;
    final bool free = CpRules.freeCancel(departureAt: departure, freeCancelHours: freeCancelHours, now: at);
    if (forDriver) {
      return (free ? "Cancelled in time: the passenger will be refunded." : "Cancelled late: you are paid for it when the ride is completed.").tr;
    }
    return free ? "Cancelled in time: refunded to your wallet within minutes.".tr : 'Not refunded: you cancelled less than @time before departure.'.trParams({'time': cpHours(freeCancelHours)});
  }
  if ((b.status == CpBookingStatus.refused || b.status == CpBookingStatus.cancelled) && b.paymentStatus == CpPayment.paid) {
    return "Refunded to the wallet within minutes.".tr;
  }
  return null;
}

/// The terms (spec 3.4) in a note.
class CpTermsNote extends StatelessWidget {
  final int freeCancelHours;

  const CpTermsNote({super.key, required this.freeCancelHours});

  @override
  Widget build(BuildContext context) => DsInlineAlert(tone: DsTone.info, icon: Icons.verified_user_outlined, title: "Payment and cancellation".tr, message: cpTerms(freeCancelHours));
}

/// A ride's places, top to bottom; [pickup] to [dropoff] (when given) in
/// full, the others muted.
class CpRouteView extends StatelessWidget {
  final List<CpPoint> points;
  final int? pickup;
  final int? dropoff;
  final DateTime? departureAt;

  const CpRouteView({super.key, required this.points, this.pickup, this.dropoff, this.departureAt});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final int first = pickup ?? 0;
    final int last = dropoff ?? points.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < points.length; i++)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 24,
                  child: Column(
                    children: [
                      Container(width: 2, height: 6, color: i == 0 ? Colors.transparent : c.border),
                      Icon(i == first || i == last ? Icons.radio_button_checked_rounded : Icons.circle_outlined, size: 16, color: i >= first && i <= last ? c.brand : c.textDisabled),
                      Expanded(child: Container(width: 2, color: i == points.length - 1 ? Colors.transparent : c.border)),
                    ],
                  ),
                ),
                const DsGap(DsSpace.sm),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          points[i].name.isEmpty ? '-' : points[i].name,
                          style: (i == first || i == last ? t.bodyStrong : t.body).copyWith(color: i >= first && i <= last ? c.textPrimary : c.textMuted),
                        ),
                        if (i == 0 && departureAt != null) Text(cpWhen(departureAt!), style: t.caption.copyWith(color: c.textSecondary)),
                        if (i > 0 && i < points.length - 1) Text("Stop-over".tr, style: t.caption.copyWith(color: c.textMuted)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// − n + between [min] and [max].
class CpSeatsStepper extends StatelessWidget {
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  final String keyPrefix;

  const CpSeatsStepper({super.key, required this.value, this.min = 1, required this.max, required this.onChanged, this.keyPrefix = 'cp_seats'});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DsIconButton(
          key: Key('${keyPrefix}_minus'),
          icon: Icons.remove_rounded,
          semanticLabel: "Fewer seats".tr,
          variant: DsIconButtonVariant.outlined,
          onPressed: value > min ? () => onChanged(value - 1) : null,
        ),
        SizedBox(
          width: 40,
          child: Text('$value', key: Key('${keyPrefix}_value'), textAlign: TextAlign.center, style: t.title),
        ),
        DsIconButton(
          key: Key('${keyPrefix}_plus'),
          icon: Icons.add_rounded,
          semanticLabel: "More seats".tr,
          variant: DsIconButtonVariant.outlined,
          onPressed: value < max ? () => onChanged(value + 1) : null,
        ),
      ],
    );
  }
}

/// A person's photo and first name ([role] under it).
class CpPersonLine extends StatelessWidget {
  final String uid;
  final String role;
  final double size;

  const CpPersonLine({super.key, required this.uid, required this.role, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return FutureBuilder<CpPerson>(
      future: CarpoolService.person(uid),
      builder: (context, snap) {
        final CpPerson p = snap.data ?? const CpPerson();
        return Row(
          children: [
            DsAvatar(imageUrl: p.photo.isEmpty ? null : p.photo, name: p.name, size: size),
            const DsGap(DsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name.isEmpty ? (snap.connectionState == ConnectionState.done ? '-' : '...') : p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                  Text(role, style: t.caption.copyWith(color: c.textSecondary)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A ride in the search's results: when, from the pick-up to the drop-off,
/// the seat's price, the seats left, the driver and the car (never its plate).
class CpRideCard extends StatelessWidget {
  final CpMatch match;
  final VoidCallback onTap;

  const CpRideCard({super.key, required this.match, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final CpRide r = match.ride;
    final List<CpPoint> points = r.points;
    final int via = match.dropoffIndex - match.pickupIndex - 1;
    return DsCard.outlined(
      key: Key('cp_ride_${r.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.departureAt == null ? '-' : cpWhen(r.departureAt!), style: t.caption.copyWith(color: c.textSecondary)),
                    const DsGap(DsSpace.xxs),
                    Text('${points[match.pickupIndex].name} → ${points[match.dropoffIndex].name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                    if (via > 0) Text(via == 1 ? "1 stop-over".tr : '@n stop-overs'.trParams({'n': '$via'}), style: t.caption.copyWith(color: c.textMuted)),
                  ],
                ),
              ),
              const DsGap(DsSpace.sm),
              Text(
                cpMoney(match.seatPrice, regionId: r.regionId, currency: r.currency),
                style: t.title.copyWith(color: c.brand),
              ),
            ],
          ),
          const DsGap(DsSpace.sm),
          Row(
            children: [
              Expanded(
                child: CpPersonLine(uid: r.driverId, role: r.car.label.isEmpty ? "cp_driver".tr : r.car.label, size: 32),
              ),
              DsBadge(label: r.seatsLeft == 1 ? "1 seat left".tr : '@n seats left'.trParams({'n': '${r.seatsLeft}'}), tone: DsTone.brand, small: true, icon: Icons.event_seat_outlined),
            ],
          ),
        ],
      ),
    );
  }
}

/// A guest finds and offers rides once signed in.
Future<void> cpAskToSignIn() async {
  final bool logIn = await DsDialog.confirm(title: "Please log in to use Carpool".tr, confirmLabel: "Log In".tr, cancelLabel: "Cancel".tr, icon: Icons.login_rounded);
  if (logIn) Get.offAll(const LoginScreen());
}

/// Tells the user why [e] stopped an action; [refused] when the server's
/// data no longer allows it.
void cpShowError(Object e, {required String refused}) {
  if (e is CpRideException) {
    TransactionGuard.show(e, refused: e.key);
    return;
  }
  if (e is StateError && e.message == 'not_allowed') {
    TransactionGuard.show(e, refused: refused);
    return;
  }
  debugPrint('carpool: action failed (${e.runtimeType})');
  TransactionGuard.show(e);
}

/// The places of [rides] (start, stop-overs, end), each name once.
List<CpPoint> cpKnownPlaces(Iterable<CpRide> rides) {
  final Map<String, CpPoint> out = {};
  for (final CpRide r in rides) {
    for (final CpPoint p in r.points) {
      if (p.located && p.name.isNotEmpty) out.putIfAbsent(p.name.toLowerCase(), () => p);
    }
  }
  return out.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// A short name of a place chosen on the map: its district and town, else
/// its address.
String cpPlaceName(SelectedLocationModel m) {
  final Placemark? p = m.address;
  if (p == null) return '';
  final String short = formatAddressLine([p.subLocality, p.locality]);
  return short.isNotEmpty ? short : Utils.formatAddress(selectedLocation: m);
}

/// A place for the search or a new ride: one of [known] (the places of the
/// rides already published), or one chosen on the map (the app's location
/// picker). Null when none was chosen.
Future<CpPoint?> pickCarpoolPlace({required String title, required List<CpPoint> known}) async {
  final Object? chosen = await DsBottomSheet.show<Object>(
    title: title,
    child: _CpPlaceSheet(known: known),
  );
  if (chosen is CpPoint) return chosen;
  if (chosen != 'map') return null;
  final dynamic value = await Get.to(() => const LocationPickerScreen());
  if (value is! SelectedLocationModel || value.latLng == null) return null;
  final double lat = value.latLng!.latitude, lng = value.latLng!.longitude;
  final String name = cpPlaceName(value);
  return CpPoint(name: name.isEmpty ? '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}' : name, latitude: lat, longitude: lng);
}

class _CpPlaceSheet extends StatelessWidget {
  final List<CpPoint> known;

  const _CpPlaceSheet({required this.known});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      child: ListView(
        shrinkWrap: true,
        children: [
          DsListTile(
            key: const Key('cp_place_map'),
            title: "Choose on the map".tr,
            subtitle: "Search an address or move the map".tr,
            leadingIcon: Icons.map_outlined,
            leadingTone: DsTone.brand,
            showChevron: true,
            onTap: () => Get.back(result: 'map'),
          ),
          if (known.isNotEmpty)
            DsSectionHeader(
              title: "Places of the published rides".tr,
              padding: const EdgeInsets.only(top: DsSpace.md, bottom: DsSpace.xs),
            ),
          for (final CpPoint p in known)
            DsListTile(
              key: Key('cp_place_${p.name}'),
              title: p.name,
              leadingIcon: Icons.place_outlined,
              onTap: () => Get.back(result: p),
            ),
        ],
      ),
    );
  }
}
