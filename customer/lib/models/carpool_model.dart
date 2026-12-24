import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

// Spideli Carpool for people (client point OF3 a, "exactly like your PoolMate
// app"): the data of APP-SPEC-CARPOOL-PEOPLE.md (phase 1: the section's ride
// settings, the customer's carpool profile, cars, rides, reviews, documents)
// and APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY.md (phase 2: the bookings
// the website's server writes at payment, the free cancellation). Where the
// two differ, phase 2 wins: the app never writes a ride's bookedSeats.
// APP-SPEC-CARPOOL-PARCELS-3.md (phase 3): parcels on travellers' rides
// (`kind: "parcel"` bookings with their delivery code), as changed by
// APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5.md (phase 5): the admin's parcel item
// types, a ride's `parcelOffers` (one line per type; the app never writes
// `parcelBooked`, `bookedKg` nor phase 3's `parcelSpace`), quantities in a
// type's unit, senders' shipping requests and travellers' offers.
//
// Every field is named as the specs name it. Not in the specs (phase 1,
// question 4): `users.gender` ("male" / "female", for women-only rides: no
// app had a gender field) and `users.carpoolReviewLast` (the review a rating
// update belongs to, so the rules can match the two).
//
// The app never writes a booking (the server creates it at payment), a
// booking's money (paymentStatus, total, commission ...) nor a ride's
// bookedSeats (spec 2, 4): it only changes statuses (lib/utils/carpool_rules.dart).
//
// Unit tested in test/carpool_rules_test.dart.

abstract final class CpCollections {
  static const String rides = 'carpool_rides';
  static const String bookings = 'carpool_bookings';
  static const String vehicles = 'carpool_vehicles';
  static const String reviews = 'carpool_reviews';
  static const String sections = 'sections';

  /// `{bookingId}` -> the parcel's delivery code (server only; the sender
  /// alone reads it, phase 3 2.4).
  static const String parcelCodes = 'carpool_parcel_codes';

  /// The admin's parcel item types (phase 5 2.1; read only).
  static const String itemTypes = 'carpool_item_types';

  /// Senders' shipping requests (phase 5 2.5).
  static const String parcelRequests = 'carpool_parcel_requests';

  /// Travellers' offers on shipping requests (phase 5 2.6).
  static const String parcelOffers = 'carpool_parcel_offers';
}

/// The Carpool section's `serviceTypeFlag`, and its wallet lines'
/// `serviceType` (spec 2.5).
const String carpoolFlag = 'carpool-service';

/// Whether a section's flag [flag] is the Carpool one.
bool isCarpoolFlag(String? flag) => (flag ?? '').trim().toLowerCase() == carpoolFlag;

/// `documents.type` of the documents a carpool user sends (Document
/// Management, "Carpool users"; spec 1, 2.3).
const String carpoolDocumentType = 'carpool';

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
/// `completed` (the server, with the ride); a parcel's `delivered` (the
/// server: the right code, or the admin; phase 3 2.3).
abstract final class CpBookingStatus {
  static const String requested = 'requested';
  static const String accepted = 'accepted';
  static const String refused = 'refused';
  static const String cancelled = 'cancelled';
  static const String completed = 'completed';
  static const String delivered = 'delivered';

  /// A booking that still holds its seats.
  static const Set<String> open = {requested, accepted};
}

/// What a booking is for (phase 3 2.3): seats (no `kind`) or a parcel.
abstract final class CpBookingKind {
  static const String seat = 'seat';
  static const String parcel = 'parcel';
}

/// A parcel's delivery code: 6 digits (phase 3 D14).
const int cpDeliveryCodeLength = 6;

/// Wrong codes that lock a parcel for the admin (phase 3 D14).
const int cpDeliveryCodeTries = 5;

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

/// A place of a ride (`{name, address, latitude, longitude}`, phase 1 2.5):
/// its start (`from`), a stop-over, its end (`to`); or a booking's pick-up /
/// drop-off (`{name, latitude, longitude}`, phase 2 2.3).
class CpPoint {
  final String name;
  final String address;
  final double? latitude;
  final double? longitude;

  /// The country the place lies in (ISO code) when it is known: Google's
  /// place details or the map's address gave it, or its position was
  /// geocoded (`CarpoolService.withCountry`); '' when not. A new ride's
  /// region is one of its start's country (client point 68). Never read
  /// from nor written to Firestore: a ride's points are `{name, address,
  /// latitude, longitude}`.
  final String countryCode;

  const CpPoint({this.name = '', this.address = '', this.latitude, this.longitude, this.countryCode = ''});

  factory CpPoint.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return CpPoint(name: _text(m['name']), address: _text(m['address']), latitude: cpNum(m['latitude'])?.toDouble(), longitude: cpNum(m['longitude'])?.toDouble());
  }

  /// It has a position (never 0, 0).
  bool get located => latitude != null && longitude != null && !(latitude == 0 && longitude == 0);

  /// The same place, in the country [iso].
  CpPoint withCountry(String iso) => CpPoint(name: name, address: address, latitude: latitude, longitude: longitude, countryCode: iso.trim().toUpperCase());

  Map<String, dynamic> toJson() => {'name': name.trim(), 'address': address.trim(), 'latitude': latitude, 'longitude': longitude};
}

