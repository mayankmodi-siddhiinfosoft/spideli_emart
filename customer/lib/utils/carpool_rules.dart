import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

import '../models/carpool_model.dart';
import '../models/wallet_transaction_model.dart';
import 'real_estate_rules.dart' show ReMoney;

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY,
// 9 Dec 2026): the passenger's search and booking page, the seat price, what
// the driver and the passenger may do and the fields each action writes
// (spec 3.2, 3.3: statuses only, never money), the free cancellation, the
// wallet lines, and a new ride (phase 1, the app's own design).
// The texts of the problems are translation keys (the screens add `.tr`).
//
// Unit tested in test/carpool_rules_test.dart.

/// What a passenger looks for: from, to (places with a position), the day
/// (any when null) and the seats.
class CpSearch {
  final CpPoint? from;
  final CpPoint? to;
  final DateTime? day;
  final int seats;

  const CpSearch({this.from, this.to, this.day, this.seats = 1});

  bool get filtered => from != null || to != null || day != null || seats > 1;

  CpSearch copyWith({CpPoint? from, CpPoint? to, DateTime? day, int? seats, bool clearFrom = false, bool clearTo = false, bool clearDay = false}) => CpSearch(
        from: clearFrom ? null : (from ?? this.from),
        to: clearTo ? null : (to ?? this.to),
        day: clearDay ? null : (day ?? this.day),
        seats: seats ?? this.seats,
      );
}

/// A ride that matches a search, with the passenger's pick-up and drop-off
/// (indexes in the ride's points).
class CpMatch {
  final CpRide ride;
  final int pickupIndex;
  final int dropoffIndex;

  const CpMatch(this.ride, this.pickupIndex, this.dropoffIndex);

  /// One seat from the pick-up to the drop-off.
  num get seatPrice => CpRules.seatPrice(ride, pickupIndex, dropoffIndex);
}

/// A new ride as the driver filled it in.
class CpRideDraft {
  final CpPoint from;
  final List<CpPoint> stopOvers;
  final CpPoint to;

  /// One price per leg: points.length - 1 of them.
  final List<num?> legPrices;
  final DateTime? departureAt;
  final int seats;
  final CpCar car;
  final String notes;

  const CpRideDraft({
    this.from = const CpPoint(),
    this.stopOvers = const [],
    this.to = const CpPoint(),
    this.legPrices = const [],
    this.departureAt,
    this.seats = 3,
    this.car = const CpCar(),
    this.notes = '',
  });

  List<CpPoint> get points => [from, ...stopOvers, to];
}

abstract final class CpRules {
  // ---------------------------------------------------------------------------
  // The passenger's search and booking (spec 1, 3.1)
  // ---------------------------------------------------------------------------

  /// A passenger books at most this many seats at once, and a driver offers
  /// at most this many.
  static const int maxSeats = 8;

  /// A searched place matches a ride's point this close (km).
  static const double matchRadiusKm = 30;

  /// The website, whose ride page books and takes the payment (spec 3.1 a).
  static const String siteBase = 'https://spideli.com';

  /// The website's page that books [seats] seats of [rideId] from the point
  /// [pickupIndex] to the point [dropoffIndex] (spec 3.1 a), on [base]
  /// ([siteBase]; a .qa build may give a local stand-in).
  static Uri bookingPage(String rideId, {required int pickupIndex, required int dropoffIndex, required int seats, String base = siteBase}) {
    final String root = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return Uri.parse('$root/carpool/ride/${Uri.encodeComponent(rideId)}')
        .replace(queryParameters: {'from': '$pickupIndex', 'to': '$dropoffIndex', 'seats': '$seats'});
  }

  /// Whether [pickupIndex] → [dropoffIndex] goes forward along [r].
  static bool validSegment(CpRide r, int pickupIndex, int dropoffIndex) => pickupIndex >= 0 && pickupIndex < dropoffIndex && dropoffIndex < r.points.length;

