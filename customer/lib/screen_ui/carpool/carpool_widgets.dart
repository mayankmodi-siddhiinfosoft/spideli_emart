import 'dart:math';
import 'dart:ui' as ui show TextDirection;

import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reMoney;
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/utils.dart';
import 'package:customer/widget/place_picker/location_picker_screen.dart';
import 'package:customer/widget/place_picker/selected_location_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_google_places_hoc081098/flutter_google_places_hoc081098.dart';
import 'package:flutter_google_places_hoc081098/google_maps_webservice_places.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:geocoding/geocoding.dart' show Placemark;
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmap;
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart' as ll;

// Spideli Carpool for people: what the search, the ride pages, My trips,
// My rides, the publishing form and the carpool profile share. Prices in the
// ride's currency, the labels of statuses and payments, the refund reasons
// as sentences (phase 2 3.4), the terms, the route (list and map), the seats
// stepper, the people (photo, first name, rating, bio, Poolmate's travel
// preferences), the ride card, the places (Google's search, the map), the
// review, complaint and SOS dialogs, and the sign-in a guest is asked for.
// Phase 5: the parcel item types' icons (Font Awesome), quantities in their
// unit, the shipping request card and the labels of requests and offers.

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

/// "85 km", "8.5 km".
String cpKm(num km) => '@km km'.trParams({'km': km >= 100 || km == km.roundToDouble() ? '${km.round()}' : km.toStringAsFixed(1)});

/// "3 h 40 min", "45 min".
String cpDuration(num minutes) {
  final int m = max(0, minutes.round());
  if (m < 60) return '@m min'.trParams({'m': '$m'});
  return '@h h @m min'.trParams({'h': '${m ~/ 60}', 'm': (m % 60).toString().padLeft(2, '0')});
}

/// "No luggage", "1 bag per passenger", "2 bags per passenger".
String cpLuggage(int bags) => switch (bags) {
  <= 0 => "No luggage".tr,
  1 => "1 bag per passenger".tr,
  _ => '@n bags per passenger'.trParams({'n': '$bags'}),
};

/// The terms of a booking (phase 2 3.4).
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
  CpBookingStatus.cancelled => (b.cancelledBy == 'passenger' ? (forDriver ? (b.isParcel ? "Cancelled by the sender" : "Cancelled by the passenger") : "Cancelled by you") : "cp_booking_cancelled").tr,
  CpBookingStatus.completed => "cp_booking_completed".tr,
  CpBookingStatus.delivered => (b.deliveredBy == 'admin' ? "Delivered (marked by Spideli)" : "Delivered").tr,
  _ => b.status,
};

DsTone cpBookingStatusTone(String status) => switch (status) {
  CpBookingStatus.requested => DsTone.warning,
  CpBookingStatus.accepted => DsTone.success,
  CpBookingStatus.refused => DsTone.danger,
  CpBookingStatus.completed || CpBookingStatus.delivered => DsTone.brand,
  _ => DsTone.neutral,
};

/// Where a booking's money is (phase 2 3.4): held, refunded, paid to the
/// driver.
String cpPaymentLabel(String paymentStatus, {bool forDriver = false, bool parcel = false}) => switch (paymentStatus) {
  CpPayment.paid => "Paid, kept by Spideli".tr,
  CpPayment.refunded => (forDriver ? (parcel ? "Refunded to the sender" : "Refunded to the passenger") : "Refunded to your wallet").tr,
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

/// The refund reason as a sentence (phase 2 3.4); for a passenger's cancel
/// not refunded yet, whether it will be ([freeCancelHours] known). Null when
/// there is nothing to say.
String? cpRefundSentence(CpBooking b, {bool forDriver = false, int? freeCancelHours}) {
  if (b.paymentStatus == CpPayment.refunded) {
    return switch (b.refundReason) {
      CpRefundReason.refused => "Refunded in full: the driver refused the booking.".tr,
      CpRefundReason.noAnswer => "Refunded in full: the driver did not answer before departure.".tr,
      CpRefundReason.driverCancelled => "Refunded in full: the driver cancelled the ride.".tr,
      CpRefundReason.rideCancelled => "Refunded in full: the ride was cancelled.".tr,
      CpRefundReason.passengerCancelled =>
        (forDriver ? (b.isParcel ? "Refunded in full: the sender cancelled in time." : "Refunded in full: the passenger cancelled in time.") : "Refunded in full: you cancelled in time.").tr,
      CpRefundReason.cancelled => "Refunded in full: the booking was cancelled.".tr,
      _ => "Refunded in full.".tr,
    };
  }
  if (b.status == CpBookingStatus.cancelled && b.cancelledBy == 'passenger' && b.paymentStatus != CpPayment.refunded) {
    if (b.paymentStatus == CpPayment.settled) {
      return (forDriver
              ? (b.isParcel ? "Cancelled late by the sender: paid to you." : "Cancelled late by the passenger: paid to you.")
              : "Not refunded: you cancelled after the free cancellation time.")
          .tr;
    }
    final DateTime? at = b.cancelledAt, departure = b.departureAt;
    if (at == null || departure == null || freeCancelHours == null) return null;
    final bool free = CpRules.freeCancel(departureAt: departure, freeCancelHours: freeCancelHours, now: at);
    if (forDriver) {
      return (free
              ? (b.isParcel ? "Cancelled in time: the sender will be refunded." : "Cancelled in time: the passenger will be refunded.")
              : "Cancelled late: you are paid for it when the ride is completed.")
          .tr;
    }
    return free ? "Cancelled in time: refunded to your wallet within minutes.".tr : 'Not refunded: you cancelled less than @time before departure.'.trParams({'time': cpHours(freeCancelHours)});
  }
  if ((b.status == CpBookingStatus.refused || b.status == CpBookingStatus.cancelled) && b.paymentStatus == CpPayment.paid) {
    return "Refunded to the wallet within minutes.".tr;
  }
  return null;
}

/// A problem of a form in the user's language; prices as amounts ("400
/// FCFA", as the price hints) when the problem names their currency.
String cpProblemText(CpProblem p) {
  String show(num v) => p.currency == null ? _plain(v) : cpMoney(v, regionId: p.regionId ?? '', currency: p.currency!);
  final Map<String, String> params = {if (p.n != null) 'n': '${p.n}', if (p.min != null) 'min': show(p.min!), if (p.max != null) 'max': show(p.max!), if (p.name != null) 'name': p.name!};
  return params.isEmpty ? p.key.tr : p.key.trParams(params);
}

String _plain(num v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(2);

// -----------------------------------------------------------------------------
// People: Poolmate's travel preferences, the rating
// -----------------------------------------------------------------------------

/// Poolmate's sentences of the travel preferences (phase 1 2.3), by
/// category and code; shown with `.tr`.
const Map<String, Map<String, String>> cpPreferenceSentences = {
  CpPreferences.chattiness: {'love': "I love to chat", 'comfortable': "I chat when I feel comfortable", 'quiet': "I'm the quiet type"},
  CpPreferences.music: {'playlist': "It's all about the playlist!", 'mood': "I'll jam depending on the mood", 'silence': "Silence is golden"},
  CpPreferences.pets: {'welcome': "I love pets. Woof!", 'conditional': "I'll travel with pets depending on the animal", 'no': "I'd prefer not to travel with pets"},
  CpPreferences.smoking: {'fine': "I'm fine with smoking", 'breaks_ok': "Cigarette breaks outside the car are ok", 'no': "No smoking, please"},
};

/// The titles of the preference categories.
const Map<String, String> cpPreferenceTitles = {CpPreferences.chattiness: "Chattiness", CpPreferences.music: "Music", CpPreferences.pets: "Pets", CpPreferences.smoking: "Smoking"};

const Map<String, IconData> cpPreferenceIcons = {
  CpPreferences.chattiness: Icons.chat_bubble_outline_rounded,
  CpPreferences.music: Icons.music_note_outlined,
  CpPreferences.pets: Icons.pets_outlined,
  CpPreferences.smoking: Icons.smoking_rooms_outlined,
};

/// The travel preferences [prefs] as Poolmate's sentences, one per line.
class CpPreferencesView extends StatelessWidget {
  final Map<String, String> prefs;

  const CpPreferencesView({super.key, required this.prefs});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final String category in CpPreferences.codes.keys)
          if (prefs[category] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.xs),
              child: Row(
                children: [
                  Icon(cpPreferenceIcons[category], size: 18, color: c.textSecondary),
                  const DsGap(DsSpace.sm),
                  Expanded(child: Text((cpPreferenceSentences[category]?[prefs[category]] ?? '').tr, style: t.bodySm)),
                ],
              ),
            ),
      ],
    );
  }
}

