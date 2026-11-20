import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/models/cancellation_info.dart';
import 'package:driver/models/rental_package_model.dart';
import 'package:driver/models/rental_vehicle_type.dart';
import 'package:driver/models/tax_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/models/vendor_model.dart';
import 'package:driver/utils/rental_by_day.dart';

class RentalOrderModel {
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

  // ── Spideli additions (all optional; absent = today's behaviour) ──────────
  /// Region of the booking (the driver's region, spec 18.12).
  String? regionId;

  /// Customer price proposal (spec 4.9), kept raw so it round-trips:
  /// `{ amount, message, status, counterAmount, respondedBy, respondedAt, history }`.
  Map<String, dynamic>? priceProposal;

  /// Listed price kept when a proposal is accepted (read-only here; written
  /// once by RentalProposalService, never by a model save).
  String? listedPrice;

  /// Cancel-reason contract fields (`cancelReason`, `cancelledBy`, ...) and
  /// the drivers' `driverRejections`; written back only when known.
  CancellationInfo cancellation = CancellationInfo();

  // ── Rental by the day (client point 112) ────────────────────────────────
  // Written at booking by the website or the Customer app. Read only here and
  // never written back: a save merges (FireStoreUtils.rentalOrderPlace), so
  // they stay as booked. A booking made before 19 Nov 2026 has none: hourly.

  /// "hourly" or "daily" (trimmed, lower case); null when not written.
  String? rentalType;

  /// By the day: the days booked (an integer; a text "3" is read too).
  int? rentalDays;

  /// By the day: `bookingDateTime` + `rentalDays` × 24 h.
  Timestamp? returnDateTime;

  /// The customer's note, on any booking: plain text, trimmed.
  String? bookingNote;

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
  });

  RentalOrderModel.fromJson(Map<String, dynamic> json) {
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
    subTotal = json['subTotal'];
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
    regionId = json['regionId']?.toString();
    priceProposal = json['priceProposal'] is Map ? Map<String, dynamic>.from(json['priceProposal']) : null;
    listedPrice = json['listedPrice']?.toString();
    cancellation = CancellationInfo.fromJson(json);
    rentalType = RentalByDay.readType(json['rentalType']);
    rentalDays = RentalByDay.readDays(json['rentalDays']);
    returnDateTime = RentalByDay.readTime(json['returnDateTime']);
    bookingNote = RentalByDay.readNote(json['bookingNote']);
  }

  /// What the rental cards show of a booking by the day, and the customer's
  /// note (client point 112).
  RentalByDay get byDay => RentalByDay.read(
        rentalType: rentalType,
        packageType: rentalPackageModel?.packageType,
        rentalDays: rentalDays,
        returnDateTime: returnDateTime,
        bookingDateTime: bookingDateTime,
        bookingNote: bookingNote,
      );

  String? get proposalStatus => priceProposal?['status']?.toString();

  bool get hasPendingProposal => proposalStatus == 'pending';

  num? get proposedAmount => num.tryParse(priceProposal?['amount']?.toString() ?? '');

  num? get counterAmount => num.tryParse(priceProposal?['counterAmount']?.toString() ?? '');

  String? get proposalMessage => (priceProposal?['message']?.toString().isNotEmpty == true) ? priceProposal!['message'].toString() : null;

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['status'] = status;
    if (rejectedByDrivers != null) {
      data['rejectedByDrivers'] = rejectedByDrivers;
    }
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
    // Additive fields: only written when known, so a save never clears them.
    if (regionId != null && regionId!.isNotEmpty) data['regionId'] = regionId;
    if (priceProposal != null) data['priceProposal'] = priceProposal;
    // rentalType, rentalDays, returnDateTime, bookingNote: never written here
    // (client point 112); the merge keeps them as booked.
    data.addAll(cancellation.toJson());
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
