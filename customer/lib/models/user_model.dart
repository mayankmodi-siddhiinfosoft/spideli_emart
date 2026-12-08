import 'package:customer/utils/product_service_commission.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/cab_order_model.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/utils/verified_rules.dart';
import 'subscription_plan_model.dart';
import 'admin_commission_model.dart';

class UserModel {
  String? id;
  String? firstName;
  String? lastName;
  String? email;
  String? profilePictureURL;
  String? fcmToken;
  String? countryCode;
  String? countryISOCode;
  String? phoneNumber;
  num? walletAmount;
  bool? active;
  bool? isActive;
  bool? isDocumentVerify;

  /// The admin marked this profile deleted (`users.isDeleted`, F30 / F33).
  /// Read-only: never written back by [toJson].
  bool isDeleted = false;
  Timestamp? createdAt;

  /// When they accepted the Terms and the Privacy Policy at registration
  /// (client point 103). Absent on accounts older than that.
  Timestamp? termsAcceptedAt;

  /// Created by e-mail while the admin asked new accounts to confirm their
  /// address (spec F39). Written once, at sign-up; never changed after.
  bool emailVerificationRequired = false;
  String? role;
  UserLocation? location;
  UserBankDetails? userBankDetails;
  List<ShippingAddress>? shippingAddress;
  String? carPictureURL;
  List<dynamic>? inProgressOrderID;
  List<dynamic>? orderRequestData;
  String? vendorID;
  String? zoneId;
  num? rotation;
  String? appIdentifier;
  String? provider;
  String? subscriptionPlanId;
  Timestamp? subscriptionExpiryDate;
  SubscriptionPlanModel? subscriptionPlan;
  List<String>? sectionIds;
  Map<String, dynamic>? vehicleDetails;
  String? vehicleId;
  String? reviewsCount;
  String? reviewsSum;
  AdminCommission? adminCommissionModel;

  /// The Admin Product & Service Commission set on this provider, as stored
  /// ([ProductServiceCommission.fromConfig]). Read only: never written back.
  Object? productServiceCommission;
  CabOrderModel? orderCabRequestData;
  String? rideType;
  String? ownerId;
  bool? isOwner;
  bool? isAutoVerify;
  //Worker
  String? address;
  String? salary;
  double? latitude;
  double? longitude;
  String? providerId;
  bool? online;

  /// Driver / provider / worker / vendor region (admin panel). Read-only here:
  /// never written back by [toJson], so a stale copy cannot overwrite it.
  String? regionId;

  /// Customer: every region the customer has ordered in (written with
  /// `FieldValue.arrayUnion` when an order is placed). Read-only in [toJson]
  /// for the same reason.
  List<String>? regionIds;

  /// The region the customer selected in Spideli Finance's profile, for the
  /// app and the admin panel (written only by FinanceRegion.choose). Read-only
  /// in [toJson], so that saving the profile never overwrites it.
  String? financeRegionId;

  /// Customer business account (spec 8.2), written only through field updates
  /// by `BusinessAccount` and verified by the admin panel. Read-only here:
  /// never written back by [toJson].
  String? accountType;
  Map<String, dynamic>? businessProfile;

  /// Customer saved Mobile Money / Wave numbers (spec 3.4 / 7.8), written only
  /// through field updates by `SavedPaymentMethods`. Read-only in [toJson].
  List<Map<String, dynamic>>? savedPaymentMethods;

  /// Customer Finance KYC (`kycStatus` "approved", `kycLevel` "basic" /
  /// "full" / "business"), written only by the server and the admin panel.
  /// Read-only: never written back by [toJson] (the rules refuse a changed
  /// value, and order snapshots embed [toJson]). Client point 111.
  String? kycStatus;
  String? kycLevel;

  UserModel({
    this.id,
    this.firstName,
    this.lastName,
    this.active,
    this.isActive,
    this.isDocumentVerify,
    this.email,
    this.profilePictureURL,
    this.fcmToken,
    this.countryCode,
    this.countryISOCode,
    this.phoneNumber,
    this.walletAmount,
    this.createdAt,
    this.role,
    this.location,
    this.shippingAddress,
    this.carPictureURL,
    this.inProgressOrderID,
    this.orderRequestData,
    this.vendorID,
    this.zoneId,
    this.rotation,
    this.appIdentifier,
    this.provider,
    this.subscriptionPlanId,
    this.subscriptionExpiryDate,
    this.subscriptionPlan,
    this.sectionIds,
    this.vehicleDetails,
    this.vehicleId,
    this.reviewsCount,
    this.reviewsSum,
    this.adminCommissionModel,
    this.orderCabRequestData,
    this.rideType,
    this.ownerId,
    this.isOwner,
    this.address,
    this.salary,
    this.latitude,
    this.longitude,
    this.providerId,
    this.online,
    this.isAutoVerify,
    this.regionId,
    this.regionIds,
  });