/// "★ 4.6 · 12 reviews", or "No reviews yet".
class CpRatingLine extends StatelessWidget {
  final CpProfile profile;
  final bool compact;

  const CpRatingLine({super.key, required this.profile, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final double? rating = profile.rating;
    if (rating == null) return Text("No reviews yet".tr, style: t.caption.copyWith(color: c.textMuted));
    final String count = profile.reviewCount == 1 ? "1 review".tr : '@n reviews'.trParams({'n': '${profile.reviewCount}'});
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.star_rounded, size: compact ? 14 : 16, color: c.warning),
        const DsGap(DsSpace.xxs),
        Text(rating.toStringAsFixed(1), style: (compact ? t.caption : t.bodySm).copyWith(fontWeight: FontWeight.w600)),
        if (!compact) Text(' · $count', style: t.caption.copyWith(color: c.textSecondary)) else Text(' (${profile.reviewCount})', style: t.caption.copyWith(color: c.textMuted)),
      ],
    );
  }
}

/// A person's photo and first name, their rating and [role] under it.
class CpPersonLine extends StatelessWidget {
  final String uid;
  final String role;
  final double size;
  final bool showRating;

  const CpPersonLine({super.key, required this.uid, required this.role, this.size = 40, this.showRating = true});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return FutureBuilder<CpProfile>(
      future: CarpoolService.profile(uid),
      builder: (context, snap) {
        final CpProfile p = snap.data ?? const CpProfile();
        return Row(
          children: [
            DsAvatar(imageUrl: p.photo.isEmpty ? null : p.photo, name: p.firstName, size: size),
            const DsGap(DsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          p.firstName.isEmpty ? (snap.connectionState == ConnectionState.done ? '-' : '...') : p.firstName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.bodyStrong,
                        ),
                      ),
                      if (showRating && p.rating != null) ...[const DsGap(DsSpace.xs), CpRatingLine(profile: p, compact: true)],
                    ],
                  ),
                  Text(
                    role,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: c.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The driver on a ride's page (phase 1 3.4): photo, first name, rating,
/// bio and travel preferences.
class CpDriverCard extends StatelessWidget {
  final String uid;
  final bool own;

  const CpDriverCard({super.key, required this.uid, this.own = false});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return FutureBuilder<CpProfile>(
      future: CarpoolService.profile(uid),
      builder: (context, snap) {
        final CpProfile p = snap.data ?? const CpProfile();
        return Column(
          key: const Key('cp_driver_card'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                DsAvatar(imageUrl: p.photo.isEmpty ? null : p.photo, name: p.firstName, size: 52),
                const DsGap(DsSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        own ? "You".tr : (p.firstName.isEmpty ? (snap.connectionState == ConnectionState.done ? '-' : '...') : p.firstName),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.titleSm,
                      ),
                      const DsGap(DsSpace.xxs),
                      CpRatingLine(profile: p),
                    ],
                  ),
                ),
              ],
            ),
            if (p.bio.isNotEmpty) ...[
              const DsGap(DsSpace.sm),
              Text(
                cpIsolate(context, p.bio),
                key: const Key('cp_driver_bio'),
                style: t.body.copyWith(color: c.textSecondary),
              ),
            ],
            if (p.preferences.isNotEmpty) ...[const DsGap(DsSpace.sm), CpPreferencesView(prefs: p.preferences)],
          ],
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// The route: list and map
// -----------------------------------------------------------------------------

/// The terms (phase 2 3.4) in a note.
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
                        if (points[i].address.isNotEmpty && points[i].address != points[i].name)
                          Text(
                            points[i].address,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: t.caption.copyWith(color: c.textMuted),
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

/// A ride's route on a map (phase 1 3.4; OSM or Google, per the app's
/// setting): a marker per place ([pickup] and [dropoff] marked), the road
/// ([path], else straight lines between the places).
class CpRouteMap extends StatelessWidget {
  /// Off in widget tests (a map is a platform view).
  @visibleForTesting
  static bool enabled = true;

  final List<CpPoint> points;
  final List<CpPoint> path;
  final int? pickup;
  final int? dropoff;
  final double height;

  const CpRouteMap({super.key, required this.points, this.path = const [], this.pickup, this.dropoff, this.height = 200});

  @override
  Widget build(BuildContext context) {
    final List<CpPoint> places = [
      for (final CpPoint p in points)
        if (p.located) p,
    ];
    if (places.isEmpty || !enabled) return const SizedBox.shrink();
    final c = context.dsColors;
    final List<CpPoint> line = path.length > 1 ? path : places;
    final List<CpPoint> all = [...places, ...line];
    final double minLat = all.map((p) => p.latitude!).reduce(min), maxLat = all.map((p) => p.latitude!).reduce(max);
    final double minLng = all.map((p) => p.longitude!).reduce(min), maxLng = all.map((p) => p.longitude!).reduce(max);
    final double lat = (minLat + maxLat) / 2, lng = (minLng + maxLng) / 2;
    final double zoom = cpZoomFor(max(maxLat - minLat, maxLng - minLng));
    bool marked(int i) => i == (pickup ?? 0) || i == (dropoff ?? points.length - 1);
    return ClipRRect(
      key: const Key('cp_route_map'),
      borderRadius: DsRadius.brLg,
      child: SizedBox(
        height: height,
        child: Constant.selectedMapType == 'osm'
            ? fm.FlutterMap(
                options: fm.MapOptions(initialCenter: ll.LatLng(lat, lng), initialZoom: zoom),
                children: [
                  fm.TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.app.spideli.customer.services'),
                  fm.PolylineLayer(
                    polylines: [
                      fm.Polyline(points: [for (final CpPoint p in line) ll.LatLng(p.latitude!, p.longitude!)], strokeWidth: 4, color: c.brand),
                    ],
                  ),
                  fm.MarkerLayer(
                    markers: [
                      for (int i = 0; i < points.length; i++)
                        if (points[i].located)
                          fm.Marker(
                            point: ll.LatLng(points[i].latitude!, points[i].longitude!),
                            width: 34,
                            height: 34,
                            child: Tooltip(
                              message: points[i].name,
                              child: Icon(Icons.location_on, size: 32, color: marked(i) ? c.danger : c.brand),
                            ),
                          ),
                    ],
                  ),
                ],
              )
            : gmap.GoogleMap(
                initialCameraPosition: gmap.CameraPosition(target: gmap.LatLng(lat, lng), zoom: zoom),
                zoomControlsEnabled: false,
                myLocationButtonEnabled: false,
                mapToolbarEnabled: false,
                markers: {
                  for (int i = 0; i < points.length; i++)
                    if (points[i].located)
                      gmap.Marker(
                        markerId: gmap.MarkerId('cp$i'),
                        position: gmap.LatLng(points[i].latitude!, points[i].longitude!),
                        infoWindow: gmap.InfoWindow(title: points[i].name),
                        icon: gmap.BitmapDescriptor.defaultMarkerWithHue(marked(i) ? gmap.BitmapDescriptor.hueRed : gmap.BitmapDescriptor.hueOrange),
                      ),
                },
                polylines: {
                  gmap.Polyline(polylineId: const gmap.PolylineId('route'), points: [for (final CpPoint p in line) gmap.LatLng(p.latitude!, p.longitude!)], width: 4, color: c.brand),
                },
              ),
      ),
    );
  }
}

/// A map zoom that shows a span of [degrees].
double cpZoomFor(double degrees) {
  if (degrees > 20) return 2;
  if (degrees > 5) return 4.5;
  if (degrees > 2) return 6;
  if (degrees > 1) return 7;
  if (degrees > 0.4) return 8.5;
  if (degrees > 0.2) return 9.5;
  if (degrees > 0.05) return 11.5;
  return 13;
}

/// − n + between [min] and [max].
class CpSeatsStepper extends StatelessWidget {
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  final String keyPrefix;
  final String? lessLabel;
  final String? moreLabel;

  const CpSeatsStepper({super.key, required this.value, this.min = 1, required this.max, required this.onChanged, this.keyPrefix = 'cp_seats', this.lessLabel, this.moreLabel});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DsIconButton(
          key: Key('${keyPrefix}_minus'),
          icon: Icons.remove_rounded,
          semanticLabel: lessLabel ?? "Fewer seats".tr,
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
          semanticLabel: moreLabel ?? "More seats".tr,
          variant: DsIconButtonVariant.outlined,
          onPressed: value < max ? () => onChanged(value + 1) : null,
        ),
      ],
    );
  }
}

