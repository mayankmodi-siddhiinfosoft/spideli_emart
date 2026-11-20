import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/cancellation_fields.dart';
import 'package:customer/models/rental_package_model.dart';
import 'package:customer/models/rental_vehicle_type.dart';
import 'package:customer/models/tax_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';

class RentalOrderModel with CancellationFields {
  /// Region the record belongs to (spec 18.12). History amounts use its
  /// currency; see `RegionService.currencyForRecord`.
  String? regionId;
  String? status;
  List<dynamic>? rejectedByDrivers;
  String? couponId;
  Timestamp? bookingDateTime;
  bool? paymentStatus;
  String? discount;
  String? authorID;
  Timestamp? createdAt;
  String? adminCommissionType;
  String? sourceLocationName;
  List<TaxModel>? taxSetting;
  String? id;
  String? adminCommission;
  String? couponCode;
  String? sectionId;
  String? tipAmount;
  String? vehicleId;
  String? paymentMethod;
  RentalVehicleType? rentalVehicleType;
  RentalPackageModel? rentalPackageModel;
  String? otpCode;
  DestinationLocation? sourceLocation;
  UserModel? author;
  UserModel? driver;
  String? driverId;
  String? subTotal;
  Timestamp? startTime;
  Timestamp? endTime;
  String? startKitoMetersReading;
  String? endKitoMetersReading;
  String? zoneId;
  G? sourcePoint;
  String? platformFee;
  List<TaxModel>? platformTax;

  /// RentalCar price proposal (spec 4.9 / 7.11, APP-CONTRACT):
  /// `{amount, message, status, counterAmount?, respondedBy?, respondedAt?, history[]}`.
  /// Answered by the Driver app, so [toJson] never writes it: it is written at
  /// creation and by `RentalProposalService` (guarded transactions) only.
  Map<String, dynamic>? priceProposal;

  /// The listed price kept when a proposal changes `subTotal`. Not in [toJson].
  String? listedPrice;

  /// Client point 112 (APP-SPEC-112 §3.2): "hourly" or "daily", on every new
  /// booking. An older booking has none and is by the hour ([isDaily]).
  String? rentalType;

  /// A booking by the day: the days booked, and when the car is due back
  /// (`bookingDateTime` + days x 24 h). [rentalPackageModel] then holds the
  /// package scaled to the days (`RentalDays.scaledPackage`).
  int? rentalDays;
  Timestamp? returnDateTime;

  /// The customer's note for the car owner, any booking: trimmed, 500
  /// UTF-16 code units at most, absent when empty. Shown as plain text only.
  String? bookingNote;

  // Cancellation (contract): fields from [CancellationFields], written by
  // `RentalBookingCancellation` with the status; [toJson] writes back only
  // the ones present, so no later save clears them.

  RentalOrderModel({
    this.status,
    this.rejectedByDrivers,
    this.bookingDateTime,
    this.paymentStatus,
    this.discount,
    this.authorID,
    this.createdAt,
    this.adminCommissionType,
    this.sourceLocationName,
    this.id,
    this.adminCommission,
    this.couponCode,
    this.couponId,
    this.sectionId,
    this.tipAmount,
    this.vehicleId,
    this.paymentMethod,
    this.rentalVehicleType,
    this.rentalPackageModel,
    this.otpCode,
    this.sourceLocation,
    this.author,
    this.subTotal,
    this.driver,
    this.driverId,
    this.startTime,
    this.endTime,
    this.startKitoMetersReading,
    this.endKitoMetersReading,
    this.zoneId,
    this.sourcePoint,
    this.platformFee,
    this.taxSetting,
    this.platformTax,
    this.rentalType,
    this.rentalDays,
    this.returnDateTime,
    this.bookingNote,
  });

