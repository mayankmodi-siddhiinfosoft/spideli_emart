import 'package:customer/utils/product_service_commission.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/subscription_plan_model.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/utils/region_service.dart';

import 'admin_commission_model.dart';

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

  /// The owner deleted their account (spec F30): not listed, and takes no
  /// order. Written by the server only, so not in [toJson].
  bool ownerDeleted = false;
  Filters? filters;
  AdminCommission? adminCommission;

  /// The Admin Product & Service Commission set on this store, as stored
  /// ([ProductServiceCommission.fromConfig]). Read only: never written back.
  Object? productServiceCommission;
  String? photo;
  String? description;
  num? walletAmount;
  String? closeDineTime;
  String? zoneId;

  /// The store's region (admin panel). See `RegionService.regionOfVendor`.
  String? regionId;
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

  /// `vendors/{id}.isDocumentVerify`, synced by the admin panel when it
  /// approves the owner's documents (client point 111). null when absent (an
  /// older store): then the owner's `users/{author}.isDocumentVerify` decides
  /// (`VerifiedRules.store`). Read-only: never written back by [toJson], so an
  /// order or booking snapshot never freezes it.
  bool? isDocumentVerify;

  /// The store's company logo (`vendors/{id}.logo`, an image address; client
  /// point 46), chosen by the store in its app. null when it has none.
  /// Read-only: never written back by [toJson], so an order or booking
  /// snapshot never freezes it.
  String? logo;

  /// Whether the store has a logo to show.
  /// Only an `https://` address is shown (spec F46 §4).
  bool get hasLogo => (logo ?? '').trim().startsWith('https://');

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
    this.regionId,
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
    ownerDeleted = json['ownerDeleted'] == true;
    filters = json['filters'] != null ? Filters.fromJson(json['filters']) : null;
    reviewsCount = num.parse('${json['reviewsCount'] ?? 0.0}');
    photo = json['photo'];
    description = json['description'];
    walletAmount = json['walletAmount'];
    closeDineTime = json['closeDineTime'];
    zoneId = json['zoneId'];
    regionId = (json['regionId'] == null || json['regionId'].toString().isEmpty) ? null : json['regionId'].toString();
    // createdAt = json['createdAt'];
    enabledDiveInFuture = json['enabledDiveInFuture'];
    restaurantCost = json['restaurantCost']?.toString();
    deliveryCharge = json['DeliveryCharge'] != null ? DeliveryCharge.fromJson(json['DeliveryCharge']) : null;
    adminCommission = json['adminCommission'] != null ? AdminCommission.fromJson(json['adminCommission']) : null;
    productServiceCommission = json[ProductServiceCommission.configField];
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
    reviewsSum = num.parse('${json['reviewsSum'] ?? 0.0}');
    photos = json['photos'] ?? [];
    title = json['title'];
    categoryTitle = json['categoryTitle'] is String ? [] : json['categoryTitle'] ?? [];
    subscriptionPlanId = json['subscriptionPlanId'];
    // subscriptionExpiryDate = json['subscriptionExpiryDate'];
    subscriptionPlan = json['subscription_plan'] != null ? SubscriptionPlanModel.fromJson(json['subscription_plan']) : null;
    subscriptionTotalOrders = json['subscriptionTotalOrders'];
    sectionId = json['section_id'];
    isSelfDelivery = json['isSelfDelivery'] ?? false;
    createdAt =
        json['createdAt'] is Timestamp
            ? json['createdAt']
            : json['createdAt'] != null
            ? Timestamp.fromMillisecondsSinceEpoch((json['createdAt']['_seconds'] ?? 0) * 1000)
            : null;
    subscriptionExpiryDate =
        json['subscriptionExpiryDate'] is Timestamp
            ? json['subscriptionExpiryDate']
            : json['subscriptionExpiryDate'] != null
            ? Timestamp.fromMillisecondsSinceEpoch((json['subscriptionExpiryDate']['_seconds'] ?? 0) * 1000)
            : null;
    packagingCharge = json['packagingCharge'] ?? "0";
    isDocumentVerify = json['isDocumentVerify'] is bool ? json['isDocumentVerify'] : null;
    logo = json['logo'] is String && (json['logo'] as String).trim().isNotEmpty ? (json['logo'] as String).trim() : null;
    final position = parsePosition(json);
    latitude = position?.lat;
    longitude = position?.lng;
    RegionService.rememberVendor(id, regionId, zoneId);
  }

  /// False for a store saved without a usable position (report 02#2: three
  /// live stores hold "" for both coordinates). Such a store stays listed but
  /// gets no map pin, no distance and no directions to 0,0.
  bool get hasPosition => latitude != null && longitude != null;

  /// The store's address for display. The stored field is `location` (no
  /// store has an `address` field, report 02#2); a missing one is '' rather
  /// than the word "null", and baked-in "null" pieces are dropped (02#18).
  String get locationText => formatAddressLine([location]);

  /// Whether the raw store document [data] passes the same filters a store
  /// list's Firestore query applies (`section_id`, `zoneId`, `categoryID`
  /// array-contains, `enabledDiveInFuture`). Used for stores read outside the
  /// radius query - see [withUnplacedLast]. A null filter is not applied.
  static bool matchesListFilters(Map<String, dynamic> data, {String? sectionId, String? zoneId, String? categoryId, bool dineInOnly = false}) {
    if (sectionId != null && data['section_id']?.toString() != sectionId) return false;
    if (zoneId != null && data['zoneId']?.toString() != zoneId) return false;
    if (categoryId != null) {
      final Object? categories = data['categoryID'];
      final bool inCategory = categories is Iterable ? categories.any((c) => c?.toString() == categoryId) : categories?.toString() == categoryId;
      if (!inCategory) return false;
    }
    if (dineInOnly && data['enabledDiveInFuture'] != true) return false;
    return true;
  }

  /// [nearby] (the radius query's result, nearest first) followed by every
  /// store of [unplaced] that has no position and is not listed already.
  ///
  /// Report 02#2: three live stores hold "" for both coordinates, so they have
  /// no geohash and the radius query can never return them - they used to go
  /// missing from every store list without a trace. They now stay listed,
  /// last and without a distance. A store whose owner deleted their account
  /// ([ownerDeleted]) is not listed.
  static List<VendorModel> withUnplacedLast(List<VendorModel> nearby, List<VendorModel> unplaced) {
    final Set<String?> listed = {for (final VendorModel v in nearby) v.id};
    return [
      for (final VendorModel v in nearby)
        if (!v.ownerDeleted) v,
      for (final VendorModel v in unplaced)
        if (!v.hasPosition && !v.ownerDeleted && listed.add(v.id)) v,
    ];
  }

  /// The store's position from `latitude` / `longitude` (strings or numbers,
  /// as the panels write them), else `coordinates`, else `g.geopoint`; null
  /// when none of them is a real point. Never throws: `double.parse("")` used
  /// to, which took the whole list (or the order holding the store) with it.
  static ({double lat, double lng})? parsePosition(Map<String, dynamic> json) {
    ({double lat, double lng})? point(Object? lat, Object? lng) {
      final double? a = _coordinate(lat);
      final double? b = _coordinate(lng);
      if (a == null || b == null) return null;
      if (a.abs() > 90 || b.abs() > 180) return null;
      // 0,0 is this data model's "not set" — no store is in the Gulf of Guinea.
      if (a == 0 && b == 0) return null;
      return (lat: a, lng: b);
    }

    final Object? coordinates = json['coordinates'];
    final Object? g = json['g'];
    final Object? geopoint = g is Map ? g['geopoint'] : null;
    return point(json['latitude'], json['longitude']) ??
        (coordinates is GeoPoint ? point(coordinates.latitude, coordinates.longitude) : null) ??
        (geopoint is GeoPoint ? point(geopoint.latitude, geopoint.longitude) : null);
  }

  static double? _coordinate(Object? value) {
    if (value == null) return null;
    final double? parsed = value is num ? value.toDouble() : double.tryParse(value.toString().trim());
    return parsed != null && parsed.isFinite ? parsed : null;
  }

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
    if (regionId != null) data['regionId'] = regionId;
    data['createdAt'] = createdAt;
    data['longitude'] = longitude;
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
    data['coordinates'] = coordinates;
    data['reviewsSum'] = reviewsSum;
    data['photos'] = photos;
    data['title'] = title;
    data['categoryTitle'] = categoryTitle;
    data['latitude'] = latitude;
    data['isSelfDelivery'] = isSelfDelivery ?? false;
    data['packagingCharge'] = packagingCharge;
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
    geopoint = json['geopoint'] is GeoPoint ? json['geopoint'] : null;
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

  /// `per_minute_charge` (client point 103): the region's own, else the global
  /// one (RegionService.deliveryChargeFrom). A store's own charge has none.
  num? perMinuteCharge;

  DeliveryCharge({this.minimumDeliveryChargesWithinKm, this.minimumDeliveryCharges, this.deliveryChargesPerKm, this.vendorCanModify});

  DeliveryCharge.fromJson(Map<String, dynamic> json) {
    minimumDeliveryChargesWithinKm = json['minimum_delivery_charges_within_km'];
    minimumDeliveryCharges = json['minimum_delivery_charges'];
    deliveryChargesPerKm = json['delivery_charges_per_km'];
    vendorCanModify = json['vendor_can_modify'];
    perMinuteCharge = json['per_minute_charge'] is num ? json['per_minute_charge'] as num : num.tryParse((json['per_minute_charge'] ?? '').toString());
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['minimum_delivery_charges_within_km'] = minimumDeliveryChargesWithinKm;
    data['minimum_delivery_charges'] = minimumDeliveryCharges;
    data['delivery_charges_per_km'] = deliveryChargesPerKm;
    data['vendor_can_modify'] = vendorCanModify;
    if (perMinuteCharge != null) data['per_minute_charge'] = perMinuteCharge;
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