/// The colour of each service on the Carpool home (client point 70, 16 Dec
/// 2026), so riding and sending a parcel never look alike. Passengers keep
/// the Carpool section's colour (the admin's); parcels take the design
/// system's info blue, or its amber when the section's colour is itself a
/// blue, cyan or teal (less than [minHueGap] degrees from the info blue).
/// Filled elements use [solid]: their text reads at 4.5:1 at least.
abstract final class CpModeColors {
  /// The fewest degrees of hue between the two services' colours.
  static const double minHueGap = 40;

  /// "Find a ride": the section's colour.
  static DsToneColors ride(DsColors c) => c.tone(DsTone.brand);

  /// "Send a parcel": info, or warning beside a section in info's hues.
  /// [c] is the page's colours, outside any [DsAccentScope] of a service.
  static DsToneColors parcel(DsColors c) => c.tone(hueGap(c.brand, c.info) < minHueGap ? DsTone.warning : DsTone.info);

  /// A fill of [a] and the text on it, at least 4.5:1 apart: [a]'s main and
  /// its own text when they read, else the main deepened until white text
  /// does (the live pink is 4.4:1 with white, the light info blue 3.6:1).
  static ({Color fill, Color on}) solid(DsToneColors a) =>
      DsColors.contrast(a.main, a.onMain) >= 4.5 ? (fill: a.main, on: a.onMain) : (fill: DsColors.readableOn(a.main, Colors.white), on: Colors.white);

  /// The hues of [a] and [b] apart, 0 to 180 degrees; 180 when either is
  /// nearly grey (no hue to be confused with).
  @visibleForTesting
  static double hueGap(Color a, Color b) {
    final HSLColor x = HSLColor.fromColor(a);
    final HSLColor y = HSLColor.fromColor(b);
    if (x.saturation < 0.15 || y.saturation < 0.15) return 180;
    final double d = (x.hue - y.hue).abs() % 360;
    return d > 180 ? 360 - d : d;
  }
}