  /// One seat from the point [pickupIndex] to [dropoffIndex] (spec 2.3): the
  /// sum of `legs[pickupIndex … dropoffIndex − 1].price`, or the whole ride's
  /// `pricePerSeat` when the ride has no legs. 0 for a segment that does not
  /// go forward.
  static num seatPrice(CpRide r, int pickupIndex, int dropoffIndex) {
    if (!validSegment(r, pickupIndex, dropoffIndex)) return 0;
    if (r.legPrices.isEmpty) return r.pricePerSeat;
    num sum = 0;
    for (int k = pickupIndex; k < dropoffIndex && k < r.legPrices.length; k++) {
      sum += r.legPrices[k];
    }
    return sum;
  }

  /// Whether the ride has left (or has no departure).
  static bool departed(DateTime? departureAt, DateTime now) => departureAt == null || !now.isBefore(departureAt);

  /// A passenger [uid] may book [seats] seats of [r]: published, not
  /// departed, not their own, with the seats free.
  static bool bookable(CpRide r, {required String uid, required DateTime now, int seats = 1}) =>
      r.isPublished && !departed(r.departureAt, now) && (uid.isEmpty || r.driverId != uid) && seats >= 1 && r.seatsLeft >= seats;

  /// The distance between [a] and [b] in km (haversine); infinity when one
  /// has no position.
  static double distanceKm(CpPoint a, CpPoint b) {
    if (!a.located || !b.located) return double.infinity;
    double rad(double d) => d * pi / 180;
    final double dLat = rad(b.latitude! - a.latitude!);
    final double dLng = rad(b.longitude! - a.longitude!);
    final double h = pow(sin(dLat / 2), 2).toDouble() + cos(rad(a.latitude!)) * cos(rad(b.latitude!)) * pow(sin(dLng / 2), 2).toDouble();
    return 2 * 6371.0 * asin(min(1.0, sqrt(h)));
  }

  /// The index of the point of [points] (from [first] to [last]) nearest to
  /// [place] within [matchRadiusKm]; null when none is that close.
  static int? nearest(List<CpPoint> points, CpPoint place, {int first = 0, int? last}) {
    int? best;
    double bestKm = double.infinity;
    for (int i = first; i <= (last ?? points.length - 1) && i < points.length; i++) {
      final double km = distanceKm(points[i], place);
      if (km <= matchRadiusKm && km < bestKm) {
        best = i;
        bestKm = km;
      }
    }
    return best;
  }

