import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

/// A rental booked by the day, and the customer's note (client point 112,
/// APP-SPEC-112 §3.2 and §4.2), as the Driver app's rental cards show them.
///
/// At booking, the website and the Customer app write on `rental_orders`:
/// `rentalType` ("hourly" or "daily"); for a booking by the day `rentalDays`
/// (an integer) and `returnDateTime` (`bookingDateTime` + days × 24 h); and on
/// any booking an optional `bookingNote`. A booking made before 19 Nov 2026
/// has none of them and is hourly. The readers below take what was written in
/// any reasonable shape and never throw: an odd value hides its line, never
/// the booking.
///
/// The price needs nothing from here: the booking's own copy of its package
/// (`rentalPackageModel`) already holds the totals for all the days, and the
/// bill reads only that copy and `subTotal`
/// (RentalOrderDetailsController.computeTotalAmount).
class RentalByDay {
  static const String daily = 'daily';
  static const String hourly = 'hourly';

  /// Booked by the day.
  final bool isDaily;

  /// Days booked; only on a booking by the day.
  final int? days;

  /// When the car is due back; only on a booking by the day.
  final Timestamp? returnAt;

  /// The customer's note, trimmed, on any booking. Shown as plain text.
  final String? note;

  const RentalByDay({this.isDaily = false, this.days, this.returnAt, this.note});

  /// From the booking's fields, as stored or as RentalOrderModel read them.
  /// `rentalType` decides; a booking without one follows its package copy's
  /// `packageType`. A booking by the day without a `returnDateTime` gets
  /// `bookingDateTime` + days × 24 h, the spec's definition of it.
  factory RentalByDay.read({
    dynamic rentalType,
    dynamic packageType,
    dynamic rentalDays,
    dynamic returnDateTime,
    dynamic bookingDateTime,
    dynamic bookingNote,
  }) {
    final bool byDay = isDailyType(rentalType, packageType);
    final int? days = byDay ? readDays(rentalDays) : null;
    Timestamp? returnAt = byDay ? readTime(returnDateTime) : null;
    if (byDay && returnAt == null && days != null) returnAt = _daysAfter(readTime(bookingDateTime), days);
    return RentalByDay(isDaily: byDay, days: days, returnAt: returnAt, note: readNote(bookingNote));
  }

  /// From a raw `rental_orders` document (the incoming offer has the live map).
  factory RentalByDay.fromJson(Map<String, dynamic>? order) {
    final dynamic package = order?['rentalPackageModel'];
    return RentalByDay.read(
      rentalType: order?['rentalType'],
      packageType: package is Map ? package['packageType'] : null,
      rentalDays: order?['rentalDays'],
      returnDateTime: order?['returnDateTime'],
      bookingDateTime: order?['bookingDateTime'],
      bookingNote: order?['bookingNote'],
    );
  }

  /// Nothing to show: an hourly booking without a note, whose card then looks
  /// exactly as before.
  bool get isEmpty => !isDaily && note == null;

  /// "hourly" / "daily", trimmed and in lower case; null when absent or blank.
  static String? readType(dynamic value) {
    if (value is! String) return null;
    final String type = value.trim().toLowerCase();
    return type.isEmpty ? null : type;
  }

  /// A booking by the day: `rentalType` "daily", or, on a booking without a
  /// `rentalType`, a package copy whose `packageType` is "daily". Missing is
  /// hourly, as on every booking made before 19 Nov 2026.
  static bool isDailyType(dynamic rentalType, [dynamic packageType]) => (readType(rentalType) ?? readType(packageType)) == daily;

  /// A whole number of days, 1 or more, written as an integer, a whole
  /// decimal or a text ("3"); null otherwise.
  static int? readDays(dynamic value) {
    try {
      final num? n = value is num ? value : (value is String ? num.tryParse(value.trim()) : null);
      if (n == null || !n.isFinite || n < 1 || n != n.truncate()) return null;
      return n.toInt();
    } catch (_) {
      return null;
    }
  }

  /// A Firestore Timestamp, or what else a writer may have sent for one (a
  /// DateTime, `{seconds}` / `{_seconds}`, epoch seconds or milliseconds, an
  /// ISO 8601 text: the shapes OfferTiming.readTime takes); null otherwise.
  static Timestamp? readTime(dynamic value) {
    try {
      if (value is Timestamp) return value;
      if (value is DateTime) return Timestamp.fromDate(value);
      if (value is num) {
        if (!value.isFinite || value <= 0) return null;
        return Timestamp.fromMillisecondsSinceEpoch(value < 100000000000 ? (value * 1000).round() : value.round());
      }
      if (value is Map) {
        final dynamic seconds = value['seconds'] ?? value['_seconds'];
        return seconds is num ? Timestamp.fromMillisecondsSinceEpoch((seconds * 1000).round()) : null;
      }
      if (value is String) {
        final DateTime? date = DateTime.tryParse(value.trim());
        return date == null ? null : Timestamp.fromDate(date);
      }
    } catch (_) {
      // Out of range: no date rather than no booking.
    }
    return null;
  }

  /// The customer's note, trimmed; null when absent, blank or not a text.
  static String? readNote(dynamic value) {
    if (value is! String) return null;
    final String note = value.trim();
    return note.isEmpty ? null : note;
  }

  /// A number kept as text in a package (`dayFare`, `kmPerDay`), written as a
  /// text or a number; null when absent or not a number, so a screen that
  /// formats it never meets a value it cannot parse.
  static String? readNumberText(dynamic value) {
    final String text = value is String ? value.trim() : (value is num && value.isFinite ? value.toString() : '');
    return text.isEmpty || num.tryParse(text) == null ? null : text;
  }

  static Timestamp? _daysAfter(Timestamp? start, int days) {
    if (start == null) return null;
    try {
      return Timestamp.fromDate(start.toDate().add(Duration(hours: 24 * days)));
    } catch (_) {
      return null;
    }
  }

  /// The late-return charge of a rental (APP-SPEC-112 section 3.2): every
  /// minute used beyond the order's own `rentalPackageModel.includedHours`
  /// x 60, at `extraMinuteFare` per minute. Counted in minutes everywhere
  /// (the order details, the wallet credit and the earnings row agree with
  /// the admin panel and the website); 0 when the times or the package are
  /// missing, or the rental ended within its hours.
  static double lateCharge({DateTime? start, DateTime? end, Object? includedHours, Object? extraMinuteFare}) {
    if (start == null || end == null) return 0;
    final int? hours = int.tryParse('${includedHours ?? ''}'.trim());
    if (hours == null) return 0;
    final int extra = end.difference(start).inMinutes - hours * 60;
    if (extra <= 0) return 0;
    final double fare = double.tryParse('${extraMinuteFare ?? ''}'.trim()) ?? 0;
    return extra * fare;
  }
}