// -----------------------------------------------------------------------------
// Parcels (phase 3; item types, quantities, requests and offers: phase 5)
// -----------------------------------------------------------------------------

/// The Font Awesome 6 icon of each Font Awesome 4 name an item type may have
/// (phase 5 2.8).
const Map<String, FaIconData> cpItemIcons = {
  'fa-cube': FontAwesomeIcons.cube,
  'fa-cubes': FontAwesomeIcons.cubes,
  'fa-archive': FontAwesomeIcons.boxArchive,
  'fa-suitcase': FontAwesomeIcons.suitcase,
  'fa-briefcase': FontAwesomeIcons.briefcase,
  'fa-shopping-bag': FontAwesomeIcons.bagShopping,
  'fa-shopping-basket': FontAwesomeIcons.basketShopping,
  'fa-shopping-cart': FontAwesomeIcons.cartShopping,
  'fa-gift': FontAwesomeIcons.gift,
  'fa-file-text': FontAwesomeIcons.fileLines,
  'fa-envelope': FontAwesomeIcons.envelope,
  'fa-book': FontAwesomeIcons.book,
  'fa-mobile': FontAwesomeIcons.mobileScreenButton,
  'fa-laptop': FontAwesomeIcons.laptop,
  'fa-desktop': FontAwesomeIcons.desktop,
  'fa-tablet': FontAwesomeIcons.tabletScreenButton,
  'fa-television': FontAwesomeIcons.tv,
  'fa-camera': FontAwesomeIcons.camera,
  'fa-headphones': FontAwesomeIcons.headphones,
  'fa-gamepad': FontAwesomeIcons.gamepad,
  'fa-plug': FontAwesomeIcons.plug,
  'fa-diamond': FontAwesomeIcons.gem,
  'fa-clock-o': FontAwesomeIcons.clock,
  'fa-shirtsinbulk': FontAwesomeIcons.shirt,
  'fa-cutlery': FontAwesomeIcons.utensils,
  'fa-coffee': FontAwesomeIcons.mugHot,
  'fa-birthday-cake': FontAwesomeIcons.cakeCandles,
  'fa-lemon-o': FontAwesomeIcons.lemon,
  'fa-glass': FontAwesomeIcons.martiniGlass,
  'fa-medkit': FontAwesomeIcons.kitMedical,
  'fa-heartbeat': FontAwesomeIcons.heartPulse,
  'fa-flask': FontAwesomeIcons.flask,
  'fa-bed': FontAwesomeIcons.bed,
  'fa-home': FontAwesomeIcons.house,
  'fa-wrench': FontAwesomeIcons.wrench,
  'fa-cogs': FontAwesomeIcons.gears,
  'fa-paw': FontAwesomeIcons.paw,
  'fa-car': FontAwesomeIcons.car,
  'fa-bicycle': FontAwesomeIcons.bicycle,
  'fa-music': FontAwesomeIcons.music,
  'fa-paint-brush': FontAwesomeIcons.paintbrush,
  'fa-leaf': FontAwesomeIcons.leaf,
  'fa-truck': FontAwesomeIcons.truck,
  'fa-key': FontAwesomeIcons.key,
  'fa-money': FontAwesomeIcons.moneyBill,
  'fa-tags': FontAwesomeIcons.tags,
  'fa-child': FontAwesomeIcons.child,
  'fa-futbol-o': FontAwesomeIcons.futbol,
  'fa-umbrella': FontAwesomeIcons.umbrella,
};

/// The icon of an item type's [name] ("fa-mobile"); anything else: a cube.
FaIconData cpItemIcon(String name) => cpItemIcons[name.trim().toLowerCase()] ?? FontAwesomeIcons.cube;

/// An item type's icon on a soft brand square.
class CpItemIcon extends StatelessWidget {
  final String icon;
  final double size;

  const CpItemIcon(this.icon, {super.key, this.size = 32});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(DsRadius.sm)),
      child: FaIcon(cpItemIcon(icon), size: size * 0.5, color: c.brand),
    );
  }
}

/// An item type: its icon and its name.
/// [text] from the data (an item type's title, a region, a name, a phone
/// number, what someone wrote) in its own bidirectional isolate when the
/// page reads right to left: it keeps its own direction inside the page's.
/// In Arabic, "Documents · 800 FCFA لكل كغ" made the Latin title and the
/// amount one left-to-right run, so "لكل كغ" stood beside "Documents"
/// instead of the price, and a driver's French note showed its full stop
/// first (AVD, 10 Dec 2026); after an Arabic name, "+237 677001122" would
/// show as "677001122 237+". Each line is isolated on its own (a line break
/// ends an isolate). Left-to-right pages get [text] as it is.
String cpIsolate(BuildContext context, String text) {
  if (text.isEmpty || Directionality.maybeOf(context) != ui.TextDirection.rtl) return text;
  return text.split('\n').map((l) => l.isEmpty ? l : '\u2068$l\u2069').join('\n');
}

class CpItemTypeLabel extends StatelessWidget {
  final String icon;
  final String title;
  final String? detail;
  final double size;

