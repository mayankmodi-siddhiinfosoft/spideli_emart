import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:vendor/models/admin_commission_model.dart';
import 'package:vendor/models/subscription_plan_model.dart';
import 'package:vendor/widget/geoflutterfire/src/models/point.dart';

class VendorModel {
  String? author;
  bool? dineInActive;
  String? openDineTime;
  List<dynamic>? categoryID;
  String? id;
  String? categoryPhoto;
  List<dynamic>? restaurantMenuPhotos;
  List<WorkingHours>? workingHours;
  String? location;
  String? fcmToken;
  G? g;
  bool? hidephotos;
  bool? reststatus;
  Filters? filters;
  AdminCommission? adminCommission;
  String? photo;
  String? description;
  num? walletAmount;
  String? closeDineTime;
  String? zoneId;
  Timestamp? createdAt;
  double? longitude;
  bool? enabledDiveInFuture;
  String? restaurantCost;
  DeliveryCharge? deliveryCharge;
  String? authorProfilePic;
  String? authorName;
  String? phonenumber;
  List<SpecialDiscount>? specialDiscount;
  bool? specialDiscountEnable;
  GeoPoint? coordinates;
  num? reviewsSum;
  num? reviewsCount;
  List<dynamic>? photos;
  String? title;
  List<dynamic>? categoryTitle;
  double? latitude;
  String? subscriptionPlanId;
  Timestamp? subscriptionExpiryDate;
  SubscriptionPlanModel? subscriptionPlan;
  String? subscriptionTotalOrders;
  String? sectionId;
  bool? isSelfDelivery;
  String? packagingCharge;

  /// The store's region (`regions/{id}`). Written by the store/admin panels and
  /// by the store form here; drives currency and per-region delivery charges.
  String? regionId;

  /// This store's own withdrawable balance (`vendors/{id}.wallet_amount`).
  /// Read-only on this model: it is only ever changed by
  /// [VendorWallets] inside a transaction, never written
  /// back from here, so a stale copy can't overwrite a credit.
  num? storeWalletAmount;

  /// `vendors/{id}.isDocumentVerify`, synced by the admin panel when it
  /// approves the owner's documents (client point 111). null when absent (an
  /// older store): then the owner's `users/{author}.isDocumentVerify` decides
  /// (`VerifiedRules.store`). Read-only: never written back by [toJson], so a
  /// store save or an order snapshot never overwrites or freezes the admin's
  /// value.
  bool? isDocumentVerify;

  /// `vendors/{id}.ownerDeleted` (spec F30): the owner deleted their account,
  /// so the store is closed and is not offered to be opened again. Written by
  /// the server only: never written back by [toJson].
  bool ownerDeleted = false;

  /// The store's company logo (`vendors/{id}.logo`, an image address; client
  /// point 46), chosen in Store information apart from the store's photos.
  /// null when the store has none.
  ///
  /// Never written back by [toJson]: only Store information saves it
  /// (`FireStoreUtils.updateVendor(withLogo: true)`, or with a new store), so
  /// another screen's older copy of the store never puts an old logo back,
  /// and an order's copy of the store never freezes it.
  String? logo;

  /// Whether the store has a logo the app shows: an `https://` address only
  /// (spec F46 §4).
  bool get hasLogo => (logo ?? '').trim().startsWith('https://');

  /// The picture that stands for the store in a small tile (the home header,
  /// My Stores, the store picker): its logo, else its first photo.
  String? get logoOrPhoto => hasLogo ? logo!.trim() : photo;

  VendorModel({
    this.author,
    this.dineInActive,
    this.openDineTime,
    this.categoryID,
    this.id,
    this.categoryPhoto,
    this.restaurantMenuPhotos,
    this.workingHours,
    this.location,
    this.fcmToken,
    this.g,
    this.hidephotos,
    this.reststatus,
    this.filters,
    this.reviewsCount,
    this.photo,
    this.description,
    this.walletAmount,
    this.closeDineTime,
    this.zoneId,
    this.createdAt,
    this.longitude,
    this.enabledDiveInFuture,
    this.restaurantCost,
    this.deliveryCharge,
    this.adminCommission,
    this.authorProfilePic,
    this.authorName,
    this.phonenumber,
    this.specialDiscount,
    this.specialDiscountEnable,
    this.coordinates,
    this.reviewsSum,
    this.photos,
    this.title,
    this.categoryTitle,
    this.latitude,
    this.subscriptionPlanId,
    this.subscriptionExpiryDate,
    this.subscriptionPlan,
    this.subscriptionTotalOrders,
    this.sectionId,
    this.isSelfDelivery,
    this.packagingCharge,
    this.regionId,
    this.storeWalletAmount,
  });

