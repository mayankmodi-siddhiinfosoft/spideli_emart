import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/services/online_status_rules.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4,
// OF3 c): what the owner and driver screens may do, and what each write
// holds. Decided (spec D17-D21): only Spideli parcel orders are handed over,
// with their id, QR code and tracking; B sets its price per kg; the money
// goes through Spideli's server (never the app); B's driver scans the QR to
// collect; approved owners only.

/// Why a route or a handover did not go through; [message] is a
/// translation key.
class CrException implements Exception {
  final String message;

  const CrException(this.message);

  @override
  String toString() => 'CrException($message)';
}

/// A route the owner fills in (spec 3.1).
class CrRouteDraft {
  final CrPoint? from;
  final CrPoint? to;
  final List<CrPoint> stopOvers;
  final DateTime? departureAt;
  final num capacityKg;
  final num pricePerKg;
  final String notes;

  const CrRouteDraft({this.from, this.to, this.stopOvers = const [], this.departureAt, this.capacityKg = 0, this.pricePerKg = 0, this.notes = ''});
}

/// A position (the parcel's place now, its destination).
class CrPosition {
  final double latitude;
  final double longitude;

  const CrPosition(this.latitude, this.longitude);
}

/// A published route that goes the order's way (spec 3.2): where the parcel
/// gets on ([pickupIndex] in the route's points) and off.
class CrMatch {
  final CrRoute route;
  final int pickupIndex;
  final int dropoffIndex;

  /// False when the order has no position: the route is only in the region.
  final bool located;

  const CrMatch({required this.route, required this.pickupIndex, required this.dropoffIndex, this.located = true});
}

/// Whether B's driver may collect the scanned parcel (spec 3.4).
enum CrCollect {
  ok,

  /// No handover of this order for the driver's company.
  none,

  /// Not accepted by the company yet.
  notAccepted,

  /// Accepted, but Spideli has not taken the price from the sending company
  /// yet (within 10 minutes).
  notPaid,

  /// B chose another of its drivers.
  otherDriver,

  /// Collected already.
  collected,

  /// Refused, cancelled, failed or delivered: nothing to collect.
  ended,

  /// The order was completed or cancelled meanwhile.
  orderEnded,
}

abstract final class CrRules {
  /// "Going the order's way" (spec question 3, our choice): the route's
  /// start or a stop-over within this distance of the parcel's place, and a
  /// later stop-over or its end within it of the parcel's destination.
  static const double defaultRadiusKm = 25;
  static const num maxCapacityKg = 100000;
  static const int maxStopOvers = 5;
  static const int maxNotes = 500;

  /// The order statuses that end a parcel.
  static const List<String> endedStatuses = ['Order Completed', 'Order Cancelled', 'Order Rejected'];

  /// D21: an approved owner of a delivery company (`isOwner`,
  /// `isDocumentVerify`); an owner with Real Estate only has no parcels.
  static bool approvedOwner({required bool? isOwner, required bool? isDocumentVerify, List<String> modules = const []}) =>
      isOwner == true && isDocumentVerify == true && !OnlineStatusRules.isRealEstateOnly(modules);

  /// The great-circle distance in km.
  static double km(double lat1, double lng1, double lat2, double lng2) {
    const double r = 6371;
    double rad(double d) => d * pi / 180;
    final double dLat = rad(lat2 - lat1);
    final double dLng = rad(lng2 - lng1);
    final double a = sin(dLat / 2) * sin(dLat / 2) + cos(rad(lat1)) * cos(rad(lat2)) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * r * asin(min(1, sqrt(a)));
  }

  static num roundTo(num value, int decimals) {
    final num f = pow(10, decimals);
    return (value * f).round() / f;
  }

  /// [value] has at most [decimals] decimals.
  static bool fits(num value, int decimals) => (value * pow(10, decimals) - (value * pow(10, decimals)).round()).abs() < 1e-6;

  /// [kg] without a useless decimal: "4", "2.5".
  static String kgText(num kg) => kg == kg.roundToDouble() ? '${kg.round()}' : '${(kg * 10).round() / 10}';

  /// [kg] rounded up to 0.1 kg (0.04 -> 0.1, 2.25 -> 2.3, 2.2 stays 2.2).
  static num kgUp(num kg) {
    final int tenths = (kg * 10 - 1e-9).ceil();
    return tenths % 10 == 0 ? tenths ~/ 10 : tenths / 10;
  }

  // ---------------------------------------------------------------------------
  // Company B: its routes (spec 3.1)
  // ---------------------------------------------------------------------------