  const CpItemTypeLabel({super.key, required this.icon, required this.title, this.detail, this.size = 28});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Row(
      children: [
        CpItemIcon(icon, size: size),
        const DsGap(DsSpace.sm),
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: cpIsolate(context, title), style: t.bodyStrong),
                if (detail != null && detail!.isNotEmpty)
                  TextSpan(
                    text: ' · $detail',
                    style: t.body.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// [kg] as "4 kg", "2.5 kg".
String cpKg(num kg) => '@kg kg'.trParams({'kg': CpRules.kgText(kg)});

/// [quantity] in its unit (phase 5 3.2): "4 kg", "2 item(s)", "1 bag(s) of
/// 23 kg" (a bag without a size counts per item).
String cpQuantity(String unit, num quantity, {num? bagKg}) {
  final String n = CpRules.quantityText(quantity);
  if (unit == CpUnit.kg) return '@kg kg'.trParams({'kg': n});
  if (unit == CpUnit.bag && bagKg != null) return '@n bag(s) of @kg kg'.trParams({'n': n, 'kg': CpRules.kgText(bagKg)});
  return '@n item(s)'.trParams({'n': n});
}

/// [price] per unit: "1,000 FCFA per kg", "5,000 FCFA per item", "8,000
/// FCFA per bag of 23 kg".
String cpPerUnit(String price, String unit, {num? bagKg}) {
  if (unit == CpUnit.kg) return '@price per kg'.trParams({'price': price});
  if (unit == CpUnit.bag && bagKg != null) return '@price per bag of @kg kg'.trParams({'price': price, 'kg': CpRules.kgText(bagKg)});
  return '@price per item'.trParams({'price': price});
}

/// What a quantity field asks: the weight, the items or the bags.
String cpQuantityLabel(CpItemType t) => switch (t.countUnit) {
  CpUnit.kg => "Weight (kg)".tr,
  CpUnit.bag => '@kg kg bags'.trParams({'kg': CpRules.kgText(t.bagKg ?? 0)}),
  _ => "Number of items".tr,
};

/// "Needed between 12 Dec – 15 Dec 2026".
String cpWindow(DateTime? from, DateTime? to) {
  if (from == null || to == null) return '-';
  final DateTime a = from.toLocal(), b = to.toLocal();
  final String first = DateFormat(a.year == b.year ? 'd MMM' : 'd MMM yyyy').format(a);
  return '@from – @to'.trParams({'from': first, 'to': DateFormat('d MMM yyyy').format(b)});
}

/// "Posted today", "Posted 1 day ago", "Posted 3 days ago".
String cpPosted(DateTime? at) {
  final int days = CpRules.daysSince(at, CarpoolService.clock());
  if (days == 0) return "Posted today".tr;
  return days == 1 ? "Posted 1 day ago".tr : 'Posted @n days ago'.trParams({'n': '$days'});
}

/// A request's state as its sender sees it (phase 5 3.4.6).
(String, DsTone) cpRequestState(CpParcelRequest r) => switch (r.stateAt(CarpoolService.clock())) {
  CpRequestStatus.open => ("cp_request_open".tr, DsTone.brand),
  CpRequestStatus.accepted => ("Offer accepted".tr, DsTone.success),
  CpRequestStatus.cancelled => (r.cancelledBy == 'admin' ? "Closed by Spideli".tr : "cp_request_closed".tr, DsTone.neutral),
  CpRequestStatus.expired => ("cp_request_expired".tr, DsTone.warning),
  _ => ("-", DsTone.neutral),
};

/// An offer's state (phase 5 2.6): the sender's words when [sender].
(String, DsTone) cpOfferState(CpParcelOffer o, {bool sender = false}) => switch (o.status) {
  CpOfferStatus.pending => ((sender ? "New offer" : "Waiting for the sender").tr, DsTone.info),
  CpOfferStatus.accepted => ("cp_offer_accepted".tr, DsTone.success),
  CpOfferStatus.declined => ("Not chosen".tr, DsTone.neutral),
  CpOfferStatus.withdrawn => ("cp_offer_withdrawn".tr, DsTone.neutral),
  _ => ("-", DsTone.neutral),
};

/// What a parcel is (phase 5 3.2): its item type ([icon]: the type's, when
/// known), its quantity in its unit, contents, receiver, the part of the
/// route and the price per unit.
class CpParcelLines extends StatelessWidget {
  final CpBooking parcel;
  final String Function(num) money;
  final String icon;

  const CpParcelLines({super.key, required this.parcel, required this.money, this.icon = CpItemType.defaultIcon});

  @override
  Widget build(BuildContext context) {
    final CpBooking b = parcel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (b.categoryTitle.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
            child: CpItemTypeLabel(key: Key('cp_parcel_type_${b.id}'), icon: icon, title: b.categoryTitle),
          ),
        _cpLine(context, "Quantity".tr, cpQuantity(b.countUnit, b.quantity, bagKg: b.bagKg), key: Key('cp_parcel_quantity_${b.id}')),
        if (b.contents.isNotEmpty) _cpLine(context, "Contents".tr, cpIsolate(context, b.contents)),
        if (b.receiverName.isNotEmpty || b.receiverPhone.isNotEmpty)
          _cpLine(context, "Receiver".tr, [b.receiverName, b.receiverPhone].where((s) => s.isNotEmpty).map((s) => cpIsolate(context, s)).join(' · '), key: Key('cp_parcel_receiver_${b.id}')),
        _cpLine(context, "Route".tr, '${b.pickup.name} → ${b.dropoff.name}'),
        if (b.unitPrice > 0 && !b.fromOffer) _cpLine(context, "Price per unit".tr, cpPerUnit(money(b.unitPrice), b.countUnit, bagKg: b.bagKg)),
      ],
    );
  }
}

/// The item types a ride carries with room left (phase 5 3.4.1): icon, name,
/// price per unit and what is left; [only]: that type alone.
class CpParcelOffersList extends StatelessWidget {
  final CpRide ride;
  final Map<String, CpItemType> types;
  final String? only;

  const CpParcelOffersList({super.key, required this.ride, required this.types, this.only});

  @override
  Widget build(BuildContext context) {
    final List<CpParcelLine> lines = [
      for (final CpParcelLine l in CpRules.offeredLines(ride, types, const CpParcelSettings(enabled: true)))
        if (only == null || l.categoryId == only) l,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final CpParcelLine l in lines)
          Padding(
            key: Key('cp_ride_line_${ride.id}_${l.categoryId}'),
            padding: const EdgeInsets.only(top: DsSpace.xs),
            child: CpItemTypeLabel(
              icon: types[l.categoryId]?.icon ?? CpItemType.defaultIcon,
              title: types[l.categoryId]?.title ?? '-',
              size: 24,
              detail: [
                cpPerUnit(
                  cpMoney(l.price, regionId: ride.regionId, currency: ride.currency),
                  types[l.categoryId]?.countUnit ?? CpUnit.item,
                  bagKg: types[l.categoryId]?.bagKg,
                ),
                '@left left'.trParams({'left': cpQuantity(types[l.categoryId]?.countUnit ?? CpUnit.item, ride.leftOf(l.categoryId), bagKg: types[l.categoryId]?.bagKg)}),
              ].join(' · '),
            ),
          ),
      ],
    );
  }
}

/// A shipping request in a list (phase 5 3.4.1): the sender, the contents,
/// from → to, the item type and quantity, the budget, the window, when it
/// was posted, and "Make an offer" (the sender's own: "See the offers").
class CpRequestCard extends StatelessWidget {
  final CpParcelRequest request;
  final VoidCallback onTap;

