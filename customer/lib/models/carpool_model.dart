import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

// Spideli Carpool for people (client point OF3 a), the data of
// APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY (9 Dec 2026): the rides drivers
// publish from this app, the bookings the website's server writes when a
// passenger pays, and the section's free cancellation hours.
//
// The ride fields phase 2 names are used as it names them: from, stopOvers,
// to, legs[].price, pricePerSeat, departureAt, bookedSeats, status,
// cancelledBy, cancelReason, cancelledAt, completedBy, completedAt. Phase 1's
// document (APP-SPEC-CARPOOL-PEOPLE.md) was not available: the ride's other
// fields (driverId, sectionId, regionId, currency, seats, car, notes,
// createdAt, updatedAt) are named here, and only here.
//
// The app never writes a booking (the server creates it at payment), a
// booking's money (paymentStatus, total, commission ...) nor a ride's
// bookedSeats (spec 2, 4): it only changes statuses (lib/utils/carpool_rules.dart).
//
// Unit tested in test/carpool_rules_test.dart.

abstract final class CpCollections {
  static const String rides = 'carpool_rides';
  static const String bookings = 'carpool_bookings';
  static const String sections = 'sections';
}

/// The Carpool section's `serviceTypeFlag`, and its wallet lines'
/// `serviceType` (spec 2.5).
const String carpoolFlag = 'carpool-service';

/// Whether a section's flag [flag] is the Carpool one.
bool isCarpoolFlag(String? flag) => (flag ?? '').trim().toLowerCase() == carpoolFlag;

/// A ride's status: `published` (bookable until it departs), `ongoing`
/// (started by the driver), `completed` (finished by the driver, or by the
/// admin: `completedBy: "admin"`), `cancelled`.
abstract final class CpRideStatus {
  static const String published = 'published';
  static const String ongoing = 'ongoing';
  static const String completed = 'completed';
  static const String cancelled = 'cancelled';
}

/// A booking's status (spec 2.3): `requested` at payment, then the driver's
/// `accepted` / `refused`; `cancelled` (the passenger, or the ride);
/// `completed` (the server, with the ride).
abstract final class CpBookingStatus {
  static const String requested = 'requested';
  static const String accepted = 'accepted';
  static const String refused = 'refused';
  static const String cancelled = 'cancelled';
  static const String completed = 'completed';

  /// A booking that still holds its seats.
  static const Set<String> open = {requested, accepted};
}

/// Where a booking's money is (spec 2.3, server only): `paid` (held by
/// Spideli), then `refunded` or `settled` (paid to the driver).
abstract final class CpPayment {
  static const String paid = 'paid';
  static const String refunded = 'refunded';
  static const String settled = 'settled';
}

/// Why the money job refunded a booking (spec 2.3).
abstract final class CpRefundReason {
  static const String refused = 'refused';
  static const String noAnswer = 'no_answer';
  static const String driverCancelled = 'driver_cancelled';
  static const String rideCancelled = 'ride_cancelled';
  static const String passengerCancelled = 'passenger_cancelled';
  static const String cancelled = 'cancelled';
}

/// A place of a ride: its start (`from`), a stop-over, its end (`to`), or a
/// booking's pick-up / drop-off.
class CpPoint {
  final String name;
  final double? latitude;
  final double? longitude;

  const CpPoint({this.name = '', this.latitude, this.longitude});

  factory CpPoint.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return CpPoint(name: _text(m['name']), latitude: cpNum(m['latitude'])?.toDouble(), longitude: cpNum(m['longitude'])?.toDouble());
  }

  /// It has a position (never 0, 0).
  bool get located => latitude != null && longitude != null && !(latitude == 0 && longitude == 0);

  Map<String, dynamic> toJson() => {'name': name, 'latitude': latitude, 'longitude': longitude};
}

/// The driver's car. The plate is shown to a passenger only once the driver
/// accepted their booking (spec 3.4).
class CpCar {
  final String brand;
  final String model;
  final String color;
  final String plate;

  const CpCar({this.brand = '', this.model = '', this.color = '', this.plate = ''});