  /// The first problem of the route [d] (a translation key), or null.
  static String? routeProblem(CrRouteDraft d, {required DateTime now, required CrRegionSetting setting, int decimals = 0}) {
    if (!setting.enabled) return 'Routes between companies are not offered in your region.';
    if (d.from == null) return 'Choose where the route starts.';
    if (d.to == null) return 'Choose where the route ends.';
    final List<CrPoint> points = [d.from!, ...d.stopOvers, d.to!];
    for (int i = 0; i < points.length - 1; i++) {
      if (points[i].samePlace(points[i + 1])) return 'Two places in a row are the same.';
    }
    if (d.stopOvers.length > maxStopOvers) return 'At most 5 stop-overs.';
    if (d.departureAt == null) return 'Choose the departure day and time.';
    if (!d.departureAt!.isAfter(now)) return 'The departure must be later than now.';
    if (d.capacityKg <= 0) return 'Enter the room in kg.';
    if (d.capacityKg > maxCapacityKg) return 'A route carries at most 100000 kg.';
    if (d.pricePerKg < 0) return 'Enter your price per kg.';
    if (!fits(d.pricePerKg, decimals)) return decimals == 0 ? 'Prices in this currency are whole numbers.' : 'A price has at most 2 decimals.';
    if (d.notes.trim().length > maxNotes) return 'The notes are too long.';
    return null;
  }