/// One part of a ride's route (`legs[k]`): from point k to point k + 1, its
/// length and the price of one seat on it.
class CpLeg {
  final CpPoint from;
  final CpPoint to;
  final num? distanceKm;
  final num price;

  const CpLeg({this.from = const CpPoint(), this.to = const CpPoint(), this.distanceKm, this.price = 0});

  factory CpLeg.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return CpLeg(from: CpPoint.fromJson(m['from']), to: CpPoint.fromJson(m['to']), distanceKm: cpNum(m['distanceKm']), price: cpNum(m['price']) ?? 0);
  }

  Map<String, dynamic> toJson() => {'from': from.toJson(), 'to': to.toJson(), 'distanceKm': distanceKm, 'price': price};
}

/// The copy of the driver's car a ride carries for the lists (`vehicle`,
/// spec 2.5). The plate is shown to a passenger only once the driver
/// accepted their booking (phase 2, 3.4).
class CpRideVehicle {
  final String makeName;
  final String modelName;
  final String plateNumber;
  final String color;
  final int seats;

  const CpRideVehicle({this.makeName = '', this.modelName = '', this.plateNumber = '', this.color = '', this.seats = 0});

  factory CpRideVehicle.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return CpRideVehicle(makeName: _text(m['makeName']), modelName: _text(m['modelName']), plateNumber: _text(m['plateNumber']), color: _text(m['color']), seats: cpNum(m['seats'])?.round() ?? 0);
  }

  /// "Toyota Corolla · Grey", never the plate.
  String get label => cpCarLabel(makeName, modelName, color);

  Map<String, dynamic> toJson() => {'makeName': makeName, 'modelName': modelName, 'plateNumber': plateNumber, 'color': color, 'seats': seats};
}

/// "Toyota Corolla · Grey".
String cpCarLabel(String make, String model, String color) {
  final String name = [make.trim(), model.trim()].where((x) => x.isNotEmpty).join(' ');
  return [name, color.trim()].where((x) => x.isNotEmpty).join(' · ');
}

/// How an item type counts and prices a parcel (phase 5 2.1): per kg, per
/// item, or per bag of a given size.
abstract final class CpUnit {
  static const String kg = 'kg';
  static const String item = 'item';
  static const String bag = 'bag';
  static const Set<String> all = {kg, item, bag};
}

/// `carpool_item_types/{cpit_...}`: one of the admin's parcel item types
/// (phase 5 2.1, D22, D23; read only). Only published types are offered.
class CpItemType {
  /// The heaviest parcel of a per-kg type whose maximum is missing.
  static const num defaultMaxWeightKg = 20;

  /// The icon of a type without a known one.
  static const String defaultIcon = 'fa-cube';

  final String id;
  final String title;

  /// A Font Awesome 4 name (phase 5 2.8, e.g. "fa-mobile").
  final String icon;

  /// [CpUnit.kg], [CpUnit.item] or [CpUnit.bag] (an unknown unit: per item).
  final String unit;

  /// One bag's kg (1 to 100) for a per-bag type; null otherwise.
  final num? bagKg;

  /// The heaviest parcel of a per-kg type (missing: 20); null otherwise.
  final num? maxWeightKg;
  final bool publish;
  final int order;

  /// `{regionId: (min, max)}` per unit in the region's currency; a missing
  /// region or bound: no limit.
  final Map<String, ({num? min, num? max})> priceLimits;

  const CpItemType({
    required this.id,
    this.title = '',
    this.icon = defaultIcon,
    this.unit = CpUnit.item,
    this.bagKg,
    this.maxWeightKg,
    this.publish = false,
    this.order = 0,
    this.priceLimits = const {},
  });

  factory CpItemType.fromJson(Map<String, dynamic> json, {String? id}) {
    final String raw = _text(json['unit']).toLowerCase();
    final String unit = CpUnit.all.contains(raw) ? raw : CpUnit.item;
    final num? bag = cpNum(json['bagKg']);
    final num? weight = cpNum(json['maxWeightKg']);
    num? bound(Object? v) {
      final num? n = cpNum(v);
      return n == null || n < 0 ? null : n;
    }

    return CpItemType(
      id: id ?? _text(json['id']),
      title: _text(json['title']),
      icon: _text(json['icon']).isEmpty ? defaultIcon : _text(json['icon']),
      unit: unit,
      bagKg: unit == CpUnit.bag && bag != null && bag >= 1 && bag <= 100 ? bag : null,
      maxWeightKg: unit == CpUnit.kg ? (weight == null || weight <= 0 ? defaultMaxWeightKg : weight) : null,
      publish: json['publish'] == true,
      order: cpNum(json['order'])?.round() ?? 0,
      priceLimits: {
        for (final MapEntry<String, dynamic> e in _map(json['priceLimits']).entries)
          if (e.value is Map) e.key: (min: bound((e.value as Map)['min']), max: bound((e.value as Map)['max'])),
      },
    );
  }