  factory CpCar.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return CpCar(brand: _text(m['brand']), model: _text(m['model']), color: _text(m['color']), plate: _text(m['plate']));
  }

  /// "Toyota Corolla · Grey", never the plate.
  String get label {
    final String name = [brand, model].where((x) => x.isNotEmpty).join(' ');
    return [name, color].where((x) => x.isNotEmpty).join(' · ');
  }

  Map<String, dynamic> toJson() => {'brand': brand.trim(), 'model': model.trim(), 'color': color.trim(), 'plate': plate.trim()};
}

/// `carpool_rides/{cpr_...}`.
class CpRide {
  final String id;
  final String driverId;
  final String sectionId;
  final String regionId;
  final String currency;
  final CpPoint from;
  final List<CpPoint> stopOvers;
  final CpPoint to;

  /// `legs[k].price`: one seat from point k to point k + 1.
  final List<num> legPrices;

  /// One seat for the whole ride.
  final num pricePerSeat;
  final DateTime? departureAt;

  /// The seats the driver offers.
  final int seats;

  /// The seats paid for (server only, spec 2.4).
  final int bookedSeats;
  final CpCar car;
  final String notes;
  final String status;
  final String cancelledBy;
  final String cancelReason;
  final DateTime? cancelledAt;
  final String completedBy;
  final DateTime? completedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CpRide({
    required this.id,
    this.driverId = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.from = const CpPoint(),
    this.stopOvers = const [],
    this.to = const CpPoint(),
    this.legPrices = const [],
    this.pricePerSeat = 0,
    this.departureAt,
    this.seats = 0,
    this.bookedSeats = 0,
    this.car = const CpCar(),
    this.notes = '',
    this.status = '',
    this.cancelledBy = '',
    this.cancelReason = '',
    this.cancelledAt,
    this.completedBy = '',
    this.completedAt,
    this.createdAt,
    this.updatedAt,
  });

  factory CpRide.fromJson(Map<String, dynamic> json, {String? id}) => CpRide(
        id: (id ?? _text(json['id'])),
        driverId: _text(json['driverId']),
        sectionId: _text(json['sectionId']),
        regionId: _text(json['regionId']),
        currency: _text(json['currency']).toUpperCase(),
        from: CpPoint.fromJson(json['from']),
        stopOvers: [for (final Object? p in _list(json['stopOvers'])) CpPoint.fromJson(p)],
        to: CpPoint.fromJson(json['to']),
        legPrices: [for (final Object? l in _list(json['legs'])) cpNum(_map(l)['price']) ?? 0],
        pricePerSeat: cpNum(json['pricePerSeat']) ?? 0,
        departureAt: cpDate(json['departureAt']),
        seats: cpNum(json['seats'])?.round() ?? 0,
        bookedSeats: cpNum(json['bookedSeats'])?.round() ?? 0,
        car: CpCar.fromJson(json['car']),
        notes: _text(json['notes']),
        status: _text(json['status']).toLowerCase(),
        cancelledBy: _text(json['cancelledBy']),
        cancelReason: _text(json['cancelReason']),
        cancelledAt: cpDate(json['cancelledAt']),
        completedBy: _text(json['completedBy']),
        completedAt: cpDate(json['completedAt']),
        createdAt: cpDate(json['createdAt']),
        updatedAt: cpDate(json['updatedAt']),
      );

  /// The ride's places in order: index 0 = `from`, then each stop-over
  /// (`stopOvers[k]` = k + 1), last = `to` (spec 2.3).
  List<CpPoint> get points => [from, ...stopOvers, to];

  /// The seats still free.
  int get seatsLeft => max(0, seats - bookedSeats);

  bool get isPublished => status == CpRideStatus.published;
}