  /// The new route's document (spec 2.2); never `bookedKg` (the server's).
  static Map<String, dynamic> newRoute(CrRouteDraft d, {required String id, required String ownerId, required String regionId, required String currency}) => {
    'id': id,
    'ownerId': ownerId,
    'regionId': regionId,
    'currency': currency,
    'from': d.from!.toJson(),
    'to': d.to!.toJson(),
    if (d.stopOvers.isNotEmpty) 'stopOvers': [for (final CrPoint p in d.stopOvers) p.toJson()],
    'departureAt': Timestamp.fromDate(d.departureAt!),
    'capacityKg': d.capacityKg,
    'pricePerKg': d.pricePerKg,
    if (d.notes.trim().isNotEmpty) 'notes': d.notes.trim(),
    'status': CrRouteStatus.published,
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  /// A new route's id: `crr_<ms>_<random>`.
  static String newRouteId(DateTime now, Random random) => 'crr_${now.millisecondsSinceEpoch}_${_random(random)}';

  /// A new handover's id: `crh_<ms>_<random>`.
  static String newHandoverId(DateTime now, Random random) => 'crh_${now.millisecondsSinceEpoch}_${_random(random)}';

  static String _random(Random random) {
    const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return String.fromCharCodes(Iterable.generate(8, (_) => chars.codeUnitAt(random.nextInt(chars.length))));
  }

  /// B cancels its published route: the server refunds every paid handover
  /// not collected yet and refuses the waiting ones.
  static bool canCancelRoute(CrRoute r, String uid) => uid.isNotEmpty && r.ownerId == uid && r.isPublished;

  /// B marks its route completed, once it has left.
  static bool canCompleteRoute(CrRoute r, String uid, DateTime now) => canCancelRoute(r, uid) && r.departureAt != null && !r.departureAt!.isAfter(now);

  static Map<String, dynamic> routeStatusWrite(String status) => {'status': status, 'updatedAt': FieldValue.serverTimestamp()};

  // ---------------------------------------------------------------------------
  // Company A: hand an order over (spec 3.2)
  // ---------------------------------------------------------------------------

  /// The order's place now and its destination: the sender's and the
  /// receiver's positions.
  static CrPosition? originOf(ParcelOrderModel o) =>
      o.senderLatLong?.latitude == null || o.senderLatLong?.longitude == null ? null : CrPosition(o.senderLatLong!.latitude!, o.senderLatLong!.longitude!);

  static CrPosition? destinationOf(ParcelOrderModel o) =>
      o.receiverLatLong?.latitude == null || o.receiverLatLong?.longitude == null ? null : CrPosition(o.receiverLatLong!.latitude!, o.receiverLatLong!.longitude!);

  /// The parcel's weight in kg as the order has it: `weightKg`, else the
  /// first number of `parcelWeight` ("4", "4 kg"); null when none.
  static num? orderWeightKg(ParcelOrderModel o) {
    if (o.weightKg != null && o.weightKg! > 0) return o.weightKg;
    final Match? m = RegExp(r'\d+(?:[.,]\d+)?').firstMatch(o.parcelWeight ?? '');
    final num? n = m == null ? null : num.tryParse(m.group(0)!.replaceAll(',', '.'));
    return n != null && n > 0 ? n : null;
  }

  /// [r] goes [o]'s way for [weightKg] (spec 3.2): published, another
  /// company's, in [regionId], leaving after [now], with the room free, its
  /// start or a stop-over near the parcel's place and a later stop-over or
  /// its end near the destination. An order without positions matches every
  /// such route of the region ([CrMatch.located] false).
  static CrMatch? match(
    CrRoute r, {
    required String myUid,
    required String regionId,
    required DateTime now,
    required num weightKg,
    CrPosition? origin,
    CrPosition? destination,
    double radiusKm = defaultRadiusKm,
  }) {
    if (!r.isPublished || r.ownerId.isEmpty || r.ownerId == myUid) return null;
    if (regionId.isNotEmpty && r.regionId != regionId) return null;
    if (r.departureAt == null || !r.departureAt!.isAfter(now)) return null;
    if (weightKg <= 0 || r.freeKg < weightKg) return null;
    final List<CrPoint> points = r.points;
    if (points.length < 2) return null;
    if (origin == null || destination == null) return CrMatch(route: r, pickupIndex: 0, dropoffIndex: points.length - 1, located: false);
    int? pickup;
    double best = double.infinity;
    for (int i = 0; i < points.length - 1; i++) {
      final double d = km(points[i].latitude, points[i].longitude, origin.latitude, origin.longitude);
      if (d <= radiusKm && d < best) {
        best = d;
        pickup = i;
      }
    }
    if (pickup == null) return null;
    int? dropoff;
    best = double.infinity;
    for (int j = pickup + 1; j < points.length; j++) {
      final double d = km(points[j].latitude, points[j].longitude, destination.latitude, destination.longitude);
      if (d <= radiusKm && d < best) {
        best = d;
        dropoff = j;
      }
    }
    if (dropoff == null) return null;
    return CrMatch(route: r, pickupIndex: pickup, dropoffIndex: dropoff);
  }

  /// What B is paid for [weightKg] on [r]: price per kg × weight, in the
  /// currency's decimals (the server sets the same `price` when B accepts).
  static num price(CrRoute r, num weightKg, {int decimals = 0}) => roundTo(r.pricePerKg * weightKg, decimals);

  /// What the carrying company earns for [price], before the server sets
  /// `ownerEarning` (spec 2.3: when B accepts): the price less the region's
  /// commission (its percentage of the price, or its fixed amount), never
  /// below 0, as the server computes it.
  static num earning(num price, CrRegionSetting s, {int decimals = 0}) {
    final num commission = min(roundTo(s.commissionType == 'fixed' ? s.commission : price * s.commission / 100, decimals), price);
    return roundTo(price - commission, decimals);
  }

  /// Why the owner [uid] may not hand [o] over (a translation key), or null
  /// (spec 3.2): its company's order, paid, not ended, not paid in cash (the
  /// carrying company's driver would hold the sending company's cash), not
  /// handed over already ([open]: the owner's handovers of this order).
  static String? handOverProblem(ParcelOrderModel o, {required String uid, Iterable<CrHandover> open = const []}) {
    if (uid.isEmpty || (o.carrierOwnerId ?? '').trim() != uid) return 'Only your company\'s parcel orders can be handed over.';
    final String status = (o.status ?? '').trim();
    final String parcelStatus = (o.parcelStatus ?? '').trim();
    if (endedStatuses.contains(status) || parcelStatus == 'Delivered' || parcelStatus == 'Returned' || parcelStatus == 'Cancelled') {
      return 'This order is delivered or cancelled.';
    }
    if (status == 'Quote Requested') return 'This order is not paid yet.';
    if ((o.paymentMethod ?? '').trim().toLowerCase() == 'cod') return 'Orders paid in cash cannot be handed over.';
    if ((o.companyHandoverId ?? '').trim().isNotEmpty || open.any((h) => h.orderId == o.id && h.isOpen)) return 'This order is already handed over.';
    return null;
  }

  /// The handover A creates (spec 2.3): no money field, `requested`.
  static Map<String, dynamic> newHandover({required String id, required String orderId, required CrRoute route, required String fromOwnerId, required num weightKg}) => {
    'id': id,
    'orderId': orderId,
    'routeId': route.id,
    'fromOwnerId': fromOwnerId,
    'toOwnerId': route.ownerId,
    'weightKg': weightKg,
    'status': CrHandoverStatus.requested,
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  /// A cancels until B's driver collects the parcel.
  static bool canCancel(CrHandover h, String uid) => uid.isNotEmpty && h.fromOwnerId == uid && (h.status == CrHandoverStatus.requested || h.status == CrHandoverStatus.accepted);

  // ---------------------------------------------------------------------------
  // Company B: the requests (spec 3.3)
  // ---------------------------------------------------------------------------

  static bool canAnswer(CrHandover h, String uid) => uid.isNotEmpty && h.toOwnerId == uid && h.status == CrHandoverStatus.requested;

  /// B chooses (or changes) the driver who collects: once accepted.
  static bool canAssignDriver(CrHandover h, String uid) => uid.isNotEmpty && h.toOwnerId == uid && h.status == CrHandoverStatus.accepted;

  static Map<String, dynamic> statusWrite(String status) => {'status': status, 'updatedAt': FieldValue.serverTimestamp()};

  static Map<String, dynamic> assignWrite(String driverId) => {'assignedDriverId': driverId, 'updatedAt': FieldValue.serverTimestamp()};

  // ---------------------------------------------------------------------------
  // B's driver: collect (spec 3.4)
  // ---------------------------------------------------------------------------

  /// Whether the driver [uid] of the company [companyId] may collect the
  /// order [order] of the handover [h] now.
  static CrCollect collectCheck(CrHandover? h, Map<String, dynamic>? order, {required String uid, required String companyId}) {
    if (h == null || uid.isEmpty || companyId.isEmpty || h.toOwnerId != companyId) return CrCollect.none;
    if (order == null || (crText(order['id']).isNotEmpty && crText(order['id']) != h.orderId)) return CrCollect.none;
    if (endedStatuses.contains(crText(order['status']))) return CrCollect.orderEnded;
    switch (h.status) {
      case CrHandoverStatus.requested:
        return CrCollect.notAccepted;
      case CrHandoverStatus.collected:
        return CrCollect.collected;
      case CrHandoverStatus.accepted:
        break;
      default:
        return CrCollect.ended;
    }
    if (h.assignedDriverId.isNotEmpty && h.assignedDriverId != uid) return CrCollect.otherDriver;
    if (!h.isPaid) return CrCollect.notPaid;
    return CrCollect.ok;
  }

  /// The handover once collected.
  static Map<String, dynamic> collectHandoverWrite(String uid) => {
    'status': CrHandoverStatus.collected,
    'collectedByDriverId': uid,
    'collectedAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  /// The order once B's driver [uid] collected it: theirs to deliver (the
  /// existing scans and completion), picked up, and the "Collected" step in
  /// its tracking ([event]). A step already further on is kept.
  static Map<String, dynamic> collectOrderWrite(Map<String, dynamic> order, {required String uid, required Map<String, dynamic> driverJson, required Map<String, dynamic> event}) {
    final String status = crText(order['status']);
    final String parcelStatus = crText(order['parcelStatus']);
    return {
      'driverId': uid,
      'driverID': uid,
      'driver': driverJson,
      if (!['In Transit', 'Order Shipped'].contains(status)) 'status': 'In Transit',
      if (_rank(parcelStatus) < 2) 'parcelStatus': 'Collected',
      'trackingEvents': FieldValue.arrayUnion([event]),
    };
  }

  /// The order's tracking step (spec 3.4): status "Collected", role
  /// "driver", by, at, and the note "Handed over to" the carrying company.
  static Map<String, dynamic> collectedEvent({required String uid, required String companyName, required DateTime at}) => {
    'status': 'Collected',
    'role': 'driver',
    'by': uid,
    'at': Timestamp.fromDate(at),
    'note': companyName.trim().isEmpty ? 'Handed over to another company' : 'Handed over to ${companyName.trim()}',
  };

  // ParcelTrackingStatus.rank, without the service's imports.
  static int _rank(String s) => switch (s) {
    'Paid' || 'Waiting drop-off' => 1,
    'Collected' || 'At origin pickup point' => 2,
    'In transit' => 3,
    'Arrived destination' => 4,
    'At destination pickup point' || 'Out for delivery' => 5,
    'Delivered' => 6,
    'Returned' || 'Cancelled' => 7,
    _ => 0,
  };

  // ---------------------------------------------------------------------------
  // What each side reads
  // ---------------------------------------------------------------------------

  /// The refusal's reason as a translation key.
  static String refusedText(CrHandover h) => switch (h.refuseReason) {
    'no_answer' => 'Not answered before the departure.',
    'no_room' => 'Not enough room left on the route.',
    'not_enabled' => 'Routes between companies are off in this region.',
    'route_cancelled' => 'The route was cancelled.',
    'order_cancelled' => 'The order was cancelled.',
    _ => 'Refused by the carrying company.',
  };

  /// Why a paid handover was refused (the route or the order was cancelled),
  /// shown above the refund line: [senderText] and [carrierText] then read
  /// only "Refunded..." (AVD, 11 Dec 2026). Null for any other handover.
  static String? refundReasonText(CrHandover h) =>
      h.status == CrHandoverStatus.refused && h.paymentStatus == CrPayment.refunded ? refusedText(h) : null;

  /// The line the sending company (A) reads (translation key, @amount).
  static String senderText(CrHandover h) {
    if (h.paymentStatus == CrPayment.refunded) return 'Refunded to your wallet: @amount';
    return switch (h.status) {
      CrHandoverStatus.requested => 'Waiting for the carrying company to answer.',
      CrHandoverStatus.accepted => h.isPaid ? 'Paid from your wallet: @amount' : 'Accepted: Spideli takes the price from your wallet within 10 minutes.',
      CrHandoverStatus.paymentFailed => 'Your wallet was too low. Top up your wallet and hand the order over again.',
      CrHandoverStatus.collected => 'Collected by the carrying company. Paid from your wallet: @amount',
      CrHandoverStatus.delivered => 'Delivered by the carrying company.',
      CrHandoverStatus.cancelled => 'You cancelled this handover.',
      CrHandoverStatus.refused => refusedText(h),
      _ => h.status,
    };
  }

  /// The line the carrying company (B) reads (translation key, @amount).
  static String carrierText(CrHandover h) {
    if (h.paymentStatus == CrPayment.refunded) return 'Refunded to the sending company.';
    return switch (h.status) {
      CrHandoverStatus.requested => 'Accept or refuse this parcel.',
      CrHandoverStatus.accepted => h.isPaid ? 'Paid, held by Spideli. Your driver can collect the parcel.' : 'Accepted: waiting for the sending company\'s payment (within 10 minutes).',
      CrHandoverStatus.paymentFailed => 'The sending company could not pay.',
      CrHandoverStatus.collected => 'Collected: deliver the order as usual.',
      CrHandoverStatus.delivered => h.paymentStatus == CrPayment.settled ? 'Delivered. Paid to your wallet: @amount' : 'Delivered: Spideli pays your wallet within 10 minutes.',
      CrHandoverStatus.cancelled => 'Cancelled by the sending company.',
      CrHandoverStatus.refused => refusedText(h),
      _ => h.status,
    };
  }

  /// The status label of [h] (translation key).
  static String statusLabel(CrHandover h) => switch (h.status) {
    CrHandoverStatus.requested => 'Requested',
    CrHandoverStatus.accepted => h.isPaid ? 'Paid' : 'cr_status_accepted',
    CrHandoverStatus.refused => 'Refused',
    CrHandoverStatus.cancelled => 'Cancelled',
    CrHandoverStatus.collected => 'Collected',
    CrHandoverStatus.delivered => 'Delivered',
    CrHandoverStatus.paymentFailed => 'Payment failed',
    _ => h.status,
  };

  static String routeStatusLabel(String status) => switch (status) {
    CrRouteStatus.published => 'Published',
    CrRouteStatus.cancelled => 'Cancelled',
    CrRouteStatus.completed => 'cr_route_completed',
    _ => status,
  };

  /// Owners' handovers newest first, the open ones before.
  static int handoverOrder(CrHandover a, CrHandover b) {
    final int open = (b.isOpen ? 1 : 0) - (a.isOpen ? 1 : 0);
    if (open != 0) return open;
    final DateTime ta = a.createdAt ?? DateTime(0), tb = b.createdAt ?? DateTime(0);
    return tb.compareTo(ta);
  }

  /// Routes: published first, by departure (soonest first), then the others
  /// newest first.
  static int routeOrder(CrRoute a, CrRoute b) {
    final int published = (b.isPublished ? 1 : 0) - (a.isPublished ? 1 : 0);
    if (published != 0) return published;
    final DateTime ta = a.departureAt ?? DateTime(0), tb = b.departureAt ?? DateTime(0);
    return a.isPublished ? ta.compareTo(tb) : tb.compareTo(ta);
  }
}

/// The wallet lines of company routes (spec 2.5): Spideli's server writes
/// them; the wallet history shows them in the owner's language.
abstract final class CrWalletLine {
  static const String charged = 'Company route handover';
  static const String refunded = 'Company route handover refunded';
  static const String earning = 'Company route earning';

  static const List<String> notes = [charged, refunded, earning];

  /// The line's title: one of the three notes translated, else the note as
  /// it is.
  static String title(String? note, String Function(String key) tr) {
    final String n = (note ?? '').trim();
    return notes.contains(n) ? tr(n) : (note ?? '');
  }
}