  /// How a quantity is counted: a bag without a size counts per item.
  String get countUnit => unit == CpUnit.bag && bagKg == null ? CpUnit.item : unit;

  /// A per-kg type (a quantity to 0.1 kg, at most [maxWeightKg] a parcel).
  bool get perKg => unit == CpUnit.kg;

  /// The price per unit allowed in [regionId] (no limit: nulls).
  ({num? min, num? max}) limitsFor(String regionId) => priceLimits[regionId] ?? (min: null, max: null);
}

/// One line of a ride's `parcelOffers` (phase 5 2.3): an item type
/// ([categoryId]), its [price] per unit and the room offered in that unit
/// ([quantity]).
class CpParcelLine {
  final String categoryId;
  final num price;
  final num quantity;

  const CpParcelLine({required this.categoryId, required this.price, required this.quantity});

  /// Null when not valid (no type, a negative price, no room).
  static CpParcelLine? fromJson(Object? value) {
    if (value is! Map) return null;
    final String id = _text(value['categoryId']);
    final num? price = cpNum(value['price']);
    final num? quantity = cpNum(value['quantity']);
    if (id.isEmpty || price == null || price < 0 || quantity == null || quantity <= 0) return null;
    return CpParcelLine(categoryId: id, price: price, quantity: quantity);
  }

  Map<String, dynamic> toJson() => {'categoryId': categoryId, 'price': price, 'quantity': quantity};
}

/// `carpool_rides/{cpr_...}` (spec 2.5).
class CpRide {
  final String id;
  final String driverId;
  final String sectionId;
  final String regionId;
  final String currency;
  final CpPoint from;
  final List<CpPoint> stopOvers;
  final CpPoint to;

  /// One per part of the route: from → stop 1 → … → to.
  final List<CpLeg> legs;

  /// One seat for the whole ride (the legs' sum).
  final num pricePerSeat;
  final num? distanceKm;
  final num? durationMin;
  final DateTime? departureAt;

  /// The seats the driver offers.
  final int totalSeats;

  /// The seats paid for (server only, phase 2 2.4).
  final int bookedSeats;
  final bool womenOnly;

  /// Poolmate's "at most 2 in the back", set by rides published on
  /// spideli.com (phase 6 2.3).
  final bool maxTwoInBack;

  /// Bags per passenger.
  final int luggage;
  final String notes;
  final String vehicleId;
  final CpRideVehicle vehicle;

  /// The parcel item types the traveller carries, one line each (phase 5
  /// 2.3); empty: no parcels.
  final List<CpParcelLine> parcelOffers;

  /// `{categoryId: quantity booked}` (server only, phase 5 2.3).
  final Map<String, num> parcelBooked;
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
    this.legs = const [],
    this.pricePerSeat = 0,
    this.distanceKm,
    this.durationMin,
    this.departureAt,
    this.totalSeats = 0,
    this.bookedSeats = 0,
    this.womenOnly = false,
    this.maxTwoInBack = false,
    this.luggage = 0,
    this.notes = '',
    this.vehicleId = '',
    this.vehicle = const CpRideVehicle(),
    this.parcelOffers = const [],
    this.parcelBooked = const {},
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
    legs: [for (final Object? l in _list(json['legs'])) CpLeg.fromJson(l)],
    pricePerSeat: cpNum(json['pricePerSeat']) ?? 0,
    distanceKm: cpNum(json['distanceKm']),
    durationMin: cpNum(json['durationMin']),
    departureAt: cpDate(json['departureAt']),
    totalSeats: cpNum(json['totalSeats'])?.round() ?? 0,
    bookedSeats: cpNum(json['bookedSeats'])?.round() ?? 0,
    womenOnly: json['womenOnly'] == true,
    maxTwoInBack: json['maxTwoInBack'] == true,
    luggage: max(0, cpNum(json['luggage'])?.round() ?? 0),
    notes: _text(json['notes']),
    vehicleId: _text(json['vehicleId']),
    vehicle: CpRideVehicle.fromJson(json['vehicle']),
    parcelOffers: [
      for (final Object? l in _list(json['parcelOffers']))
        if (CpParcelLine.fromJson(l) != null) CpParcelLine.fromJson(l)!,
    ],
    parcelBooked: {
      for (final MapEntry<String, dynamic> e in _map(json['parcelBooked']).entries)
        if (cpNum(e.value) != null) e.key: max(0, cpNum(e.value)!),
    },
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
  /// (`stopOvers[k]` = k + 1), last = `to` (phase 2 2.3).
  List<CpPoint> get points => [from, ...stopOvers, to];

  /// `legs[k].price`.
  List<num> get legPrices => [for (final CpLeg l in legs) l.price];

  /// The seats still free.
  int get seatsLeft => max(0, totalSeats - bookedSeats);

  /// The line of [categoryId] in [parcelOffers], null when not offered.
  CpParcelLine? lineOf(String categoryId) {
    for (final CpParcelLine l in parcelOffers) {
      if (l.categoryId == categoryId) return l;
    }
    return null;
  }