  const CpRequestCard({super.key, required this.request, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final CpParcelRequest r = request;
    final bool own = r.senderId == CarpoolService.uid;
    return DsCard.outlined(
      key: Key('cp_request_${r.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: CpPersonLine(uid: r.senderId, role: own ? "Your request".tr : cpPosted(r.createdAt), size: 32, showRating: false),
              ),
              if (r.budget != null) ...[
                const DsGap(DsSpace.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      cpMoney(r.budget!, regionId: r.regionId, currency: r.currency),
                      key: Key('cp_request_budget_${r.id}'),
                      style: t.titleSm.copyWith(color: c.brandStrong),
                    ),
                    Text("Budget".tr, style: t.caption.copyWith(color: c.textMuted)),
                  ],
                ),
              ],
            ],
          ),
          const DsGap(DsSpace.sm),
          Text('${r.from.name} → ${r.to.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
          const DsGap(DsSpace.xxs),
          Text(
            cpIsolate(context, r.contents),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.body.copyWith(color: c.textSecondary),
          ),
          const DsGap(DsSpace.sm),
          CpItemTypeLabel(
            icon: r.categoryIcon,
            title: r.categoryTitle,
            detail: cpQuantity(r.countUnit, r.quantity, bagKg: r.bagKg),
            size: 24,
          ),
          const DsGap(DsSpace.xs),
          Text('Needed between @dates'.trParams({'dates': cpWindow(r.dateFrom, r.dateTo)}), style: t.caption.copyWith(color: c.textSecondary)),
          if (own) Text(cpPosted(r.createdAt), style: t.caption.copyWith(color: c.textMuted)),
          const DsGap(DsSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DsButton.tonal(
              key: Key('cp_request_open_${r.id}'),
              label: (own ? "See the offers" : "Make an offer").tr,
              size: DsButtonSize.sm,
              icon: own ? Icons.list_alt_rounded : Icons.local_offer_outlined,
              onPressed: onTap,
            ),
          ),
        ],
      ),
    );
  }
}

/// A label and its value, the value in a column after the label. Its lines
/// start where a one-line value starts (end-aligned, a value on two lines
/// moved its lines right of the others; AVD, 10 Dec 2026). The parcel, ride
/// and request pages have the same rows.
Widget _cpLine(BuildContext context, String label, String value, {Key? key}) {
  final c = context.dsColors;
  final t = context.dsText;
  return Padding(
    key: key,
    padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Text(label, style: t.body.copyWith(color: c.textSecondary)),
        ),
        const DsGap(DsSpace.sm),
        Flexible(
          flex: 4,
          child: Text(value, textAlign: TextAlign.start, style: t.bodyStrong),
        ),
      ],
    ),
  );
}

/// The traveller's side of a parcel's delivery code (phase 3 3.2): where it
/// stands, or nothing for a parcel not accepted.
class CpCodeState extends StatelessWidget {
  final CpBooking parcel;

  const CpCodeState({super.key, required this.parcel});

  @override
  Widget build(BuildContext context) {
    final CpBooking b = parcel;
    final (String text, DsTone tone, IconData icon)? s = switch (CpRules.codeState(b)) {
      'checking' => ("Checking the code… Spideli confirms it within 10 minutes.".tr, DsTone.info, Icons.hourglass_top_rounded),
      'wrong' => ('Wrong code (@n/5). Ask the receiver for the code again.'.trParams({'n': '${b.deliveryCodeAttempts}'}), DsTone.danger, Icons.error_outline_rounded),
      'locked' => ("Too many wrong codes. Spideli will check this parcel with you and the sender.".tr, DsTone.warning, Icons.lock_outline_rounded),
      'delivered' => ("Delivered. You are paid for this parcel, minus Spideli's commission.".tr, DsTone.success, Icons.check_circle_outline_rounded),
      'waiting' => ("When you hand the parcel over, type the 6-digit code the receiver gives you.".tr, DsTone.neutral, Icons.pin_outlined),
      _ => null,
    };
    if (s == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.xs),
      child: DsInlineAlert(key: Key('cp_code_state_${b.id}'), tone: s.$2, icon: s.$3, message: s.$1),
    );
  }
}

/// Asks the traveller for the 6-digit delivery code; null when they go back.
Future<String?> cpAskDeliveryCode() => Get.dialog<String>(const _CpCodeDialog(), barrierColor: DsColors.resolve(Get.isDarkMode).scrim, transitionDuration: DsMotion.base);

class _CpCodeDialog extends StatefulWidget {
  const _CpCodeDialog();

  @override
  State<_CpCodeDialog> createState() => _CpCodeDialogState();
}

class _CpCodeDialogState extends State<_CpCodeDialog> {
  final TextEditingController _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _send() {
    final String code = _code.text.trim();
    if (!CpRules.validDeliveryCode(code)) {
      setState(() {
        _error = "The delivery code has 6 digits.".tr;
      });
      return;
    }
    Get.back(result: code);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final c = context.dsColors;
    return DsDialog(
      title: "Enter the delivery code".tr,
      icon: Icons.pin_outlined,
      tone: DsTone.brand,
      primaryLabel: "Confirm delivery".tr,
      onPrimary: _send,
      secondaryLabel: "Back".tr,
      onSecondary: () => Get.back(),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("Ask the receiver for the 6-digit code the sender gave them. Spideli checks it and pays you.".tr, style: t.bodySm.copyWith(color: c.textSecondary)),
          const DsGap(DsSpace.md),
          DsTextField(
            key: const Key('cp_code_field'),
            controller: _code,
            label: "Delivery code".tr,
            keyboardType: TextInputType.number,
            maxLength: cpDeliveryCodeLength,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            errorText: _error,
            autofocus: true,
            onSubmitted: (_) => _send(),
          ),
        ],
      ),
    );
  }
}

/// A ride in the search's results: when, from the pick-up to the drop-off,
/// the price of the [seats] asked (phase 1 3.3), the seats left, women only,
/// the driver (rating) and the car (never its plate).
class CpRideCard extends StatelessWidget {
  final CpMatch match;
  final int seats;
  final VoidCallback onTap;