  VendorModel.fromJson(Map<String, dynamic> json) {
    author = json['author'];
    dineInActive = json['dine_in_active'];
    openDineTime = json['openDineTime'];
    categoryID = json['categoryID'] is String ? [] : json['categoryID'] ?? [];
    id = json['id'];
    categoryPhoto = json['categoryPhoto'];
    restaurantMenuPhotos = json['restaurantMenuPhotos'] ?? [];
    if (json['workingHours'] != null) {
      workingHours = <WorkingHours>[];
      json['workingHours'].forEach((v) {
        workingHours!.add(WorkingHours.fromJson(v));
      });
    }
    location = json['location'];
    fcmToken = json['fcmToken'];
    g = json['g'] != null ? G.fromJson(json['g']) : null;
    hidephotos = json['hidephotos'];
    reststatus = json['reststatus'];
    filters = json['filters'] != null ? Filters.fromJson(json['filters']) : null;
    reviewsCount = json['reviewsCount'] ?? 0.0;
    photo = json['photo'];
    description = json['description'];
    walletAmount = json['walletAmount'];
    closeDineTime = json['closeDineTime'];
    zoneId = json['zoneId'];
    createdAt = json['createdAt'];
    longitude = parseCoordinate(json['longitude']);
    enabledDiveInFuture = json['enabledDiveInFuture'];
    restaurantCost = json['restaurantCost']?.toString();
    deliveryCharge = json['DeliveryCharge'] != null ? DeliveryCharge.fromJson(json['DeliveryCharge']) : null;
    adminCommission = json['adminCommission'] != null ? AdminCommission.fromJson(json['adminCommission']) : null;
    authorProfilePic = json['authorProfilePic'];
    authorName = json['authorName'];
    phonenumber = json['phonenumber'];
    if (json['specialDiscount'] != null) {
      specialDiscount = <SpecialDiscount>[];
      json['specialDiscount'].forEach((v) {
        specialDiscount!.add(SpecialDiscount.fromJson(v));
      });
    }
    specialDiscountEnable = json['specialDiscountEnable'];
    coordinates = json['coordinates'] is GeoPoint ? json['coordinates'] : null;
    reviewsSum = json['reviewsSum'] ?? 0.0;
    photos = json['photos'] ?? [];
    title = json['title'];
    categoryTitle = json['categoryTitle'] is String ? [] : json['categoryTitle'] ?? [];
    latitude = parseCoordinate(json['latitude']);
    // Half a position, or exactly 0,0, is no position: the store shows
    // "Location not set" instead of a pin in the Gulf of Guinea. The stored
    // value is left as it is (toJson skips nulls).
    if (latitude == null || longitude == null || (latitude == 0 && longitude == 0)) {
      latitude = null;
      longitude = null;
    }
    subscriptionPlanId = json['subscriptionPlanId'];
    subscriptionExpiryDate = json['subscriptionExpiryDate'];
    subscriptionPlan = json['subscription_plan'] != null ? SubscriptionPlanModel.fromJson(json['subscription_plan']) : null;
    subscriptionTotalOrders = json['subscriptionTotalOrders'];
    sectionId = json['section_id'];
    isSelfDelivery = json['isSelfDelivery'] ?? false;
    packagingCharge = json['packagingCharge'] ?? "0";
    regionId = json['regionId'];
    // Older panel writes stored this as a string (toFixed()), so parse.
    storeWalletAmount = num.tryParse(json['wallet_amount']?.toString() ?? '') ?? 0;
    isDocumentVerify = json['isDocumentVerify'] is bool ? json['isDocumentVerify'] : null;
    ownerDeleted = json['ownerDeleted'] == true || json['ownerDeleted'] == 'true';
    logo = json['logo'] is String && (json['logo'] as String).trim().isNotEmpty ? (json['logo'] as String).trim() : null;
  }

