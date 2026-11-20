import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/models/rental_package_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

/// Car rental by the day (client point 112, APP-SPEC-112): the days, the
/// return date and the package scaled to the days, worked out the way the
/// website's `App\Services\RentalDays` does.
///
/// A package by the day gives a price per day (`baseFare`) and the km
/// included per day (`includedDistance`); the customer books from its
/// `minDays` to its `maxDays`. The booking's copy of the package then holds the
/// whole booking (spec 3.2), so every screen's final bill
/// (`subTotal` + extra km x `extraKmFare` + minutes beyond `includedHours` x 60
/// x `extraMinuteFare`) prices any number of days with no other change.
/// A package by the hour is booked exactly as before.
abstract final class RentalDays {
  /// The most days a package by the day can be booked for (spec 3.1).
  static const int maxDaysLimit = 365;

  /// The longest booking note (spec 3.2), in UTF-16 code units: what Dart's
  /// `String.length` and the Firestore rule's `size()` count, so an emoji is
  /// 2 and a flag 4 ([cleanNote], [NoteLengthFormatter]).
  static const int noteMaxLength = 500;

  /// The fewest days [package] can be booked for: its `minDays`, a whole
  /// number from 1 to [maxDaysLimit]; 1 when missing or unreadable.
  static int minDays(RentalPackageModel package) {
    final int? days = RentalPackageModel.wholeNumber(package.minDays);
    if (days == null || days < 1) return 1;
    return days > maxDaysLimit ? maxDaysLimit : days;
  }

  /// The most days [package] can be booked for: its `maxDays`, 1 when missing
  /// or unreadable, at most [maxDaysLimit] and never below [minDays].
  static int maxDays(RentalPackageModel package) {
    final int low = minDays(package);
    final int? days = RentalPackageModel.wholeNumber(package.maxDays);
    final int high = (days == null || days < 1) ? 1 : (days > maxDaysLimit ? maxDaysLimit : days);
    return high < low ? low : high;
  }

  /// [days] kept within [package]'s [minDays]..[maxDays].
  static int clampDays(RentalPackageModel package, int days) {
    final int low = minDays(package);
    final int high = maxDays(package);
    if (days < low) return low;
    return days > high ? high : days;
  }

  /// When a booking picked up at [pickup] for [days] days is due back: the
  /// pickup + [days] x 24 hours.
  static DateTime returnDate(DateTime pickup, int days) => pickup.add(Duration(hours: 24 * days));

  /// When the booking [order] is due back: its `returnDateTime`, else (an
  /// older copy without it) its pickup + its days x 24 h. Null for a booking
  /// by the hour.
  static DateTime? returnDateOf(RentalOrderModel order) {
    if (!order.isDaily) return null;
    final DateTime? saved = order.returnDateTime?.toDate();
    if (saved != null) return saved;
    final DateTime? pickup = order.bookingDateTime?.toDate();
    final int? days = order.rentalDays;
    return pickup == null || days == null ? null : returnDate(pickup, days);
  }

  /// [value] (an amount or a distance saved as a string) times [n], written
  /// the way the package writes it: "15000" x 3 = "45000", "99.99" x 3 =
  /// "299.97". Missing or unreadable counts as 0.
  static String times(String? value, int n) => plainNumber((double.tryParse(value?.trim() ?? '') ?? 0.0) * n);

  /// [value] (an amount saved as a string) as a plain number ("15000"), or
  /// null when it is missing or unreadable.
  static String? readable(String? value) {
    final double? number = double.tryParse(value?.trim() ?? '');
    return number == null || !number.isFinite ? null : plainNumber(number);
  }