  /// What is left of [categoryId]'s room: offered minus booked (0 when not
  /// offered).
  num leftOf(String categoryId) {
    final CpParcelLine? l = lineOf(categoryId);
    return l == null ? 0 : max(0, l.quantity - (parcelBooked[categoryId] ?? 0));
  }

  bool get isPublished => status == CpRideStatus.published;
}

/// `carpool_bookings/{cpb_...}`, written by the server at payment (phase 2
/// 2.3).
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

  // A parcel (phase 3 2.3, phase 5 2.4): `seats` is null, the passenger is
  // the sender and the driver the traveller.
  final String kind;

  /// The item type (its title kept even if the type is deleted later).
  final String categoryId;
  final String categoryTitle;

  /// The item type's unit, its bag size and the quantity in that unit.
  final String unit;
  final num? bagKg;
  final num quantity;
  final num unitPrice;

  /// kg types: the quantity; bags: quantity × bagKg; items: null.
  final num? weightKg;

  /// The shipping request and the offer a parcel came from (phase 5 2.4):
  /// such a parcel starts `accepted` and has no pick-up / drop-off index.
  final String requestId;
  final String offerId;
  final String contents;
  final String receiverName;
  final String receiverPhone;

  /// The 6 digits the traveller typed; the server clears it once checked.
  final String deliveryCodeEntered;
  final int deliveryCodeAttempts;
  final bool deliveryCodeLocked;
  final DateTime? lastCodeRejectedAt;
  final DateTime? deliveredAt;

  /// `code` or `admin`.
  final String deliveredBy;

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
    this.kind = CpBookingKind.seat,
    this.categoryId = '',
    this.categoryTitle = '',
    this.unit = CpUnit.item,
    this.bagKg,
    this.quantity = 0,
    this.unitPrice = 0,
    this.weightKg,
    this.requestId = '',
    this.offerId = '',
    this.contents = '',
    this.receiverName = '',
    this.receiverPhone = '',
    this.deliveryCodeEntered = '',
    this.deliveryCodeAttempts = 0,
    this.deliveryCodeLocked = false,
    this.lastCodeRejectedAt,
    this.deliveredAt,
    this.deliveredBy = '',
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
    kind: _text(json['kind']).toLowerCase() == CpBookingKind.parcel ? CpBookingKind.parcel : CpBookingKind.seat,
    categoryId: _text(json['categoryId']),
    categoryTitle: _text(json['categoryTitle']),
    // A phase 3 parcel had only weightKg / pricePerKg: read as per kg.
    unit: CpUnit.all.contains(_text(json['unit']).toLowerCase()) ? _text(json['unit']).toLowerCase() : (cpNum(json['weightKg']) != null && cpNum(json['quantity']) == null ? CpUnit.kg : CpUnit.item),
    bagKg: cpNum(json['bagKg']),
    quantity: max(0, cpNum(json['quantity']) ?? cpNum(json['weightKg']) ?? 0),
    unitPrice: max(0, cpNum(json['unitPrice']) ?? cpNum(json['pricePerKg']) ?? 0),
    weightKg: cpNum(json['weightKg']),
    requestId: _text(json['requestId']),
    offerId: _text(json['offerId']),
    contents: _text(json['contents']),
    receiverName: _text(_map(json['receiver'])['name']),
    receiverPhone: _text(_map(json['receiver'])['phone']),
    deliveryCodeEntered: _text(json['deliveryCodeEntered']),
    deliveryCodeAttempts: max(0, cpNum(json['deliveryCodeAttempts'])?.round() ?? 0),
    deliveryCodeLocked: json['deliveryCodeLocked'] == true,
    lastCodeRejectedAt: cpDate(json['lastCodeRejectedAt']),
    deliveredAt: cpDate(json['deliveredAt']),
    deliveredBy: _text(json['deliveredBy']),
  );

  /// It still holds its seats (`requested` / `accepted`).
  bool get isOpen => CpBookingStatus.open.contains(status);

  /// A parcel, not seats (phase 3).
  bool get isParcel => kind == CpBookingKind.parcel;

  /// A parcel from a sender's request, paid by accepting the traveller's
  /// offer (phase 5 2.4): no accept step, no index on the ride.
  bool get fromOffer => isParcel && (offerId.isNotEmpty || requestId.isNotEmpty);

  /// How the quantity is counted (a bag without a size: per item).
  String get countUnit => unit == CpUnit.bag && bagKg == null ? CpUnit.item : unit;
}

/// The Carpool section's ride settings (`sections/{id}.carpoolSettings`,
/// Poolmate's; phase 1 2.2, phase 2 2.1). Missing or out of the admin's
/// limits: the defaults / the nearest limit.
class CpSettings {
  static const int defaultSearchRadiusKm = 10;
  static const int defaultPriceVariationPercent = 30;
  static const int defaultHoursBetweenRides = 2;
  static const int defaultFreeCancelHours = 24;
  static const int maxFreeCancelHours = 720;