  /// A latitude / longitude as stored by the apps (numbers) or the panels
  /// (strings). Blank, `"null"`, non-numeric or non-finite values are null:
  /// `double.parse("")` used to throw here, so a store with `""` coordinates
  /// (3 live stores) failed to load at all, as did any order snapshotting it.
  static double? parseCoordinate(Object? value) {
    if (value == null) return null;
    final double? parsed = value is num ? value.toDouble() : double.tryParse(value.toString().trim());
    if (parsed == null || parsed.isNaN || parsed.isInfinite) return null;
    return parsed;
  }

  /// A coordinate as the panels store it: a string, full precision.
  static String coordinateText(double value) => value.toString();

  /// Fills every position field from ONE place pick (report 02#2): the
  /// address text (`location`), `latitude` / `longitude`, the `coordinates`
  /// GeoPoint and GeoFirestore's `g`, so they can never disagree. There is no
  /// other way the Store app sets them.
  void setPosition({required String address, required double latitude, required double longitude}) {
    location = address;
    this.latitude = latitude;
    this.longitude = longitude;
    coordinates = GeoPoint(latitude, longitude);
    g = G(geohash: GeoFirePoint(latitude, longitude).hash, geopoint: GeoPoint(latitude, longitude));
  }

  /// True when the store has a usable map position.
  bool get hasLocation => latitude != null && longitude != null;

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['author'] = author;
    data['dine_in_active'] = dineInActive;
    data['openDineTime'] = openDineTime;
    data['categoryID'] = categoryID;
    data['id'] = id;
    data['categoryPhoto'] = categoryPhoto;
    data['restaurantMenuPhotos'] = restaurantMenuPhotos;
    data['subscriptionPlanId'] = subscriptionPlanId;
    data['subscriptionExpiryDate'] = subscriptionExpiryDate;
    data['subscription_plan'] = subscriptionPlan?.toJson();
    data['subscriptionTotalOrders'] = subscriptionTotalOrders;
    data['section_id'] = sectionId;
    if (workingHours != null) {
      data['workingHours'] = workingHours!.map((v) => v.toJson()).toList();
    }
    data['location'] = location;
    data['fcmToken'] = fcmToken;
    if (g != null) {
      data['g'] = g!.toJson();
    }
    data['hidephotos'] = hidephotos;
    data['reststatus'] = reststatus;
    if (filters != null) {
      data['filters'] = filters!.toJson();
    }
    data['reviewsCount'] = reviewsCount;
    data['photo'] = photo;
    data['description'] = description;
    data['walletAmount'] = walletAmount;
    data['closeDineTime'] = closeDineTime;
    data['zoneId'] = zoneId;
    data['createdAt'] = createdAt;
    // Only a known position is written: a store saved with `""` keeps it on
    // unrelated saves (merge-fields), instead of being rewritten as null.
    // Written as strings, the shape the panels write and every store carries
    // (report 02#2); every app reads both.
    if (longitude != null) data['longitude'] = coordinateText(longitude!);
    data['enabledDiveInFuture'] = enabledDiveInFuture;
    data['restaurantCost'] = restaurantCost;
    if (deliveryCharge != null) {
      data['DeliveryCharge'] = deliveryCharge!.toJson();
    }
    if (adminCommission != null) {
      data['adminCommission'] = adminCommission!.toJson();
    }
    data['authorProfilePic'] = authorProfilePic;
    data['authorName'] = authorName;
    data['phonenumber'] = phonenumber;
    if (specialDiscount != null) {
      data['specialDiscount'] = specialDiscount!.map((v) => v.toJson()).toList();
    }
    data['specialDiscountEnable'] = specialDiscountEnable;
    if (coordinates != null) data['coordinates'] = coordinates;
    data['reviewsSum'] = reviewsSum;
    data['photos'] = photos;
    data['title'] = title;
    data['categoryTitle'] = categoryTitle;
    if (latitude != null) data['latitude'] = coordinateText(latitude!);
    data['isSelfDelivery'] = isSelfDelivery ?? false;
    data['packagingCharge'] = packagingCharge;
    if (regionId != null) {
      data['regionId'] = regionId;
    }
    return data;
  }
}

class WorkingHours {
  String? day;
  List<Timeslot>? timeslot;

  WorkingHours({this.day, this.timeslot});

  WorkingHours.fromJson(Map<String, dynamic> json) {
    day = json['day'];
    if (json['timeslot'] != null) {
      timeslot = <Timeslot>[];
      json['timeslot'].forEach((v) {
        timeslot!.add(Timeslot.fromJson(v));
      });
    }
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['day'] = day;
    if (timeslot != null) {
      data['timeslot'] = timeslot!.map((v) => v.toJson()).toList();
    }
    return data;
  }
}