  /// A parcel search (phase 5 3.4.1): the item types the ride carries
  /// ([types]: every item type by id) with their price per unit and what is
  /// left; with [itemTypeId] and [quantity], the price of that parcel.
  final bool parcel;
  final Map<String, CpItemType> types;
  final String? itemTypeId;
  final num? quantity;

  const CpRideCard({super.key, required this.match, required this.onTap, this.seats = 1, this.parcel = false, this.types = const {}, this.itemTypeId, this.quantity});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final CpRide r = match.ride;
    final List<CpPoint> points = r.points;
    final int via = match.dropoffIndex - match.pickupIndex - 1;
    final int n = max(1, seats);
    final CpItemType? type = itemTypeId == null ? null : types[itemTypeId];
    final CpParcelLine? line = type == null ? null : r.lineOf(type.id);
    final num? q = quantity ?? (type == null ? null : CpRules.shownQuantity(r, type));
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
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (parcel) ...[
                    if (line != null && q != null) ...[
                      Text(
                        cpMoney(match.parcelPrice(line, q), regionId: r.regionId, currency: r.currency),
                        key: Key('cp_ride_price_${r.id}'),
                        style: t.title.copyWith(color: c.brandStrong),
                      ),
                      Text(
                        'for @quantity'.trParams({'quantity': cpQuantity(type!.countUnit, q, bagKg: type.bagKg)}),
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ] else ...[
                    Text(
                      cpMoney(match.total(n), regionId: r.regionId, currency: r.currency),
                      key: Key('cp_ride_price_${r.id}'),
                      style: t.title.copyWith(color: c.brandStrong),
                    ),
                    if (n > 1) Text('for @n seats'.trParams({'n': '$n'}), style: t.caption.copyWith(color: c.textMuted)),
                  ],
                ],
              ),
            ],
          ),
          const DsGap(DsSpace.sm),
          Row(
            children: [
              Expanded(
                child: CpPersonLine(uid: r.driverId, role: r.vehicle.label.isEmpty ? "cp_driver".tr : r.vehicle.label, size: 32),
              ),
              if (!parcel) DsBadge(label: r.seatsLeft == 1 ? "1 seat left".tr : '@n seats left'.trParams({'n': '${r.seatsLeft}'}), tone: DsTone.brand, small: true, icon: Icons.event_seat_outlined),
            ],
          ),
          if (parcel) CpParcelOffersList(ride: r, types: types, only: itemTypeId),
          if (r.womenOnly) ...[
            const DsGap(DsSpace.xs),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DsBadge(key: Key('cp_ride_women_${r.id}'), label: "Women only".tr, tone: DsTone.info, small: true, icon: Icons.female_rounded),
            ),
          ],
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
    TransactionGuard.show(e, refused: cpProblemText(e.problem));
    return;
  }
  if (e is StateError && e.message == 'not_allowed') {
    TransactionGuard.show(e, refused: refused);
    return;
  }
  debugPrint('carpool: action failed (${e.runtimeType})');
  TransactionGuard.show(e);
}

// -----------------------------------------------------------------------------
// Places (phase 1 3.3, 3.5): Google's search, the map, the published rides'
// -----------------------------------------------------------------------------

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

/// A place found with Google's search: its name (else the first part of its
/// address), its address. Never one address component taken blindly (the
/// shared place rule): the place's own name and formatted address only.
/// Its country ([countryCode], [cpCountryOf] of its address components) is
/// kept for the ride's region (client point 68), never shown nor written.
@visibleForTesting
CpPoint? cpPointFromPlace({required String name, String? formattedAddress, double? latitude, double? longitude, String? countryCode}) {
  if (latitude == null || longitude == null) return null;
  final String address = cleanAddressPart(formattedAddress);
  final String first = address.split(',').map((x) => x.trim()).firstWhere((x) => x.isNotEmpty, orElse: () => '');
  final String title = name.trim().isNotEmpty ? name.trim() : first;
  return CpPoint(
    name: title.isEmpty ? '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}' : title,
    address: address,
    latitude: latitude,
    longitude: longitude,
    countryCode: CpRules.isoCountry(countryCode),
  );
}

/// The country of a place Google found (its address component of type
/// "country": "CM"); '' when it has none.
@visibleForTesting
String cpCountryOf(List<AddressComponent> parts) => CpRules.isoCountry(parts.where((c) => c.types.contains('country')).firstOrNull?.shortName);

/// Google's place search; null when nothing was chosen or it failed (told).
Future<CpPoint?> _searchGooglePlace() async {
  final BuildContext? context = Get.context;
  if (context == null) return null;
  String? failure;
  try {
    final Prediction? p = await PlacesAutocomplete.show(
      context: context,
      apiKey: Constant.mapAPIKey,
      mode: Mode.overlay,
      language: Get.locale?.languageCode ?? 'en',
      hint: "Search a place".tr,
      onError: (r) => failure = r.errorMessage ?? r.status,
    );
    if (p?.placeId == null) {
      if (failure != null) ShowToastDialog.showToast("Could not search the places. Choose the place on the map.".tr);
      return null;
    }
    final PlacesDetailsResponse detail = await GoogleMapsPlaces(apiKey: Constant.mapAPIKey).getDetailsByPlaceId(p!.placeId!, language: Get.locale?.languageCode ?? 'en');
    final PlaceDetails result = detail.result;
    final CpPoint? point = detail.isOkay
        ? cpPointFromPlace(
            name: result.name,
            formattedAddress: result.formattedAddress,
            latitude: result.geometry?.location.lat,
            longitude: result.geometry?.location.lng,
            countryCode: cpCountryOf(result.addressComponents),
          )
        : null;
    if (point == null) ShowToastDialog.showToast("Could not read this place. Choose it on the map.".tr);
    return point;
  } catch (e) {
    debugPrint('carpool: place search failed (${e.runtimeType})');
    ShowToastDialog.showToast("Could not search the places. Choose the place on the map.".tr);
    return null;
  }
}