  /// How far from the searched start / end a ride's start / end (or a
  /// stop-over) may be.
  final int searchRadiusKm;

  /// A seat's price may differ from the suggested price by this % at most.
  final int priceVariationPercent;

  /// The fewest hours between two departures of one customer.
  final int hoursBetweenRides;

  /// Publishing needs `users.carpoolDocumentVerify == true`.
  final bool publishNeedsVerification;

  /// Booking needs `users.carpoolDocumentVerify == true`.
  final bool bookingNeedsVerification;

  /// A passenger who cancels at least this many hours before departure is
  /// refunded in full; later, not.
  final int freeCancelHours;

  /// Parcels on rides (phase 3 2.1, phase 5 2.2).
  final CpParcelSettings parcel;

  /// The section's regions (`sections.regionIds`): a shipping request is
  /// posted in one of them (phase 5 3.4.2), and a ride's start is served
  /// through one of them (F68 3, `CpRules.servedRegion`).
  final List<String> regionIds;

  /// The section is active (`sections.isActive`): F68 3 serves a carpool
  /// place only through an active section. Only an explicit false turns it
  /// off (a section not read keeps the defaults).
  final bool active;

  const CpSettings({
    this.searchRadiusKm = defaultSearchRadiusKm,
    this.priceVariationPercent = defaultPriceVariationPercent,
    this.hoursBetweenRides = defaultHoursBetweenRides,
    this.publishNeedsVerification = true,
    this.bookingNeedsVerification = false,
    this.freeCancelHours = defaultFreeCancelHours,
    this.parcel = const CpParcelSettings(),
    this.regionIds = const [],
    this.active = true,
  });

  factory CpSettings.fromSection(Map<String, dynamic>? section) {
    final Map<String, dynamic> s = _map(section?['carpoolSettings']);
    int whole(String key, int fallback, int low, int high) {
      final num? v = cpNum(s[key]);
      return v == null ? fallback : v.round().clamp(low, high);
    }

    bool yes(String key, bool fallback) => s[key] is bool ? s[key] as bool : fallback;
    return CpSettings(
      searchRadiusKm: whole('searchRadiusKm', defaultSearchRadiusKm, 1, 200),
      priceVariationPercent: whole('priceVariationPercent', defaultPriceVariationPercent, 0, 100),
      hoursBetweenRides: whole('hoursBetweenRides', defaultHoursBetweenRides, 0, 72),
      publishNeedsVerification: yes('publishNeedsVerification', true),
      bookingNeedsVerification: yes('bookingNeedsVerification', false),
      freeCancelHours: whole('freeCancelHours', defaultFreeCancelHours, 0, maxFreeCancelHours),
      parcel: CpParcelSettings.fromJson(s['parcel']),
      regionIds: [
        for (final Object? id in _list(section?['regionIds']))
          if (_text(id).isNotEmpty) _text(id),
      ],
      active: _text(section?['isActive']).toLowerCase() != 'false',
    );
  }
}

/// Parcels on rides in a Carpool section (`carpoolSettings.parcel`, phase 5
/// 2.2): allowed or not, and the parcel commission (the server applies it).
/// Phase 3's categories, price per kg and maximum weight, still on old
/// sections, are ignored: they are on each item type now.
class CpParcelSettings {
  /// Parcels are allowed in the section.
  final bool enabled;

  /// `percentage` or `fixed` (per parcel), and its value.
  final String commissionType;
  final num commission;

  const CpParcelSettings({this.enabled = false, this.commissionType = 'percentage', this.commission = 10});

  factory CpParcelSettings.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    final num? c = cpNum(m['commission']);
    return CpParcelSettings(enabled: m['enabled'] == true, commissionType: _text(m['commissionType']).toLowerCase() == 'fixed' ? 'fixed' : 'percentage', commission: c == null || c < 0 ? 10 : c);
  }
}

/// A shipping request's status (phase 5 2.5): `open`, then `accepted` (the
/// server, once an offer is paid) or `cancelled` (the sender or the admin).
/// Expired is not stored: an open request whose `dateTo` passed.
abstract final class CpRequestStatus {
  static const String open = 'open';
  static const String accepted = 'accepted';
  static const String cancelled = 'cancelled';

  /// Shown, not stored.
  static const String expired = 'expired';
}

/// `carpool_parcel_requests/{cpr_...}`: what a sender needs to send (phase 5
/// 2.5, D24). Posted by the sender in their own region; offers come from
/// travellers; the server accepts the offer the sender pays.
class CpParcelRequest {
  final String id;
  final String senderId;
  final String sectionId;
  final String regionId;
  final String currency;
  final CpPoint from;
  final CpPoint to;
  final DateTime? dateFrom;