  RentalOrderModel.fromJson(Map<String, dynamic> json) {
    regionId = (json['regionId'] == null || json['regionId'].toString().isEmpty) ? null : json['regionId'].toString();
    status = json['status'];
    rejectedByDrivers = json['rejectedByDrivers'] ?? [];
    couponId = json['couponId'];
    bookingDateTime = json['bookingDateTime'];
    paymentStatus = json['paymentStatus'];
    discount = json['discount'] == null ? "0.0" : json['discount'].toString();
    authorID = json['authorID'];
    createdAt = json['createdAt'];
    adminCommissionType = json['adminCommissionType'];
    sourceLocationName = json['sourceLocationName'];
    id = json['id'];
    adminCommission = json['adminCommission'];
    couponCode = json['couponCode'];
    sectionId = json['sectionId'];
    tipAmount = json['tip_amount'];
    vehicleId = json['vehicleId'];
    paymentMethod = json['paymentMethod'];
    rentalVehicleType = json['rentalVehicleType'] != null ? RentalVehicleType.fromJson(json['rentalVehicleType']) : null;
    rentalPackageModel = json['rentalPackageModel'] != null ? RentalPackageModel.fromJson(json['rentalPackageModel']) : null;
    otpCode = json['otpCode'];
    sourceLocation = json['sourceLocation'] != null ? DestinationLocation.fromJson(json['sourceLocation']) : null;
    author = json['author'] != null ? UserModel.fromJson(json['author']) : null;
    subTotal = json['subTotal']?.toString();
    driver = json['driver'] != null ? UserModel.fromJson(json['driver']) : null;
    driverId = json['driverId'];
    startTime = json['startTime'];
    endTime = json['endTime'];
    startKitoMetersReading = json['startKitoMetersReading'] ?? "0.0";
    endKitoMetersReading = json['endKitoMetersReading'] ?? "0.0";
    zoneId = json['zoneId'];
    sourcePoint = json['sourcePoint'] != null ? G.fromJson(json['sourcePoint']) : null;
    if (json['taxSetting'] != null) {
      taxSetting = <TaxModel>[];
      json['taxSetting'].forEach((v) {
        taxSetting!.add(TaxModel.fromJson(v));
      });
    }
    platformFee = json['platformFee'];
    if (json['platformTax'] != null) {
      platformTax = <TaxModel>[];
      json['platformTax'].forEach((v) {
        platformTax!.add(TaxModel.fromJson(v));
      });
    }
    priceProposal = json['priceProposal'] is Map ? Map<String, dynamic>.from(json['priceProposal']) : null;
    listedPrice = json['listedPrice']?.toString();
    rentalType = json['rentalType']?.toString();
    rentalDays = RentalPackageModel.wholeNumber(json['rentalDays']);
    returnDateTime = _timestampOf(json['returnDateTime']);
    bookingNote = json['bookingNote']?.toString();
    readCancellation(json);
  }

  /// A booking by the day (client point 112); one without `rentalType` (made
  /// before 19 Nov 2026, or by an older app) is by the hour.
  bool get isDaily => rentalType?.trim().toLowerCase() == RentalPackageModel.daily;