  /// Whether [a] and [b] are the same day (local time).
  static bool sameDay(DateTime a, DateTime b) {
    final DateTime x = a.toLocal(), y = b.toLocal();
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  /// [r] as a result of [s] for the passenger [uid]: published in the section,
  /// in the customer's regions (none known: every region), not departed, not
  /// their own, the seats free, on the day; its pick-up the point nearest to
  /// "from" and its drop-off, after it, the point nearest to "to" (the
  /// whole ride when not searched). Null when it does not match.
  static CpMatch? match(CpRide r, CpSearch s, {required String sectionId, required List<String> customerRegions, required DateTime now, String uid = ''}) {
    if (r.sectionId != sectionId) return null;
    if (customerRegions.isNotEmpty && !customerRegions.contains(r.regionId)) return null;
    if (!bookable(r, uid: uid, now: now, seats: max(1, s.seats))) return null;
    if (s.day != null && !sameDay(r.departureAt!, s.day!)) return null;
    final List<CpPoint> points = r.points;
    int pickup = 0;
    int dropoff = points.length - 1;
    if (s.from != null && s.from!.located) {
      final int? i = nearest(points, s.from!, last: points.length - 2);
      if (i == null) return null;
      pickup = i;
    }
    if (s.to != null && s.to!.located) {
      final int? j = nearest(points, s.to!, first: pickup + 1);
      if (j == null) return null;
      dropoff = j;
    }
    return validSegment(r, pickup, dropoff) ? CpMatch(r, pickup, dropoff) : null;
  }

  /// Soonest departure first, then the cheaper seat, then id.
  static int bySoonest(CpMatch a, CpMatch b) {
    final int byTime = _compareDates(a.ride.departureAt, b.ride.departureAt);
    if (byTime != 0) return byTime;
    final int byPrice = a.seatPrice.compareTo(b.seatPrice);
    return byPrice != 0 ? byPrice : a.ride.id.compareTo(b.ride.id);
  }

  // ---------------------------------------------------------------------------
  // The driver (spec 3.2)
  // ---------------------------------------------------------------------------

  /// A driver may start a ride from this long before its departure.
  static const Duration startWindow = Duration(hours: 2);

  /// The driver [uid] may accept [b]: still requested, before departure, its
  /// ride neither cancelled nor finished.
  static bool canAccept(CpBooking b, {required CpRide? ride, required String uid, required DateTime now}) =>
      uid.isNotEmpty &&
      b.driverId == uid &&
      b.status == CpBookingStatus.requested &&
      !departed(b.departureAt ?? ride?.departureAt, now) &&
      (ride == null || ride.status == CpRideStatus.published || ride.status == CpRideStatus.ongoing);

  /// The driver [uid] may refuse [b] while it is requested.
  static bool canRefuse(CpBooking b, {required String uid}) => uid.isNotEmpty && b.driverId == uid && b.status == CpBookingStatus.requested;

  /// The driver [uid] may start [r]: published, from [startWindow] before
  /// its departure.
  static bool canStart(CpRide r, {required String uid, required DateTime now}) =>
      uid.isNotEmpty && r.driverId == uid && r.isPublished && r.departureAt != null && !now.isBefore(r.departureAt!.subtract(startWindow));

  /// The driver [uid] may finish [r] once started.
  static bool canFinish(CpRide r, {required String uid}) => uid.isNotEmpty && r.driverId == uid && r.status == CpRideStatus.ongoing;

  /// The driver [uid] may cancel [r] until it is finished.
  static bool canCancelRide(CpRide r, {required String uid}) =>
      uid.isNotEmpty && r.driverId == uid && (r.status == CpRideStatus.published || r.status == CpRideStatus.ongoing);

  /// What the driver's answer writes (spec 3.2): the status and updatedAt.
  static Map<String, dynamic> answerWrite({required bool accept}) => {
        'status': accept ? CpBookingStatus.accepted : CpBookingStatus.refused,
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// What starting or finishing writes (spec 3.2).
  static Map<String, dynamic> rideStatusWrite(String status) => {
        'status': status,
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// The longest reason a driver gives when cancelling a ride.
  static const int maxCancelReason = 300;

  /// What the driver's cancel writes (spec 3.2), [reason] trimmed.
  static Map<String, dynamic> rideCancelWrite(String reason) => {
        'status': CpRideStatus.cancelled,
        'cancelledBy': 'driver',
        'cancelReason': reason.trim(),
        'cancelledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  // ---------------------------------------------------------------------------
  // The passenger's cancel (spec 3.3)
  // ---------------------------------------------------------------------------

  /// The passenger [uid] may cancel [b]: open, its ride still published and
  /// not departed.
  static bool canCancelBooking(CpBooking b, {required CpRide? ride, required String uid, required DateTime now}) =>
      uid.isNotEmpty && b.passengerId == uid && b.isOpen && ride != null && ride.isPublished && !departed(ride.departureAt ?? b.departureAt, now);

  /// Whether a cancel at [now] is refunded: at least [freeCancelHours] hours
  /// before [departureAt] (spec 3.3; the server's time decides).
  static bool freeCancel({required DateTime departureAt, required int freeCancelHours, required DateTime now}) =>
      !now.isAfter(departureAt.subtract(Duration(hours: freeCancelHours)));

  /// The last moment of a free cancel.
  static DateTime freeCancelUntil(DateTime departureAt, int freeCancelHours) => departureAt.subtract(Duration(hours: freeCancelHours));

  /// What the passenger's cancel writes (spec 3.3).
  static Map<String, dynamic> passengerCancelWrite() => {
        'status': CpBookingStatus.cancelled,
        'cancelledBy': 'passenger',
        'cancelReason': 'passenger',
        'cancelledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// The passenger may see the plate once the driver accepted (spec 3.4).
  static bool showsPlate(CpBooking b) => b.status == CpBookingStatus.accepted || b.status == CpBookingStatus.completed;

  /// The passenger's trips: the coming open ones first (soonest first), then
  /// the others (latest first).
  static int tripOrder(CpBooking a, CpBooking b, DateTime now) {
    final bool aNext = a.isOpen && !departed(a.departureAt, now);
    final bool bNext = b.isOpen && !departed(b.departureAt, now);
    if (aNext != bNext) return aNext ? -1 : 1;
    final int byTime = aNext ? _compareDates(a.departureAt, b.departureAt) : _compareDates(b.departureAt, a.departureAt);
    return byTime != 0 ? byTime : b.id.compareTo(a.id);
  }

  /// The driver's rides: the coming ones (published / ongoing) soonest first,
  /// then the others latest first.
  static int rideOrder(CpRide a, CpRide b) {
    bool next(CpRide r) => r.status == CpRideStatus.published || r.status == CpRideStatus.ongoing;
    if (next(a) != next(b)) return next(a) ? -1 : 1;
    final int byTime = next(a) ? _compareDates(a.departureAt, b.departureAt) : _compareDates(b.departureAt, a.departureAt);
    return byTime != 0 ? byTime : b.id.compareTo(a.id);
  }

  /// A ride's bookings for its driver: requested first, then accepted, then
  /// the others; oldest first within each.
  static int bookingOrder(CpBooking a, CpBooking b) {
    int rank(CpBooking x) => switch (x.status) {
          CpBookingStatus.requested => 0,
          CpBookingStatus.accepted => 1,
          CpBookingStatus.completed => 2,
          _ => 3,
        };
    final int byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    final int byTime = _compareDates(a.createdAt, b.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  // ---------------------------------------------------------------------------
  // A new ride (phase 1: the app's design)
  // ---------------------------------------------------------------------------

  /// Any customer publishes rides once the admin approved them for Carpool
  /// (integration plan D2; the admin's customer page sets
  /// `users.carpoolDocumentVerify`).
  static bool approvedDriver(Map<String, dynamic>? user) => user?['carpoolDocumentVerify'] == true;

  /// A ride has at most this many stop-overs.
  static const int maxStopOvers = 5;

  /// A ride departs at least this long after it is published ...
  static const Duration minLead = Duration(minutes: 30);

  /// ... and at most this long.
  static const Duration maxAhead = Duration(days: 180);

  /// The longest notes.
  static const int maxNotes = 500;

  /// The first problem of [d] (a translation key), null when it can be
  /// published. [currency] is the ride's (whole numbers for XAF, XOF, GNF
  /// and RWF).
  static String? rideProblem(CpRideDraft d, {required DateTime now, required String currency}) {
    if (!d.from.located || d.from.name.trim().isEmpty) return "Choose where the ride starts.";
    if (!d.to.located || d.to.name.trim().isEmpty) return "Choose where the ride ends.";
    if (d.stopOvers.length > maxStopOvers) return "A ride has at most 5 stop-overs.";
    if (d.stopOvers.any((p) => !p.located || p.name.trim().isEmpty)) return "Choose each stop-over's place, or remove it.";
    final List<CpPoint> points = d.points;
    for (int i = 1; i < points.length; i++) {
      if (distanceKm(points[i - 1], points[i]) < 1) return "Two places that follow each other are the same.";
    }
    final DateTime? at = d.departureAt;
    if (at == null) return "Choose the departure date and time.";
    if (at.isBefore(now.add(minLead))) return "The departure must be at least 30 minutes from now.";
    if (at.isAfter(now.add(maxAhead))) return "The departure must be within 6 months.";
    if (d.seats < 1 || d.seats > maxSeats) return "Offer between 1 and 8 seats.";
    if (d.legPrices.length != points.length - 1) return "Enter the price of a seat.";
    for (final num? price in d.legPrices) {
      if (price == null || price <= 0) return "Enter the price of a seat.";
      if (!ReMoney.fits(price, ReMoney.decimals(currency))) {
        return ReMoney.isWhole(currency) ? "Prices in this currency are whole numbers." : "A price has at most 2 decimals.";
      }
    }
    if (d.car.brand.trim().isEmpty || d.car.model.trim().isEmpty) return "Enter your car's make and model.";
    if (d.car.plate.trim().isEmpty) return "Enter your car's plate number.";
    if (d.notes.trim().length > maxNotes) return "The notes are too long.";
    return null;
  }

  /// What publishing [d] writes: `carpool_rides/{id}`, published, without
  /// `bookedSeats` (the server's, spec 2.4). `pricePerSeat` is the whole
  /// ride (the legs' sum).
  static Map<String, dynamic> newRide({
    required String id,
    required CpRideDraft d,
    required String driverId,
    required String sectionId,
    required String regionId,
    required String currency,
  }) {
    final List<num> prices = [for (final num? p in d.legPrices) p ?? 0];
    return {
      'id': id,
      'driverId': driverId,
      'sectionId': sectionId,
      'regionId': regionId,
      'currency': currency.trim().toUpperCase(),
      'from': _point(d.from),
      'stopOvers': [for (final CpPoint p in d.stopOvers) _point(p)],
      'to': _point(d.to),
      'legs': [for (final num p in prices) {'price': p}],
      'pricePerSeat': prices.fold<num>(0, (a, b) => a + b),
      'departureAt': Timestamp.fromDate(d.departureAt!),
      'seats': d.seats,
      'car': d.car.toJson(),
      'notes': d.notes.trim(),
      'status': CpRideStatus.published,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }

  static Map<String, dynamic> _point(CpPoint p) => {'name': p.name.trim(), 'latitude': p.latitude, 'longitude': p.longitude};

  static const String _idChars = 'abcdefghijklmnopqrstuvwxyz0123456789';

  /// A ride's id: `cpr_<milliseconds>_<10 lowercase letters / digits>`.
  static String newRideId(DateTime now, [Random? random]) {
    final Random r = random ?? Random.secure();
    final String tail = String.fromCharCodes(List<int>.generate(10, (_) => _idChars.codeUnitAt(r.nextInt(_idChars.length))));
    return 'cpr_${now.millisecondsSinceEpoch}_$tail';
  }

  static int _compareDates(DateTime? x, DateTime? y) {
    if (x == null && y == null) return 0;
    if (x == null) return 1;
    if (y == null) return -1;
    return x.compareTo(y);
  }
}

/// The carpool lines of the wallet history (spec 2.5): their titles in the
/// app's language (the notes are the server's English) and what a tap opens.
abstract final class CpWalletLine {
  static const String seatKey = 'Carpool seat';
  static const String refundKey = 'Carpool seat refunded';
  static const String earningKey = 'Carpool ride earning';
  static const String returnedKey = 'Carpool payment returned: seats no longer available';

  static String _id(WalletTransactionModel l) => (l.id ?? '').trim();
  static String _order(WalletTransactionModel l) => (l.orderId ?? '').trim();
  static String _note(WalletTransactionModel l) => (l.note ?? '').trim().toLowerCase();

  static bool isCarpool(WalletTransactionModel l) =>
      (l.serviceType ?? '').trim().toLowerCase() == carpoolFlag ||
      _order(l).startsWith('cpb_') ||
      _order(l).startsWith('cpc_') ||
      _id(l).startsWith('refund_carpool_') ||
      _id(l).startsWith('earning_carpool_') ||
      _note(l).startsWith('carpool ');

  /// The driver's share of a completed ride.
  static bool isEarning(WalletTransactionModel l) => isCarpool(l) && (_id(l).startsWith('earning_carpool_') || _note(l) == earningKey.toLowerCase());

  /// A gateway payment given back: the seats went meanwhile (no booking).
  static bool isReturned(WalletTransactionModel l) =>
      isCarpool(l) && (_order(l).startsWith('cpc_') || (_id(l).startsWith('cpc_') && _id(l).endsWith('_r')) || _note(l).startsWith('carpool payment returned'));

  /// The language key of the line's title, null for any other line.
  static String? titleKey(WalletTransactionModel l) {
    if (!isCarpool(l)) return null;
    if (isEarning(l)) return earningKey;
    if (isReturned(l)) return returnedKey;
    return l.isTopup == true ? refundKey : seatKey;
  }

  /// The booking a line is about ('' for a returned payment: its checkout
  /// is never read by the app).
  static String bookingId(WalletTransactionModel l) => _order(l).startsWith('cpb_') ? _order(l) : '';
}