  String fullName() {
    return "${firstName ?? ''} ${lastName ?? ''}";
  }

  /// The customer's green "Verified" badge (client point 111): Finance KYC
  /// approved ([VerifiedRules.customer]).
  bool get kycVerified => VerifiedRules.customer(kycStatus: kycStatus, kycLevel: kycLevel);

  double get averageRating {
    final double sum = double.tryParse(reviewsSum ?? '0') ?? 0.0;
    final double count = double.tryParse(reviewsCount ?? '0') ?? 0.0;

    if (count <= 0) return 0.0;
    return sum / count;
  }

  UserModel.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    email = json['email'];
    firstName = json['firstName'];
    lastName = json['lastName'];
    profilePictureURL = json['profilePictureURL'];
    fcmToken = json['fcmToken'];
    countryCode = json['countryCode'];
    countryISOCode = json['countryISOCode'];
    phoneNumber = json['phoneNumber'];
    walletAmount = json['wallet_amount'] ?? 0;
    createdAt = json['createdAt'];
    termsAcceptedAt = json['termsAcceptedAt'] is Timestamp ? json['termsAcceptedAt'] : null;
    emailVerificationRequired = json['emailVerificationRequired'] == true;
    active = json['active'];
    isActive = json['isActive'];
    isDocumentVerify = json['isDocumentVerify'] is bool ? json['isDocumentVerify'] : false;
    isDeleted = json['isDeleted'] == true;
    role = json['role'] ?? 'user';
    location = json['location'] != null ? UserLocation.fromJson(json['location']) : null;
    userBankDetails = json['userBankDetails'] != null ? UserBankDetails.fromJson(json['userBankDetails']) : null;
    if (json['shippingAddress'] != null) {
      shippingAddress = <ShippingAddress>[];
      json['shippingAddress'].forEach((v) {
        shippingAddress!.add(ShippingAddress.fromJson(v));
      });
    }
    carPictureURL = json['carPictureURL'];
    inProgressOrderID = json['inProgressOrderID'] ?? [];
    //orderRequestData = json['orderRequestData'] ?? [];
    if (json['orderRequestData'] is List) {
      orderRequestData = json['orderRequestData'];
    } else if (json['orderRequestData'] is Map) {
      orderRequestData = [json['orderRequestData']];
    } else {
      orderRequestData = [];
    }
    vendorID = json['vendorID'] ?? '';
    zoneId = json['zoneId'] ?? '';
    rotation = json['rotation'];
    appIdentifier = json['appIdentifier'];
    provider = json['provider'];
    subscriptionPlanId = json['subscriptionPlanId'];
    subscriptionExpiryDate = json['subscriptionExpiryDate'];
    subscriptionPlan = json['subscription_plan'] != null ? SubscriptionPlanModel.fromJson(json['subscription_plan']) : null;
    sectionIds = json['sectionIds'] != null ? List<String>.from(json['sectionIds']) : (json['sectionId'] != null && json['sectionId'].toString().isNotEmpty ? [json['sectionId'].toString()] : null);
    vehicleDetails = json['vehicleDetails'] != null ? Map<String, dynamic>.from(json['vehicleDetails']) : null;
    vehicleId = json['vehicleId'];
    reviewsCount = json['reviewsCount'] == null ? '0' : json['reviewsCount'].toString();
    reviewsSum = json['reviewsSum'] == null ? '0' : json['reviewsSum'].toString();
    adminCommissionModel = json['adminCommission'] != null ? AdminCommission.fromJson(json['adminCommission']) : null;
    productServiceCommission = json[ProductServiceCommission.configField];
    orderCabRequestData = json['ordercabRequestData'] != null ? CabOrderModel.fromJson(json['ordercabRequestData']) : null;
    rideType = json['rideType'];
    ownerId = json['ownerId'];
    isOwner = json['isOwner'];
    address = json['address'];
    salary = json['salary'];
    latitude = json['latitude'];
    longitude = json['longitude'];
    providerId = json['providerId'];
    online = json['online'];
    isAutoVerify = json['isAutoVerify'];
    regionId = (json['regionId'] == null || json['regionId'].toString().isEmpty) ? null : json['regionId'].toString();
    regionIds = json['regionIds'] is List ? (json['regionIds'] as List).map((e) => e?.toString() ?? '').where((e) => e.isNotEmpty).toList() : null;
    financeRegionId = (json['financeRegionId'] ?? '').toString().isEmpty ? null : json['financeRegionId'].toString();
    accountType = json['accountType']?.toString();
    businessProfile = json['businessProfile'] is Map ? Map<String, dynamic>.from(json['businessProfile']) : null;
    savedPaymentMethods = json['savedPaymentMethods'] is List ? (json['savedPaymentMethods'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : null;
    kycStatus = json['kycStatus']?.toString();
    kycLevel = json['kycLevel']?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['email'] = email;
    data['firstName'] = firstName;
    data['lastName'] = lastName;
    data['profilePictureURL'] = profilePictureURL;
    data['fcmToken'] = fcmToken;
    data['countryCode'] = countryCode;
    data['countryISOCode'] = countryISOCode;
    data['phoneNumber'] = phoneNumber;
    data['wallet_amount'] = walletAmount ?? 0;
    data['createdAt'] = createdAt;
    if (termsAcceptedAt != null) data['termsAcceptedAt'] = termsAcceptedAt;
    // Only ever true, and only from sign-up: an update writes the same value.
    if (emailVerificationRequired) data['emailVerificationRequired'] = true;
    data['active'] = active;
    data['isActive'] = isActive ?? false;
    data['role'] = role;
    data['isDocumentVerify'] = isDocumentVerify;
    data['zoneId'] = zoneId;
    data['sectionIds'] = sectionIds ?? [];
    if (location != null) {
      data['location'] = location!.toJson();
    }
    if (userBankDetails != null) {
      data['userBankDetails'] = userBankDetails!.toJson();
    }
    if (shippingAddress != null) {
      data['shippingAddress'] = shippingAddress!.map((v) => v.toJson()).toList();
    }
    data['rotation'] = rotation;
    data['inProgressOrderID'] = inProgressOrderID;

    if (role == Constant.userRoleDriver) {
      data['vendorID'] = vendorID;
      data['carPictureURL'] = carPictureURL;
      data['orderRequestData'] = orderRequestData;
      if (vehicleDetails != null) data['vehicleDetails'] = vehicleDetails;
      data['vehicleId'] = vehicleId ?? '';
      if (orderCabRequestData != null) {
        data['ordercabRequestData'] = orderCabRequestData!.toJson();
      }
      data['rideType'] = rideType;
      data['ownerId'] = ownerId;
      data['isOwner'] = isOwner;
      data['isAutoVerify'] = isAutoVerify;
    }
    if (role == Constant.userRoleVendor) {
      data['vendorID'] = vendorID;
      data['subscriptionPlanId'] = subscriptionPlanId;
      data['subscriptionExpiryDate'] = subscriptionExpiryDate;
      data['subscription_plan'] = subscriptionPlan?.toJson();
      data['isAutoVerify'] = isAutoVerify;
    }
    data['appIdentifier'] = appIdentifier;
    data['provider'] = provider;
    data['reviewsCount'] = reviewsCount;
    data['reviewsSum'] = reviewsSum;

    if (adminCommissionModel != null) {
      data['adminCommission'] = adminCommissionModel!.toJson();
    }
    if (role == Constant.userRoleWorker) {
      data['address'] = address;
      data['salary'] = salary;
      data['latitude'] = latitude;
      data['longitude'] = longitude;
      data['providerId'] = providerId;
      data['online'] = online;
    }
    return data;
  }
}

class UserLocation {
  double? latitude;
  double? longitude;