  /// The last day of the window, at 23:59:59 local time.
  final DateTime? dateTo;
  final String categoryId;
  final String categoryTitle;
  final String categoryIcon;
  final String unit;
  final num? bagKg;
  final num quantity;
  final String contents;
  final String receiverName;
  final String receiverPhone;
  final num? budget;
  final String status;
  final String acceptedOfferId;
  final String bookingId;
  final String cancelledBy;
  final String cancelReason;
  final DateTime? cancelledAt;
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CpParcelRequest({
    required this.id,
    this.senderId = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.from = const CpPoint(),
    this.to = const CpPoint(),
    this.dateFrom,
    this.dateTo,
    this.categoryId = '',
    this.categoryTitle = '',
    this.categoryIcon = CpItemType.defaultIcon,
    this.unit = CpUnit.item,
    this.bagKg,
    this.quantity = 0,
    this.contents = '',
    this.receiverName = '',
    this.receiverPhone = '',
    this.budget,
    this.status = '',
    this.acceptedOfferId = '',
    this.bookingId = '',
    this.cancelledBy = '',
    this.cancelReason = '',
    this.cancelledAt,
    this.source = '',
    this.createdAt,
    this.updatedAt,
  });

  factory CpParcelRequest.fromJson(Map<String, dynamic> json, {String? id}) {
    final num? budget = cpNum(json['budget']);
    return CpParcelRequest(
      id: id ?? _text(json['id']),
      senderId: _text(json['senderId']),
      sectionId: _text(json['sectionId']),
      regionId: _text(json['regionId']),
      currency: _text(json['currency']).toUpperCase(),
      from: CpPoint.fromJson(json['from']),
      to: CpPoint.fromJson(json['to']),
      dateFrom: cpDate(json['dateFrom']),
      dateTo: cpDate(json['dateTo']),
      categoryId: _text(json['categoryId']),
      categoryTitle: _text(json['categoryTitle']),
      categoryIcon: _text(json['categoryIcon']).isEmpty ? CpItemType.defaultIcon : _text(json['categoryIcon']),
      unit: CpUnit.all.contains(_text(json['unit']).toLowerCase()) ? _text(json['unit']).toLowerCase() : CpUnit.item,
      bagKg: cpNum(json['bagKg']),
      quantity: max(0, cpNum(json['quantity']) ?? 0),
      contents: _text(json['contents']),
      receiverName: _text(_map(json['receiver'])['name']),
      receiverPhone: _text(_map(json['receiver'])['phone']),
      budget: budget == null || budget <= 0 ? null : budget,
      status: _text(json['status']).toLowerCase(),
      acceptedOfferId: _text(json['acceptedOfferId']),
      bookingId: _text(json['bookingId']),
      cancelledBy: _text(json['cancelledBy']),
      cancelReason: _text(json['cancelReason']),
      cancelledAt: cpDate(json['cancelledAt']),
      source: _text(json['source']),
      createdAt: cpDate(json['createdAt']),
      updatedAt: cpDate(json['updatedAt']),
    );
  }

  /// How the quantity is counted (a bag without a size: per item).
  String get countUnit => unit == CpUnit.bag && bagKg == null ? CpUnit.item : unit;

  /// Open but past its window: shown as expired, gets no offers.
  bool expiredAt(DateTime now) => status == CpRequestStatus.open && dateTo != null && now.isAfter(dateTo!);

  /// Open and not expired: travellers may make offers.
  bool openAt(DateTime now) => status == CpRequestStatus.open && !expiredAt(now);

  /// What the sender sees: open, accepted, cancelled, or expired.
  String stateAt(DateTime now) => expiredAt(now) ? CpRequestStatus.expired : status;
}

/// An offer's status (phase 5 2.6): `pending`, then `accepted` (the server,
/// paid), `declined` (the server: another offer was paid) or `withdrawn`
/// (the traveller).
abstract final class CpOfferStatus {
  static const String pending = 'pending';
  static const String accepted = 'accepted';
  static const String declined = 'declined';
  static const String withdrawn = 'withdrawn';
}

/// `carpool_parcel_offers/{cpo_...}`: a traveller's offer on a shipping
/// request, tied to one of their published rides (phase 5 2.6).
class CpParcelOffer {
  final String id;
  final String requestId;
  final String travellerId;
  final String rideId;

  /// For the request's whole quantity, in its currency.
  final num price;
  final String currency;
  final String note;
  final String status;
  final String bookingId;
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CpParcelOffer({
    required this.id,
    this.requestId = '',
    this.travellerId = '',
    this.rideId = '',
    this.price = 0,
    this.currency = '',
    this.note = '',
    this.status = '',
    this.bookingId = '',
    this.source = '',
    this.createdAt,
    this.updatedAt,
  });

  factory CpParcelOffer.fromJson(Map<String, dynamic> json, {String? id}) => CpParcelOffer(
    id: id ?? _text(json['id']),
    requestId: _text(json['requestId']),
    travellerId: _text(json['travellerId']),
    rideId: _text(json['rideId']),
    price: max(0, cpNum(json['price']) ?? 0),
    currency: _text(json['currency']).toUpperCase(),
    note: _text(json['note']),
    status: _text(json['status']).toLowerCase(),
    bookingId: _text(json['bookingId']),
    source: _text(json['source']),
    createdAt: cpDate(json['createdAt']),
    updatedAt: cpDate(json['updatedAt']),
  );