  /// [value] as a plain string, without a trailing ".0" (45000.0 = "45000",
  /// 601.5 = "601.5"), rounded to 6 decimals.
  static String plainNumber(double value) {
    if (!value.isFinite) return '0';
    String text = value.toStringAsFixed(6);
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '');
      if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    }
    return text == '-0' ? '0' : text;
  }

  /// [package] (by the day) copied for a booking of [days] days, kept within
  /// its limits (spec 3.2): `baseFare` = price per day x days, `includedHours`
  /// = 24 x days, `includedDistance` = km per day x days, `dayFare` / `kmPerDay`
  /// = the package's own per-day values, `packageType` "daily". Every other
  /// field is copied as it is. [package] itself is not changed.
  static RentalPackageModel scaledPackage(RentalPackageModel package, int days) {
    final int n = clampDays(package, days);
    return RentalPackageModel(
      id: package.id,
      vehicleTypeId: package.vehicleTypeId,
      description: package.description,
      ordering: package.ordering,
      published: package.published,
      extraKmFare: package.extraKmFare,
      includedHours: '${24 * n}',
      extraMinuteFare: package.extraMinuteFare,
      baseFare: times(package.baseFare, n),
      createdAt: package.createdAt,
      name: package.name,
      includedDistance: times(package.includedDistance, n),
      packageType: RentalPackageModel.daily,
      minDays: package.minDays,
      maxDays: package.maxDays,
      dayFare: package.baseFare,
      kmPerDay: package.includedDistance,
    );
  }

  /// What booking [package] costs before coupon, tax and fees: its
  /// `baseFare`, or for a package by the day its price per day x [days].
  static double priceOf(RentalPackageModel? package, int days) {
    if (package == null) return 0;
    if (!package.isDaily) return double.tryParse(package.baseFare.toString()) ?? 0.0;
    return double.tryParse(times(package.baseFare, clampDays(package, days))) ?? 0.0;
  }

  /// The customer's note as it is saved: trimmed, at most [noteMaxLength]
  /// UTF-16 code units, cut only between two characters ([clipUtf16]); null
  /// when empty.
  static String? cleanNote(String? raw) {
    String text = (raw ?? '').trim();
    if (text.length > noteMaxLength) text = clipUtf16(text, noteMaxLength).trimRight();
    return text.isEmpty ? null : text;
  }

  /// The longest start of [text] that is at most [max] UTF-16 code units and
  /// ends between two characters as the reader sees them (grapheme
  /// clusters): an emoji, a flag, a family or a letter with its accent is
  /// kept whole or left out whole.
  static String clipUtf16(String text, int max) {
    if (text.length <= max) return text;
    int end = 0;
    for (final String character in text.characters) {
      if (end + character.length > max) break;
      end += character.length;
    }
    return text.substring(0, end);
  }

  /// Puts the customer's choice of [package] on the new booking [order] (its
  /// `bookingDateTime` already set): `rentalType` always. By the hour, the
  /// package and `subTotal` = its `baseFare`, exactly as before. By the day,
  /// [days] kept within the package's limits, the package scaled to them
  /// ([scaledPackage]), `subTotal` = price per day x days, and the return date.
  /// Coupons, tax, platform fee and admin commission then apply to `subTotal`
  /// as they always did.
  static void applyBooking(RentalOrderModel order, RentalPackageModel package, {int days = 1}) {
    if (!package.isDaily) {
      order.rentalType = RentalPackageModel.hourly;
      order.rentalPackageModel = package;
      order.subTotal = package.baseFare;
      order.rentalDays = null;
      order.returnDateTime = null;
      return;
    }
    final int n = clampDays(package, days);
    final RentalPackageModel scaled = scaledPackage(package, n);
    final DateTime? pickup = order.bookingDateTime?.toDate();
    order.rentalType = RentalPackageModel.daily;
    order.rentalDays = n;
    order.rentalPackageModel = scaled;
    order.subTotal = scaled.baseFare;
    order.returnDateTime = pickup == null ? null : Timestamp.fromDate(returnDate(pickup, n));
  }
}

/// Keeps the booking note field within [maxLength] UTF-16 code units
/// ([RentalDays.noteMaxLength]), counted as [RentalDays.cleanNote] and the
/// Firestore rule count them, never cutting a character in two. What is typed
/// or pasted is cut to the room left where it goes in, and the rest of the
/// note stays as it was; any other edit that goes over keeps the start of the
/// note.
class NoteLengthFormatter extends TextInputFormatter {
  const NoteLengthFormatter([this.maxLength = RentalDays.noteMaxLength]);

  final int maxLength;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final String text = newValue.text;
    if (text.length <= maxLength) return newValue;
    final String old = oldValue.text;
    final TextSelection was = oldValue.selection;
    final TextSelection now = newValue.selection;
    if (old.length <= maxLength && was.isValid && now.isValid && now.isCollapsed) {
      // The old selection [start, end) replaced by what is before the cursor.
      final int start = was.start;
      final int end = was.end;
      final int cursor = now.end;
      final String before = old.substring(0, start);
      final String after = old.substring(end);
      if (cursor >= start && cursor + after.length == text.length && text.startsWith(before) && text.endsWith(after)) {
        final String typed = RentalDays.clipUtf16(text.substring(start, cursor), maxLength - before.length - after.length);
        return TextEditingValue(text: before + typed + after, selection: TextSelection.collapsed(offset: start + typed.length));
      }
    }
    final String clipped = RentalDays.clipUtf16(text, maxLength);
    int clamp(int offset) => offset < 0 ? offset : (offset > clipped.length ? clipped.length : offset);
    return TextEditingValue(text: clipped, selection: now.copyWith(baseOffset: clamp(now.baseOffset), extentOffset: clamp(now.extentOffset)));
  }
}