  UserLocation({this.latitude, this.longitude});

  UserLocation.fromJson(Map<String, dynamic> json) {
    latitude = json['latitude'];
    longitude = json['longitude'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['latitude'] = latitude;
    data['longitude'] = longitude;
    return data;
  }
}

class ShippingAddress {
  String? id;
  String? address;
  String? addressAs;
  String? landmark;
  String? locality;
  UserLocation? location;
  bool? isDefault;

  ShippingAddress({this.address, this.landmark, this.locality, this.location, this.isDefault, this.addressAs, this.id});

  ShippingAddress.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    address = json['address'];
    landmark = json['landmark'];
    locality = json['locality'];
    isDefault = json['isDefault'];
    addressAs = json['addressAs'];
    location = json['location'] == null ? null : UserLocation.fromJson(json['location']);
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['address'] = address;
    data['landmark'] = landmark;
    data['locality'] = locality;
    data['isDefault'] = isDefault;
    data['addressAs'] = addressAs;
    if (location != null) {
      data['location'] = location!.toJson();
    }
    return data;
  }

  // String getFullAddress() {
  //   return '${address == null || address!.isEmpty ? "" : address} $locality ${landmark == null || landmark!.isEmpty ? "" : landmark.toString()}';
  // }

  /// Every address shown in the app (home header, address list, order details,
  /// tracking, receipts, parcel) goes through here, so the "null" components
  /// that reverse geocoding bakes into the stored text are dropped once, in
  /// one place — see [formatAddressLine]. What is stored is not changed.
  String getFullAddress() => formatAddressLine([address, locality, landmark]);
}

class UserBankDetails {
  String bankName;
  String branchName;
  String holderName;
  String accountNumber;
  String otherDetails;