  /// The customer's note to show (plain text), or null when there is none.
  String? get note {
    final String text = bookingNote?.trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// `returnDateTime` as saved (a Timestamp); also a date, an ISO string,
  /// milliseconds, or `{seconds, nanoseconds}`. Anything else (or out of
  /// range): null, never an error that would hide the booking.
  static Timestamp? _timestampOf(Object? value) {
    try {
      if (value is Timestamp) return value;
      if (value is DateTime) return Timestamp.fromDate(value);
      if (value is int) return Timestamp.fromMillisecondsSinceEpoch(value);
      if (value is String) {
        final DateTime? date = DateTime.tryParse(value.trim());
        return date == null ? null : Timestamp.fromDate(date);
      }
      if (value is Map) {
        final Object? seconds = value['seconds'] ?? value['_seconds'];
        final Object? nanoseconds = value['nanoseconds'] ?? value['_nanoseconds'];
        if (seconds is num) return Timestamp(seconds.toInt(), nanoseconds is num ? nanoseconds.toInt() : 0);
      }
    } catch (_) {
      // Out of the Timestamp range: treated as missing.
    }
    return null;
  }

  /// "pending" | "accepted" | "rejected" | "countered", or null (no proposal).
  String? get proposalStatus => priceProposal?['status']?.toString();

  num? get proposedAmount => num.tryParse(priceProposal?['amount']?.toString() ?? '');

  num? get counterAmount => num.tryParse(priceProposal?['counterAmount']?.toString() ?? '');

  String? get proposalMessage => (priceProposal?['message']?.toString().isNotEmpty == true) ? priceProposal!['message'].toString() : null;

  List<Map<String, dynamic>> get proposalHistory =>
      priceProposal?['history'] is List ? (priceProposal!['history'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['status'] = status;
    // `rejectedByDrivers` is read only here: it is the dispatch Cloud
    // Function's exclusion list (the Driver app adds itself on a reject or
    // timeout); a write from a stale copy would drop a driver who declined.
    data['couponId'] = couponId;
    data['bookingDateTime'] = bookingDateTime;
    data['paymentStatus'] = paymentStatus;
    data['discount'] = discount;
    data['authorID'] = authorID;
    data['createdAt'] = createdAt;
    data['adminCommissionType'] = adminCommissionType;
    data['sourceLocationName'] = sourceLocationName;
    if (taxSetting != null) {
      data['taxSetting'] = taxSetting!.map((v) => v.toJson()).toList();
    }
    data['id'] = id;
    data['adminCommission'] = adminCommission;
    data['couponCode'] = couponCode;
    data['sectionId'] = sectionId;
    data['tip_amount'] = tipAmount;
    data['vehicleId'] = vehicleId;
    data['paymentMethod'] = paymentMethod;
    data['driverId'] = driverId;
    if (driver != null) {
      data['driver'] = driver!.toJson();
    }

    if (rentalVehicleType != null) {
      data['rentalVehicleType'] = rentalVehicleType!.toJson();
    }

    if (rentalPackageModel != null) {
      data['rentalPackageModel'] = rentalPackageModel!.toJson();
    }
    data['otpCode'] = otpCode;
    if (sourceLocation != null) {
      data['sourceLocation'] = sourceLocation!.toJson();
    }
    if (author != null) {
      data['author'] = author!.toJson();
    }
    data['subTotal'] = subTotal;
    data['startTime'] = startTime;
    data['endTime'] = endTime;
    data['startKitoMetersReading'] = startKitoMetersReading;
    data['endKitoMetersReading'] = endKitoMetersReading;
    data['zoneId'] = zoneId;
    if (sourcePoint != null) {
      data['sourcePoint'] = sourcePoint!.toJson();
    }
    data['platformFee'] = platformFee;
    if (taxSetting != null) {
      data['taxSetting'] = taxSetting!.map((v) => v.toJson()).toList();
    }
    if (platformTax != null) {
      data['platformTax'] = platformTax!.map((v) => v.toJson()).toList();
    }
    if (regionId != null) data['regionId'] = regionId;
    // Client point 112: only when set, so a booking by the hour gains nothing
    // but `rentalType` (and its note, when it has one).
    if (rentalType != null) data['rentalType'] = rentalType;
    if (rentalDays != null) data['rentalDays'] = rentalDays;
    if (returnDateTime != null) data['returnDateTime'] = returnDateTime;
    if (bookingNote != null && bookingNote!.isNotEmpty) data['bookingNote'] = bookingNote;
    writeCancellation(data);
    return data;
  }
}

class DestinationLocation {
  double? longitude;
  double? latitude;

  DestinationLocation({this.longitude, this.latitude});

  DestinationLocation.fromJson(Map<String, dynamic> json) {
    longitude = json['longitude'];
    latitude = json['latitude'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['longitude'] = longitude;
    data['latitude'] = latitude;
    return data;
  }
}