  bool get isPending => status == CpOfferStatus.pending;
}

/// `carpool_vehicles/{cpv_...}`: one of the customer's cars (spec 2.4). No
/// approval of the car itself; its papers are carpool documents.
class CpVehicle {
  final String id;
  final String userId;
  final String regionId;
  final String vehicleTypeId;
  final String makeId;
  final String makeName;
  final String modelId;
  final String modelName;
  final String plateNumber;
  final String color;
  final int? year;

  /// The seats of the car, the driver's included.
  final int seats;
  final List<String> photos;

  /// `"website"` for a car added on spideli.com (phase 6 2.2), `"app"` for
  /// one saved here; kept as stored when the car is edited.
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CpVehicle({
    required this.id,
    this.userId = '',
    this.regionId = '',
    this.vehicleTypeId = '',
    this.makeId = '',
    this.makeName = '',
    this.modelId = '',
    this.modelName = '',
    this.plateNumber = '',
    this.color = '',
    this.year,
    this.seats = 0,
    this.photos = const [],
    this.source = '',
    this.createdAt,
    this.updatedAt,
  });

  factory CpVehicle.fromJson(Map<String, dynamic> json, {String? id}) => CpVehicle(
    id: (id ?? _text(json['id'])),
    userId: _text(json['userId']),
    regionId: _text(json['regionId']),
    vehicleTypeId: _text(json['vehicleTypeId']),
    makeId: _text(json['makeId']),
    makeName: _text(json['makeName']),
    modelId: _text(json['modelId']),
    modelName: _text(json['modelName']),
    plateNumber: _text(json['plateNumber']),
    color: _text(json['color']),
    year: cpNum(json['year'])?.round(),
    seats: cpNum(json['seats'])?.round() ?? 0,
    photos: [
      for (final Object? p in _list(json['photos']))
        if (_text(p).startsWith('https://') || _text(p).startsWith('http://')) _text(p),
    ],
    source: _text(json['source']),
    createdAt: cpDate(json['createdAt']),
    updatedAt: cpDate(json['updatedAt']),
  );

  CpVehicle copyWith({String? vehicleTypeId, String? plateNumber, String? color, int? seats, List<String>? photos}) => CpVehicle(
    id: id,
    userId: userId,
    regionId: regionId,
    vehicleTypeId: vehicleTypeId ?? this.vehicleTypeId,
    makeId: makeId,
    makeName: makeName,
    modelId: modelId,
    modelName: modelName,
    plateNumber: plateNumber ?? this.plateNumber,
    color: color ?? this.color,
    year: year,
    seats: seats ?? this.seats,
    photos: photos ?? this.photos,
    source: source,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  /// "Toyota Corolla · Grey", never the plate.
  String get label => cpCarLabel(makeName, modelName, color);

  /// The most seats a ride in this car offers: the car's seats but the
  /// driver's (spec 2.5).
  int get offerableSeats => max(0, seats - 1);

  /// The copy a ride carries (`vehicle`, spec 2.5).
  CpRideVehicle get rideCopy => CpRideVehicle(makeName: makeName, modelName: modelName, plateNumber: plateNumber, color: color, seats: seats);
}

/// A vehicle type of Carpool's own catalogue (`carpool_vehicle_types`,
/// phase 6 2.1; replaces the shared `vehicle_type`): its price per km is the
/// suggested price of a seat per km (Poolmate's perKmCharges). None on live
/// until the admin adds them: a car then has no type and no suggested price.
class CpVehicleType {
  final String id;
  final String name;
  final num pricePerKm;
  final num order;

  const CpVehicleType({required this.id, this.name = '', this.pricePerKm = 0, this.order = 0});

  factory CpVehicleType.fromJson(Map<String, dynamic> json, {String? id}) => CpVehicleType(
    id: (id ?? _text(json['id'])),
    name: _text(json['name']),
    pricePerKm: max(0, cpNum(json['pricePerKm']) ?? 0),
    order: cpNum(json['order']) ?? 0,
  );
}

/// A brand or a model of Carpool's own catalogue (`carpool_vehicle_brands`,
/// `carpool_vehicle_models`; phase 6 2.1, replaces `car_make` / `car_model`).
class CpCatalogItem {
  final String id;
  final String name;

  const CpCatalogItem({required this.id, required this.name});
}

/// Poolmate's travel preferences, stored as codes (spec 2.3); the screens
/// show Poolmate's sentences in the user's language.
abstract final class CpPreferences {
  static const String chattiness = 'chattiness';
  static const String music = 'music';
  static const String pets = 'pets';
  static const String smoking = 'smoking';

  static const Map<String, List<String>> codes = {
    chattiness: ['love', 'comfortable', 'quiet'],
    music: ['playlist', 'mood', 'silence'],
    pets: ['welcome', 'conditional', 'no'],
    smoking: ['fine', 'breaks_ok', 'no'],
  };