  UserBankDetails({this.bankName = '', this.otherDetails = '', this.branchName = '', this.accountNumber = '', this.holderName = ''});

  factory UserBankDetails.fromJson(Map<String, dynamic> parsedJson) {
    return UserBankDetails(
      bankName: parsedJson['bankName'] ?? '',
      branchName: parsedJson['branchName'] ?? '',
      holderName: parsedJson['holderName'] ?? '',
      accountNumber: parsedJson['accountNumber'] ?? '',
      otherDetails: parsedJson['otherDetails'] ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {'bankName': bankName, 'branchName': branchName, 'holderName': holderName, 'accountNumber': accountNumber, 'otherDetails': otherDetails};
  }
}

class CarInfo {
  String? passenger;
  String? doors;
  String? airConditioning;
  String? gear;
  String? mileage;
  String? fuelFilling;
  String? fuelType;
  String? maxPower;
  String? mph;
  String? topSpeed;
  List<dynamic>? carImage;

  CarInfo({this.passenger, this.doors, this.airConditioning, this.gear, this.mileage, this.fuelFilling, this.fuelType, this.carImage, this.maxPower, this.mph, this.topSpeed});

  CarInfo.fromJson(Map<String, dynamic> json) {
    passenger = json['passenger'] ?? "";
    doors = json['doors'] ?? "";
    airConditioning = json['air_conditioning'] ?? "";
    gear = json['gear'] ?? "";
    mileage = json['mileage'] ?? "";
    fuelFilling = json['fuel_filling'] ?? "";
    fuelType = json['fuel_type'] ?? "";
    carImage = json['car_image'] ?? [];
    maxPower = json['maxPower'] ?? "";
    mph = json['mph'] ?? "";
    topSpeed = json['topSpeed'] ?? "";
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['passenger'] = passenger;
    data['doors'] = doors;
    data['air_conditioning'] = airConditioning;
    data['gear'] = gear;
    data['mileage'] = mileage;
    data['fuel_filling'] = fuelFilling;
    data['fuel_type'] = fuelType;
    data['car_image'] = carImage;
    data['maxPower'] = maxPower;
    data['mph'] = mph;
    data['topSpeed'] = topSpeed;
    return data;
  }
}

class UserSettings {
  bool pushNewMessages;

  bool orderUpdates;

  bool newArrivals;

  bool promotions;

  UserSettings({this.pushNewMessages = true, this.orderUpdates = true, this.newArrivals = true, this.promotions = true});

  factory UserSettings.fromJson(Map<dynamic, dynamic> parsedJson) {
    return UserSettings(
      pushNewMessages: parsedJson['pushNewMessages'] ?? true,
      orderUpdates: parsedJson['orderUpdates'] ?? true,
      newArrivals: parsedJson['newArrivals'] ?? true,
      promotions: parsedJson['promotions'] ?? true,
    );
  }

  Map<String, dynamic> toJson() {
    return {'pushNewMessages': pushNewMessages, 'orderUpdates': orderUpdates, 'newArrivals': newArrivals, 'promotions': promotions};
  }
}
