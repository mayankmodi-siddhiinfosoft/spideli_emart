import 'package:cloud_firestore/cloud_firestore.dart';

class RentalPackageModel {
  /// `packageType` (client point 112, APP-SPEC-112 §3.1): a package by the
  /// hour (every package created before 19 Nov 2026 has no `packageType`) or
  /// by the day.
  static const String hourly = 'hourly';
  static const String daily = 'daily';

  String? id;
  String? vehicleTypeId;
  String? description;
  String? ordering;
  bool? published;
  String? extraKmFare;
  String? includedHours;
  String? extraMinuteFare;
  String? baseFare;
  Timestamp? createdAt;
  String? name;
  String? includedDistance;

  /// "hourly" or "daily"; missing = "hourly" ([isDaily]).
  String? packageType;

  /// A package by the day: the fewest and most days a customer can book
  /// (strings, as the admin saves them; read with `RentalDays.minDays` /
  /// `RentalDays.maxDays`).
  String? minDays;
  String? maxDays;

  /// A booking's copy of a package by the day only (spec 3.2): the package's
  /// own `baseFare` (one day) and `includedDistance` (km per day), kept for
  /// display while `baseFare` / `includedDistance` hold the whole booking.
  String? dayFare;
  String? kmPerDay;

  RentalPackageModel(
      {this.id,
        this.vehicleTypeId,
        this.description,
        this.ordering,
        this.published,
        this.extraKmFare,
        this.includedHours,
        this.extraMinuteFare,
        this.baseFare,
        this.createdAt,
        this.name,
        this.includedDistance,
        this.packageType,
        this.minDays,
        this.maxDays,
        this.dayFare,
        this.kmPerDay});

  RentalPackageModel.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    vehicleTypeId = json['vehicleTypeId'];
    description = json['description'];
    // Amounts and counts are strings; one saved as a number is read too.
    ordering = json['ordering']?.toString();
    published = json['published'];
    extraKmFare = json['extraKmFare']?.toString();
    includedHours = json['includedHours']?.toString();
    extraMinuteFare = json['extraMinuteFare']?.toString();
    baseFare = json['baseFare']?.toString();
    createdAt = json['createdAt'];
    name = json['name'];
    includedDistance = json['includedDistance']?.toString();
    packageType = json['packageType']?.toString();
    minDays = json['minDays']?.toString();
    maxDays = json['maxDays']?.toString();
    dayFare = json['dayFare']?.toString();
    kmPerDay = json['kmPerDay']?.toString();
  }

  /// A package (or a booking's copy of one) by the day.
  bool get isDaily => packageType?.trim().toLowerCase() == daily;

  /// A whole number from a field saved as a string ("3"); a number (3, 3.0)
  /// or "3.0" is read too. Missing, empty, fractional or unreadable: null.
  static int? wholeNumber(Object? value) {
    if (value is int) return value;
    final double? number = value is num ? value.toDouble() : double.tryParse(value?.toString().trim() ?? '');
    if (number == null || !number.isFinite || number != number.truncateToDouble()) return null;
    return number.clamp(-1e9, 1e9).toInt();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['vehicleTypeId'] = vehicleTypeId;
    data['description'] = description;
    data['ordering'] = ordering;
    data['published'] = published;
    data['extraKmFare'] = extraKmFare;
    data['includedHours'] = includedHours;
    data['extraMinuteFare'] = extraMinuteFare;
    data['baseFare'] = baseFare;
    data['createdAt'] = createdAt;
    data['name'] = name;
    data['includedDistance'] = includedDistance;
    // A package by the hour is copied into a booking exactly as before; only
    // one by the day carries the day fields (spec 3.2).
    if (isDaily) {
      data['packageType'] = daily;
      if (minDays != null) data['minDays'] = minDays;
      if (maxDays != null) data['maxDays'] = maxDays;
      if (dayFare != null) data['dayFare'] = dayFare;
      if (kmPerDay != null) data['kmPerDay'] = kmPerDay;
    }
    return data;
  }
}