/// A place for the search or a new ride: one found with Google's search,
/// one chosen on the map (the app's location picker), or one of [known]
/// (the places of the rides already published). Null when none was chosen.
/// The first two carry their country when Google or the map's address gives
/// it ([CpPoint.countryCode]); a published ride's place does not.
Future<CpPoint?> pickCarpoolPlace({required String title, required List<CpPoint> known}) async {
  final Object? chosen = await DsBottomSheet.show<Object>(
    title: title,
    child: _CpPlaceSheet(known: known),
  );
  if (chosen is CpPoint) return chosen;
  if (chosen == 'search') return _searchGooglePlace();
  if (chosen != 'map') return null;
  final dynamic value = await Get.to(() => const LocationPickerScreen());
  if (value is! SelectedLocationModel || value.latLng == null) return null;
  final double lat = value.latLng!.latitude, lng = value.latLng!.longitude;
  final String name = cpPlaceName(value);
  final String address = value.address == null ? '' : Utils.formatAddress(selectedLocation: value);
  return CpPoint(
    name: name.isEmpty ? '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}' : name,
    address: address,
    latitude: lat,
    longitude: lng,
    countryCode: CpRules.isoCountry(value.address?.isoCountryCode),
  );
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
            key: const Key('cp_place_search'),
            title: "Search a place".tr,
            subtitle: "A town, a district, a station...".tr,
            leadingIcon: Icons.search_rounded,
            leadingTone: DsTone.brand,
            showChevron: true,
            onTap: () => Get.back(result: 'search'),
          ),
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
              subtitle: p.address.isEmpty || p.address == p.name ? null : p.address,
              leadingIcon: Icons.place_outlined,
              onTap: () => Get.back(result: p),
            ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Reviews, complaints, SOS (phase 1 2.7, 3.6, 3.7)
// -----------------------------------------------------------------------------

/// Asks for a rating (1 to 5 stars) and a comment about [name]; null when
/// the user does not rate.
Future<({int rating, String comment})?> cpAskReview({required String title, required String message}) => Get.dialog<({int rating, String comment})>(
  _CpReviewDialog(title: title, message: message),
  barrierColor: DsColors.resolve(Get.isDarkMode).scrim,
  transitionDuration: DsMotion.base,
);

class _CpReviewDialog extends StatefulWidget {
  final String title;
  final String message;

  const _CpReviewDialog({required this.title, required this.message});

  @override
  State<_CpReviewDialog> createState() => _CpReviewDialogState();
}

class _CpReviewDialogState extends State<_CpReviewDialog> {
  final TextEditingController _comment = TextEditingController();
  int _rating = 0;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return DsDialog(
      title: widget.title,
      message: widget.message,
      icon: Icons.star_outline_rounded,
      tone: DsTone.warning,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (int i = 1; i <= 5; i++)
                IconButton(
                  key: Key('cp_star_$i'),
                  tooltip: i == 1 ? "1 star".tr : '@n stars'.trParams({'n': '$i'}),
                  icon: Icon(i <= _rating ? Icons.star_rounded : Icons.star_outline_rounded, size: 34, color: i <= _rating ? c.warning : c.textDisabled),
                  onPressed: () => setState(() => _rating = i),
                ),
            ],
          ),
          const DsGap(DsSpace.sm),
          DsTextField(
            key: const Key('cp_review_comment'),
            controller: _comment,
            directionFromText: true,
            label: "Comment (optional)".tr,
            maxLines: 3,
            minLines: 2,
            maxLength: CpRules.maxReviewComment,
            bottomSpacing: 0,
          ),
        ],
      ),
      primaryLabel: "Send the review".tr,
      onPrimary: () {
        if (_rating < 1) {
          ShowToastDialog.showToast("Choose from 1 to 5 stars.".tr);
          return;
        }
        Get.back(result: (rating: _rating, comment: _comment.text.trim()));
      },
      secondaryLabel: "Not now".tr,
      onSecondary: () => Get.back(),
    );
  }
}

/// Asks what went wrong on a ride (a complaint to Spideli); null when the
/// user does not send one.
Future<({String title, String description})?> cpAskComplaint() =>
    Get.dialog<({String title, String description})>(const _CpComplaintDialog(), barrierColor: DsColors.resolve(Get.isDarkMode).scrim, transitionDuration: DsMotion.base);

class _CpComplaintDialog extends StatefulWidget {
  const _CpComplaintDialog();

  @override
  State<_CpComplaintDialog> createState() => _CpComplaintDialogState();
}

class _CpComplaintDialogState extends State<_CpComplaintDialog> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _description = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DsDialog(
      title: "Report a problem".tr,
      message: "Spideli's team reads every complaint and contacts you.".tr,
      icon: Icons.report_outlined,
      tone: DsTone.warning,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DsTextField(key: const Key('cp_complaint_title'), controller: _title, directionFromText: true, label: "Title".tr, maxLength: 80),
          DsTextField(key: const Key('cp_complaint_text'), controller: _description, directionFromText: true, label: "What happened?".tr, maxLines: 4, minLines: 3, maxLength: 1000, bottomSpacing: 0),
        ],
      ),
      primaryLabel: "Send".tr,
      onPrimary: () {
        if (_title.text.trim().isEmpty) {
          ShowToastDialog.showToast("Give the complaint a title.".tr);
          return;
        }
        if (_description.text.trim().isEmpty) {
          ShowToastDialog.showToast("Describe what happened.".tr);
          return;
        }
        Get.back(result: (title: _title.text.trim(), description: _description.text.trim()));
      },
      secondaryLabel: "Cancel".tr,
      onSecondary: () => Get.back(),
    );
  }
}

/// Sends an SOS for the ride [r] after the user confirms it.
Future<void> cpSendSos(CpRide r, {String bookingId = ''}) async {
  final bool sure = await DsDialog.confirm(
    title: "Send an SOS?".tr,
    message: "Spideli's team is alerted at once, with this ride and your position.".tr,
    confirmLabel: "Send the SOS".tr,
    cancelLabel: "Back".tr,
    destructive: true,
    icon: Icons.sos_rounded,
  );
  if (!sure) return;
  try {
    await CarpoolService.sendSos(r, bookingId: bookingId);
    ShowToastDialog.showToast("SOS sent. Spideli's team is alerted.".tr);
  } catch (e) {
    cpShowError(e, refused: "The SOS could not be sent. Call the emergency services.");
  }
}

/// The SOS button of a ride on the way.
class CpSosButton extends StatelessWidget {
  final CpRide ride;
  final String bookingId;

  const CpSosButton({super.key, required this.ride, this.bookingId = ''});

  @override
  Widget build(BuildContext context) => DsButton.dangerTonal(
    key: const Key('cp_sos'),
    label: "SOS".tr,
    icon: Icons.sos_rounded,
    size: DsButtonSize.sm,
    onPressed: () => cpSendSos(ride, bookingId: bookingId),
  );
}