class Timeslot {
  String? to;
  String? from;

  Timeslot({this.to, this.from});

  Timeslot.fromJson(Map<String, dynamic> json) {
    to = json['to'];
    from = json['from'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['to'] = to;
    data['from'] = from;
    return data;
  }
}

class G {
  String? geohash;
  GeoPoint? geopoint;

  G({this.geohash, this.geopoint});

  G.fromJson(Map<String, dynamic> json) {
    geohash = json['geohash'];
    geopoint = json['geopoint'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['geohash'] = geohash;
    data['geopoint'] = geopoint;
    return data;
  }
}

class Filters {
  String? goodForLunch;
  String? outdoorSeating;
  String? liveMusic;
  String? vegetarianFriendly;
  String? goodForDinner;
  String? goodForBreakfast;
  String? freeWiFi;
  String? takesReservations;

  Filters({this.goodForLunch, this.outdoorSeating, this.liveMusic, this.vegetarianFriendly, this.goodForDinner, this.goodForBreakfast, this.freeWiFi, this.takesReservations});

  Filters.fromJson(Map<String, dynamic> json) {
    goodForLunch = json['Good for Lunch'];
    outdoorSeating = json['Outdoor Seating'];
    liveMusic = json['Live Music'];
    vegetarianFriendly = json['Vegetarian Friendly'];
    goodForDinner = json['Good for Dinner'];
    goodForBreakfast = json['Good for Breakfast'];
    freeWiFi = json['Free Wi-Fi'];
    takesReservations = json['Takes Reservations'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['Good for Lunch'] = goodForLunch;
    data['Outdoor Seating'] = outdoorSeating;
    data['Live Music'] = liveMusic;
    data['Vegetarian Friendly'] = vegetarianFriendly;
    data['Good for Dinner'] = goodForDinner;
    data['Good for Breakfast'] = goodForBreakfast;
    data['Free Wi-Fi'] = freeWiFi;
    data['Takes Reservations'] = takesReservations;
    return data;
  }
}

class DeliveryCharge {
  num? minimumDeliveryChargesWithinKm;
  num? minimumDeliveryCharges;
  num? deliveryChargesPerKm;
  bool? vendorCanModify;

  DeliveryCharge({this.minimumDeliveryChargesWithinKm, this.minimumDeliveryCharges, this.deliveryChargesPerKm, this.vendorCanModify});

  DeliveryCharge.fromJson(Map<String, dynamic> json) {
    minimumDeliveryChargesWithinKm = json['minimum_delivery_charges_within_km'];
    minimumDeliveryCharges = json['minimum_delivery_charges'];
    deliveryChargesPerKm = json['delivery_charges_per_km'];
    vendorCanModify = json['vendor_can_modify'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['minimum_delivery_charges_within_km'] = minimumDeliveryChargesWithinKm;
    data['minimum_delivery_charges'] = minimumDeliveryCharges;
    data['delivery_charges_per_km'] = deliveryChargesPerKm;
    data['vendor_can_modify'] = vendorCanModify;
    return data;
  }
}

class SpecialDiscount {
  String? day;
  List<SpecialDiscountTimeslot>? timeslot;

  SpecialDiscount({this.day, this.timeslot});

  SpecialDiscount.fromJson(Map<String, dynamic> json) {
    day = json['day'];
    if (json['timeslot'] != null) {
      timeslot = <SpecialDiscountTimeslot>[];
      json['timeslot'].forEach((v) {
        timeslot!.add(SpecialDiscountTimeslot.fromJson(v));
      });
    }
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['day'] = day;
    if (timeslot != null) {
      data['timeslot'] = timeslot!.map((v) => v.toJson()).toList();
    }
    return data;
  }
}

class SpecialDiscountTimeslot {
  String? discount;
  String? discountType;
  String? to;
  String? type;
  String? from;

  SpecialDiscountTimeslot({this.discount, this.discountType, this.to, this.type, this.from});

  SpecialDiscountTimeslot.fromJson(Map<String, dynamic> json) {
    discount = json['discount'];
    discountType = json['discount_type'];
    to = json['to'];
    type = json['type'];
    from = json['from'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['discount'] = discount;
    data['discount_type'] = discountType;
    data['to'] = to;
    data['type'] = type;
    data['from'] = from;
    return data;
  }
}