  /// The known codes of `carpoolPreferences` [value]; anything else is left
  /// out.
  static Map<String, String> fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    return {
      for (final MapEntry<String, List<String>> e in codes.entries)
        if (e.value.contains(_text(m[e.key]))) e.key: _text(m[e.key]),
    };
  }
}

/// `users.gender`, for women-only rides (not in the spec; phase 1 question 4).
abstract final class CpGender {
  static const String male = 'male';
  static const String female = 'female';

  static String of(Object? value) {
    final String g = _text(value).toLowerCase();
    return g == male || g == female ? g : '';
  }
}

/// A user as Carpool shows them (spec 2.3): first name, photo, bio, travel
/// preferences, rating, gender and whether the admin approved their carpool
/// documents (`carpoolDocumentVerify`: true approved, false pending, missing
/// never sent).
class CpProfile {
  final String uid;
  final String firstName;
  final String photo;
  final String bio;
  final Map<String, String> preferences;
  final num reviewSum;
  final int reviewCount;
  final String gender;
  final bool? documentVerify;

  const CpProfile({this.uid = '', this.firstName = '', this.photo = '', this.bio = '', this.preferences = const {}, this.reviewSum = 0, this.reviewCount = 0, this.gender = '', this.documentVerify});

  factory CpProfile.fromJson(Map<String, dynamic>? json, {String uid = ''}) {
    final Map<String, dynamic> d = json ?? const {};
    final Object? verify = d['carpoolDocumentVerify'];
    return CpProfile(
      uid: uid,
      firstName: _text(d['firstName']),
      photo: _text(d['profilePictureURL']),
      bio: _text(d['carpoolBio']),
      preferences: CpPreferences.fromJson(d['carpoolPreferences']),
      reviewSum: max(0, cpNum(d['carpoolReviewSum']) ?? 0),
      reviewCount: max(0, cpNum(d['carpoolReviewCount'])?.round() ?? 0),
      gender: CpGender.of(d['gender']),
      documentVerify: verify is bool ? verify : null,
    );
  }

  /// The average rating (1 to 5), null without reviews.
  double? get rating => reviewCount <= 0 ? null : (reviewSum / reviewCount).clamp(0, 5).toDouble();

  bool get approved => documentVerify == true;
}

/// `carpool_reviews/{bookingId}_{fromId}` (spec 2.7): one per booking and
/// person, after a completed ride. The admin may set `removed: true` on an
/// abusive one: it is never shown.
class CpReview {
  final String id;
  final String rideId;
  final String bookingId;
  final String fromId;
  final String toId;
  final int rating;
  final String comment;
  final String regionId;
  final DateTime? createdAt;
  final bool removed;

  const CpReview({
    required this.id,
    this.rideId = '',
    this.bookingId = '',
    this.fromId = '',
    this.toId = '',
    this.rating = 0,
    this.comment = '',
    this.regionId = '',
    this.createdAt,
    this.removed = false,
  });

  factory CpReview.fromJson(Map<String, dynamic> json, {String? id}) => CpReview(
    id: (id ?? _text(json['id'])),
    rideId: _text(json['rideId']),
    bookingId: _text(json['bookingId']),
    fromId: _text(json['fromId']),
    toId: _text(json['toId']),
    rating: (cpNum(json['rating'])?.round() ?? 0).clamp(0, 5),
    comment: _text(json['comment']),
    regionId: _text(json['regionId']),
    createdAt: cpDate(json['createdAt']),
    removed: json['removed'] == true,
  );
}

/// A document Spideli asks carpool users for (`documents`, `type ==
/// "carpool"`, `enable == true`).
class CpDocType {
  final String id;
  final String title;
  final bool frontSide;
  final bool backSide;

  const CpDocType({required this.id, this.title = '', this.frontSide = true, this.backSide = false});

  factory CpDocType.fromJson(Map<String, dynamic> json, {String? id}) =>
      CpDocType(id: (id ?? _text(json['id'])), title: _text(json['title']), frontSide: json['frontSide'] != false, backSide: json['backSide'] == true);
}

/// The user's upload of one document (`documents_verify/{uid}.documents[k]`,
/// as the driver documents): `uploaded` (waiting), `approved`, `rejected`
/// (with the admin's reason).
class CpDocUpload {
  final String documentId;
  final String frontImage;
  final String backImage;
  final String status;
  final String rejectReason;

  const CpDocUpload({required this.documentId, this.frontImage = '', this.backImage = '', this.status = '', this.rejectReason = ''});

  factory CpDocUpload.fromJson(Object? value) {
    final Map<String, dynamic> m = _map(value);
    String reason = '';
    for (final String key in const ['rejectReason', 'rejectionReason', 'reason']) {
      if (_text(m[key]).isNotEmpty) {
        reason = _text(m[key]);
        break;
      }
    }
    return CpDocUpload(documentId: _text(m['documentId']), frontImage: _text(m['frontImage']), backImage: _text(m['backImage']), status: _text(m['status']).toLowerCase(), rejectReason: reason);
  }

  bool get approved => status == 'approved' || status == 'verified';

  bool get rejected => status == 'rejected';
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