/// `carpool_bookings/{cpb_...}`, written by the server at payment (spec 2.3).
class CpBooking {
  final String id;
  final String rideId;
  final String passengerId;
  final String driverId;
  final String sectionId;
  final String regionId;
  final String currency;
  final int seats;
  final CpPoint pickup;
  final CpPoint dropoff;
  final int pickupIndex;
  final int dropoffIndex;
  final num seatPrice;
  final num subTotal;
  final num total;
  final num commission;
  final num? driverEarning;
  final DateTime? departureAt;
  final String status;
  final String paymentStatus;
  final String paymentMethod;
  final String refundReason;
  final String refusedBy;
  final String cancelledBy;
  final String cancelReason;
  final DateTime? paidAt;
  final DateTime? refundedAt;
  final DateTime? settledAt;
  final DateTime? cancelledAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CpBooking({
    required this.id,
    this.rideId = '',
    this.passengerId = '',
    this.driverId = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.seats = 0,
    this.pickup = const CpPoint(),
    this.dropoff = const CpPoint(),
    this.pickupIndex = 0,
    this.dropoffIndex = 0,
    this.seatPrice = 0,
    this.subTotal = 0,
    this.total = 0,
    this.commission = 0,
    this.driverEarning,
    this.departureAt,
    this.status = '',
    this.paymentStatus = '',
    this.paymentMethod = '',
    this.refundReason = '',
    this.refusedBy = '',
    this.cancelledBy = '',
    this.cancelReason = '',
    this.paidAt,
    this.refundedAt,
    this.settledAt,
    this.cancelledAt,
    this.createdAt,
    this.updatedAt,
  });

  factory CpBooking.fromJson(Map<String, dynamic> json, {String? id}) => CpBooking(
        id: (id ?? _text(json['id'])),
        rideId: _text(json['rideId']),
        passengerId: _text(json['passengerId']),
        driverId: _text(json['driverId']),
        sectionId: _text(json['sectionId']),
        regionId: _text(json['regionId']),
        currency: _text(json['currency']).toUpperCase(),
        seats: cpNum(json['seats'])?.round() ?? 0,
        pickup: CpPoint.fromJson(json['pickup']),
        dropoff: CpPoint.fromJson(json['dropoff']),
        pickupIndex: cpNum(json['pickupIndex'])?.round() ?? 0,
        dropoffIndex: cpNum(json['dropoffIndex'])?.round() ?? 0,
        seatPrice: cpNum(json['seatPrice']) ?? 0,
        subTotal: cpNum(json['subTotal']) ?? 0,
        total: cpNum(json['total']) ?? 0,
        commission: cpNum(json['commission']) ?? 0,
        driverEarning: cpNum(json['driverEarning']),
        departureAt: cpDate(json['departureAt']),
        status: _text(json['status']).toLowerCase(),
        paymentStatus: _text(json['paymentStatus']).toLowerCase(),
        paymentMethod: _text(json['paymentMethod']),
        refundReason: _text(json['refundReason']).toLowerCase(),
        refusedBy: _text(json['refusedBy']),
        cancelledBy: _text(json['cancelledBy']),
        cancelReason: _text(json['cancelReason']),
        paidAt: cpDate(json['paidAt']),
        refundedAt: cpDate(json['refundedAt']),
        settledAt: cpDate(json['settledAt']),
        cancelledAt: cpDate(json['cancelledAt']),
        createdAt: cpDate(json['createdAt']),
        updatedAt: cpDate(json['updatedAt']),
      );

  /// It still holds its seats (`requested` / `accepted`).
  bool get isOpen => CpBookingStatus.open.contains(status);
}

/// The Carpool section's settings (spec 2.1).
class CpSettings {
  static const int defaultFreeCancelHours = 24;
  static const int maxFreeCancelHours = 720;

  /// A passenger who cancels at least this many hours before departure is
  /// refunded in full; later, not.
  final int freeCancelHours;

  const CpSettings({this.freeCancelHours = defaultFreeCancelHours});

  /// From the section's document: `carpoolSettings.freeCancelHours`, whole
  /// hours 0 to 720; 24 when missing or not a number.
  factory CpSettings.fromSection(Map<String, dynamic>? section) {
    final num? hours = cpNum(_map(section?['carpoolSettings'])['freeCancelHours']);
    if (hours == null) return const CpSettings();
    return CpSettings(freeCancelHours: hours.round().clamp(0, maxFreeCancelHours));
  }
}

String _text(Object? value) => value == null ? '' : value.toString().trim();

/// A number from Firestore or a form ("12", 12, 12.5); null otherwise.
num? cpNum(Object? value) {
  if (value is num) return value.isFinite ? value : null;
  if (value is String) return num.tryParse(value.trim().replaceAll(',', '.'));
  return null;
}

/// A date from Firestore (Timestamp), a DateTime, milliseconds or ISO text.
DateTime? cpDate(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  if (value is String && value.trim().isNotEmpty) return DateTime.tryParse(value.trim())?.toLocal();
  return null;
}

Map<String, dynamic> _map(Object? value) => value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];
