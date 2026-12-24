import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

import 'package:country_code_picker/country_code_picker.dart';

import '../models/carpool_model.dart';
import '../models/wallet_transaction_model.dart';
import 'real_estate_rules.dart' show ReMoney;

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE.md, phase 1, and
// APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY.md, phase 2): the passenger's
// search (radius, order, women-only rides) and booking page, the seat price,
// what the driver and the passenger may do and the fields each action writes
// (phase 2 3.2, 3.3: statuses only, never money), the free cancellation, a
// new ride (suggested price and its range, hours between rides, the car's
// seats), the cars, the reviews, the profile, the documents and the wallet
// lines. The texts of the problems are translation keys (the screens add
// `.tr`). Phase 3 (APP-SPEC-CARPOOL-PARCELS-3.md): the delivery code. Phase
// 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5.md, which replaces phase 3's room in
// kg): the item types a ride carries (`parcelOffers`), the parcel search and
// page by item type and quantity, senders' shipping requests and
// travellers' offers.
//
// Unit tested in test/carpool_rules_test.dart.

/// What a passenger looks for: from, to (places with a position), the day
/// (any when null) and the seats; or, with [parcel], room for a parcel:
/// any item type, or [itemTypeId] with [quantity] in its unit (phase 5 3.4).
class CpSearch {
  final CpPoint? from;
  final CpPoint? to;
  final DateTime? day;
  final int seats;

  /// The search is for parcel room, not seats.
  final bool parcel;

  /// The item type searched (any when null) and the quantity in its unit
  /// (the least one when null).
  final String? itemTypeId;
  final num? quantity;

  const CpSearch({this.from, this.to, this.day, this.seats = 1, this.parcel = false, this.itemTypeId, this.quantity});

  bool get forParcel => parcel;

  bool get filtered => from != null || to != null || day != null || seats > 1 || parcel;

  CpSearch copyWith({
    CpPoint? from,
    CpPoint? to,
    DateTime? day,
    int? seats,
    bool? parcel,
    String? itemTypeId,
    num? quantity,
    bool clearFrom = false,
    bool clearTo = false,
    bool clearDay = false,
    bool clearType = false,
    bool clearQuantity = false,
  }) => CpSearch(
    from: clearFrom ? null : (from ?? this.from),
    to: clearTo ? null : (to ?? this.to),
    day: clearDay ? null : (day ?? this.day),
    seats: seats ?? this.seats,
    parcel: parcel ?? this.parcel,
    itemTypeId: clearType ? null : (itemTypeId ?? this.itemTypeId),
    quantity: clearQuantity ? null : (quantity ?? this.quantity),
  );
}

/// A ride that matches a search, with the passenger's pick-up and drop-off
/// (indexes in the ride's points).
class CpMatch {
  final CpRide ride;
  final int pickupIndex;
  final int dropoffIndex;

  const CpMatch(this.ride, this.pickupIndex, this.dropoffIndex);

  /// One seat from the pick-up to the drop-off.
  num get seatPrice => CpRules.seatPrice(ride, pickupIndex, dropoffIndex);

  /// [seats] seats from the pick-up to the drop-off (phase 1 3.3).
  num total(int seats) => seatPrice * max(1, seats);

  /// [quantity] of the ride's parcel line [line] (phase 5 3.4).
  num parcelPrice(CpParcelLine line, num quantity) => CpRules.linePrice(ride, line, quantity);
}

/// A problem of a form: [key] is a translation key; [n], [min], [max] and
/// [name] its parameters (@n, @min, @max, @name), when it has them.
class CpProblem {
  final String key;
  final int? n;
  final num? min;
  final num? max;

  /// An item type's name (phase 5), shown as it is.
  final String? name;

  /// When [min] and [max] are prices: their currency and region, so the
  /// sentence shows amounts ("400 FCFA"), as the price hints do (23 Dec
  /// 2026: "entre 400 et 2000"). How it is shown only: not part of ==.
  final String? currency;
  final String? regionId;

  const CpProblem(this.key, {this.n, this.min, this.max, this.name, this.currency, this.regionId});

  @override
  bool operator ==(Object other) => other is CpProblem && other.key == key && other.n == n && other.min == min && other.max == max && other.name == name;

  @override
  int get hashCode => Object.hash(key, n, min, max, name);

  @override
  String toString() => 'CpProblem($key${n == null ? '' : ', n: $n'}${min == null && max == null ? '' : ', $min-$max'}${name == null ? '' : ', $name'})';
}

/// A new ride as the driver filled it in.
class CpRideDraft {
  final CpPoint from;
  final List<CpPoint> stopOvers;
  final CpPoint to;

  /// One price per leg: points.length - 1 of them.
  final List<num?> legPrices;

  /// One length per leg (km), as the route was measured; null: not known.
  final List<num?> legDistancesKm;

  /// The whole route's duration (minutes); null: not known.
  final num? durationMin;
  final DateTime? departureAt;
  final int totalSeats;
  final CpVehicle? vehicle;
  final bool womenOnly;

  /// Bags per passenger.
  final int luggage;
  final String notes;

  /// The item types offered for parcels, one line each (phase 5 3.1);
  /// empty: none.
  final List<CpParcelLine> parcelOffers;

  const CpRideDraft({
    this.from = const CpPoint(),
    this.stopOvers = const [],
    this.to = const CpPoint(),
    this.legPrices = const [],
    this.legDistancesKm = const [],
    this.durationMin,
    this.departureAt,
    this.totalSeats = 3,
    this.vehicle,
    this.womenOnly = false,
    this.luggage = 1,
    this.notes = '',
    this.parcelOffers = const [],
  });

  List<CpPoint> get points => [from, ...stopOvers, to];

  /// The same ride without parcels (checked once the section's settings
  /// and the item types are known).
  CpRideDraft get withoutParcels => CpRideDraft(
    from: from,
    stopOvers: stopOvers,
    to: to,
    legPrices: legPrices,
    legDistancesKm: legDistancesKm,
    durationMin: durationMin,
    departureAt: departureAt,
    totalSeats: totalSeats,
    vehicle: vehicle,
    womenOnly: womenOnly,
    luggage: luggage,
    notes: notes,
  );

  /// The length of leg [k] in km, null when not known.
  num? legDistance(int k) => k < legDistancesKm.length ? legDistancesKm[k] : null;
}

/// A shipping request as the sender filled it in (phase 5 3.4.2).
class CpRequestDraft {
  final CpPoint from;
  final CpPoint to;

  /// The first and the last day of the window (local days; times ignored).
  final DateTime? dateFrom;
  final DateTime? dateTo;
  final CpItemType? type;

  /// In the type's unit; null: not a valid number.
  final num? quantity;
  final String contents;

  /// Null: no budget.
  final num? budget;
  final String receiverName;

  /// The receiver's number as typed, without the dial code.
  final String receiverDigits;

  const CpRequestDraft({
    this.from = const CpPoint(),
    this.to = const CpPoint(),
    this.dateFrom,
    this.dateTo,
    this.type,
    this.quantity,
    this.contents = '',
    this.budget,
    this.receiverName = '',
    this.receiverDigits = '',
  });
}

/// A delivery zone as the carpool rule reads it (`zone/{id}`, F68 2):
/// [publish], its polygon [area] ((latitude, longitude) points in order),
/// the legacy [regionId] and [regionIds].
class CpZoneInfo {
  final String id;
  final bool publish;
  final List<(double, double)> area;
  final String regionId;
  final List<String> regionIds;

  const CpZoneInfo({required this.id, this.publish = true, this.area = const [], this.regionId = '', this.regionIds = const []});
}

/// A region as the carpool rule reads it (`regions/{id}`, F68 2):
/// [publish], its [currency]'s code ('' when it has none), its ISO
/// [countryCode] ('' when not set) and the zones it names ([zoneIds]).
class CpRegionInfo {
  final String id;
  final bool publish;
  final String currency;
  final String countryCode;
  final List<String> zoneIds;

  const CpRegionInfo({required this.id, this.publish = true, this.currency = '', this.countryCode = '', this.zoneIds = const []});
}

abstract final class CpRules {
  // ---------------------------------------------------------------------------
  // The passenger's search and booking (phase 1 3.3, 3.4; phase 2 3.1)
  // ---------------------------------------------------------------------------

  /// A passenger books at most this many seats at once, and a driver offers
  /// at most this many.
  static const int maxSeats = 8;

  /// The website, whose ride page books and takes the payment (phase 2 3.1 a).
  static const String siteBase = 'https://spideli.com';

  /// The website's page that books [seats] seats of [rideId] from the point
  /// [pickupIndex] to the point [dropoffIndex] (phase 2 3.1 a), on [base]
  /// ([siteBase]; a .qa build may give a local stand-in).
  static Uri bookingPage(String rideId, {required int pickupIndex, required int dropoffIndex, required int seats, String base = siteBase}) {
    final String root = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return Uri.parse('$root/carpool/ride/${Uri.encodeComponent(rideId)}').replace(queryParameters: {'from': '$pickupIndex', 'to': '$dropoffIndex', 'seats': '$seats'});
  }

  /// The website's page that sends [quantity] of the item type [itemTypeId]
  /// on [rideId] from the point [pickupIndex] to [dropoffIndex] (phase 5
  /// 3.3): it asks the contents and the receiver, then takes the payment.
  static Uri parcelPage(String rideId, {required int pickupIndex, required int dropoffIndex, required String itemTypeId, required num quantity, String base = siteBase}) {
    final String root = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return Uri.parse('$root/carpool/ride/${Uri.encodeComponent(rideId)}')
        .replace(queryParameters: {'mode': 'parcel', 'from': '$pickupIndex', 'to': '$dropoffIndex', 'type': itemTypeId, 'qty': quantityText(quantity)});
  }

  /// The website's page of the shipping request [requestId] (phase 5
  /// 3.4.4), where its sender accepts an offer by paying it.
  static Uri requestPage(String requestId, {String base = siteBase}) {
    final String root = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return Uri.parse('$root/carpool/requests/${Uri.encodeComponent(requestId)}');
  }

  /// The lightest parcel of a per-kg type, and a kg quantity's step.
  static const num minKg = 0.1;

  /// The most items or bags of a shipping request (phase 5 2.5).
  static const int maxRequestCount = 50;

  /// The most room a ride offers for one item type: kg, or items / bags (a
  /// typing guard; the spec sets none).
  static const num maxRoomKg = 1000;
  static const int maxRoomCount = 100;

  /// The most item types one ride offers (each line is checked by the
  /// rules, which cannot loop).
  static const int maxParcelLines = 10;

  /// A quantity as typed in [countUnit] (phase 5 2.5): kg to 0.1 ("2,5"
  /// too), items and bags whole; null when it is not a positive number of
  /// that kind.
  static num? parseQuantity(String text, String countUnit) {
    final String t = text.trim().replaceAll(',', '.');
    final bool kg = countUnit == CpUnit.kg;
    if (!RegExp(kg ? r'^[0-9]{1,4}(\.[0-9])?$' : r'^[0-9]{1,4}$').hasMatch(t)) return null;
    final num? q = kg ? num.tryParse(t) : int.tryParse(t);
    return q == null || q <= 0 ? null : q;
  }

  /// [q] without a useless decimal: "4", "2.5".
  static String quantityText(num q) => q == q.roundToDouble() ? '${q.round()}' : '${(q * 10).round() / 10}';

  /// [kg] without a useless decimal (as [quantityText]).
  static String kgText(num kg) => quantityText(kg);

  /// The least quantity of [t]: 0.1 kg, or 1 item / bag.
  static num minQuantity(CpItemType? t) => t != null && t.countUnit == CpUnit.kg ? minKg : 1;

  /// [quantity] fits one parcel of [t]: kg to 0.1 and at most the type's
  /// maximum weight; items and bags whole (at most [maxCount]).
  static bool quantityAllowed(CpItemType t, num quantity, {int? maxCount}) {
    if (quantity <= 0) return false;
    if (t.countUnit == CpUnit.kg) return _tenths(quantity) && quantity <= (t.maxWeightKg ?? CpItemType.defaultMaxWeightKg);
    return quantity == quantity.roundToDouble() && (maxCount == null || quantity <= maxCount);
  }

  static bool _tenths(num q) => ((q * 10).round() - q * 10).abs() < 1e-9;

  /// Whether [price] is within [limits] (a missing bound: no limit).
  static bool priceWithin(num price, ({num? min, num? max}) limits) => (limits.min == null || price >= limits.min!) && (limits.max == null || price <= limits.max!);

  /// [line] of [r] is offered to senders (phase 5 2.3): its item type
  /// published and its price within the type's limits in the ride's region.
  static bool lineOffered(CpRide r, CpParcelLine line, CpItemType? type) => type != null && type.publish && priceWithin(line.price, type.limitsFor(r.regionId));

  /// The lines of [r] offered to senders with room left, in the types'
  /// order (then by name); none when the section takes no parcels.
  static List<CpParcelLine> offeredLines(CpRide r, Map<String, CpItemType> types, CpParcelSettings parcel) {
    if (!parcel.enabled) return const [];
    final List<CpParcelLine> out = [
      for (final CpParcelLine l in r.parcelOffers)
        if (lineOffered(r, l, types[l.categoryId]) && r.leftOf(l.categoryId) > 0) l,
    ];
    out.sort((a, b) => byTypeOrder(types[a.categoryId], types[b.categoryId]));
    return out;
  }

  /// Item types in the admin's order, then by name.
  static int byTypeOrder(CpItemType? a, CpItemType? b) {
    final int o = (a?.order ?? 0).compareTo(b?.order ?? 0);
    return o != 0 ? o : (a?.title ?? '').toLowerCase().compareTo((b?.title ?? '').toLowerCase());
  }

  /// The published item types in the admin's order.
  static List<CpItemType> publishedTypes(Iterable<CpItemType> types) => types.where((t) => t.publish).toList()..sort(byTypeOrder);

  /// What a ride card prices when the sender typed no quantity: 1 item or
  /// bag, or 1 kg (less when the ride has less room or the type allows less),
  /// rather than the least weight a parcel may weigh (0.1 kg).
  static num shownQuantity(CpRide r, CpItemType t) {
    if (t.countUnit != CpUnit.kg) return 1;
    final num most = mostFor(r, t);
    return most >= 1 ? 1 : max(minKg, (most * 10 + 1e-9).floor() / 10);
  }

  /// The most of [t] one parcel may hold on [r]: what is left, and for a
  /// per-kg type its maximum weight at most.
  static num mostFor(CpRide r, CpItemType t) {
    final num left = r.leftOf(t.id);
    return t.countUnit == CpUnit.kg ? min(left, t.maxWeightKg ?? CpItemType.defaultMaxWeightKg) : left.floor();
  }

  /// [quantity] of [line] on [r]: the price per unit × the quantity, in the
  /// ride currency's unit (phase 5 2.4).
  static num linePrice(CpRide r, CpParcelLine line, num quantity) => quantity <= 0 ? 0 : _roundTo(line.price * quantity, ReMoney.decimals(r.currency));

  /// The ride takes parcels from the sender [uid] at all: published, not
  /// departed, not their own, the section's parcels on.
  static bool parcelOpen(CpRide r, {required String uid, required DateTime now, required CpParcelSettings parcel}) =>
      parcel.enabled && r.isPublished && !departed(r.departureAt, now) && (uid.isEmpty || r.driverId != uid);

  /// A sender [uid] may send [quantity] of [type] on [r] (phase 5 3.3, 3.4):
  /// the ride open to parcels, the type's line offered, the quantity
  /// allowed and left.
  static bool parcelBookable(CpRide r, {required String uid, required DateTime now, required CpItemType? type, required num quantity, required CpParcelSettings parcel}) {
    if (type == null || !parcelOpen(r, uid: uid, now: now, parcel: parcel)) return false;
    final CpParcelLine? line = r.lineOf(type.id);
    return line != null && lineOffered(r, line, type) && quantityAllowed(type, quantity) && r.leftOf(type.id) >= quantity;
  }

  /// Whether [pickupIndex] → [dropoffIndex] goes forward along [r].
  static bool validSegment(CpRide r, int pickupIndex, int dropoffIndex) => pickupIndex >= 0 && pickupIndex < dropoffIndex && dropoffIndex < r.points.length;

  /// One seat from the point [pickupIndex] to [dropoffIndex] (phase 2 2.3):
  /// the sum of `legs[pickupIndex … dropoffIndex − 1].price`, or the whole
  /// ride's `pricePerSeat` when the ride has no legs. 0 for a segment that
  /// does not go forward.
  static num seatPrice(CpRide r, int pickupIndex, int dropoffIndex) {
    if (!validSegment(r, pickupIndex, dropoffIndex)) return 0;
    if (r.legs.isEmpty) return r.pricePerSeat;
    num sum = 0;
    for (int k = pickupIndex; k < dropoffIndex && k < r.legs.length; k++) {
      sum += r.legs[k].price;
    }
    return sum;
  }

  /// Whether the ride has left (or has no departure).
  static bool departed(DateTime? departureAt, DateTime now) => departureAt == null || !now.isBefore(departureAt);

  /// A passenger [uid] may book [seats] seats of [r]: published, not
  /// departed, not their own, with the seats free.
  static bool bookable(CpRide r, {required String uid, required DateTime now, int seats = 1}) =>
      r.isPublished && !departed(r.departureAt, now) && (uid.isEmpty || r.driverId != uid) && seats >= 1 && r.seatsLeft >= seats;

  /// Women-only rides are hidden from men (phase 1 3.3; [gender] is
  /// `users.gender`).
  static bool visibleTo(CpRide r, String gender) => !r.womenOnly || gender != CpGender.male;

  /// Only a woman books a seat of a women-only ride.
  static bool mayBookWomenOnly(CpRide r, String gender) => !r.womenOnly || gender == CpGender.female;

  /// Booking needs approved documents when the section says so (Verify
  /// Booking).
  static bool mayBook(CpSettings s, {required bool approved}) => !s.bookingNeedsVerification || approved;

  /// The distance between [a] and [b] in km (haversine); infinity when one
  /// has no position.
  static double distanceKm(CpPoint a, CpPoint b) {
    if (!a.located || !b.located) return double.infinity;
    double rad(double d) => d * pi / 180;
    final double dLat = rad(b.latitude! - a.latitude!);
    final double dLng = rad(b.longitude! - a.longitude!);
    final double h = pow(sin(dLat / 2), 2).toDouble() + cos(rad(a.latitude!)) * cos(rad(b.latitude!)) * pow(sin(dLng / 2), 2).toDouble();
    return 2 * 6371.0 * asin(min(1.0, sqrt(h)));
  }

  /// The index of the point of [points] (from [first] to [last]) nearest to
  /// [place] within [radiusKm]; null when none is that close.
  static int? nearest(List<CpPoint> points, CpPoint place, {required num radiusKm, int first = 0, int? last}) {
    int? best;
    double bestKm = double.infinity;
    for (int i = first; i <= (last ?? points.length - 1) && i < points.length; i++) {
      final double km = distanceKm(points[i], place);
      if (km <= radiusKm && km < bestKm) {
        best = i;
        bestKm = km;
      }
    }
    return best;
  }

  /// Whether [a] and [b] are the same day (local time).
  static bool sameDay(DateTime a, DateTime b) {
    final DateTime x = a.toLocal(), y = b.toLocal();
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  /// [r] as a result of [s] for the passenger [uid] (phase 1 3.3): published
  /// in the section, in the customer's regions (none known: every region),
  /// not departed, not their own, the seats free, on the day, not a
  /// women-only ride for a man ([gender]); its pick-up the point (start or
  /// stop-over) nearest to "from" within [radiusKm], and its drop-off, after
  /// it, the point nearest to "to" within [radiusKm] (the whole ride when not
  /// searched). Null when it does not match.
  static CpMatch? match(
    CpRide r,
    CpSearch s, {
    required String sectionId,
    required List<String> customerRegions,
    required DateTime now,
    String uid = '',
    num radiusKm = CpSettings.defaultSearchRadiusKm,
    String gender = '',
    CpParcelSettings parcel = const CpParcelSettings(),
    Map<String, CpItemType> itemTypes = const {},
  }) {
    if (r.sectionId != sectionId) return null;
    if (customerRegions.isNotEmpty && !customerRegions.contains(r.regionId)) return null;
    if (s.forParcel) {
      // An item type searched: its line with the quantity left; else any
      // offered line with room (phase 5 3.4.1).
      if (s.itemTypeId != null) {
        final CpItemType? t = itemTypes[s.itemTypeId];
        if (!parcelBookable(r, uid: uid, now: now, type: t, quantity: s.quantity ?? minQuantity(t), parcel: parcel)) return null;
      } else if (!parcelOpen(r, uid: uid, now: now, parcel: parcel) || offeredLines(r, itemTypes, parcel).isEmpty) {
        return null;
      }
    } else if (!bookable(r, uid: uid, now: now, seats: max(1, s.seats))) {
      return null;
    }
    // Women-only rides stay hidden from men for parcels too (assumption: the
    // sender meets the traveller at the pick-up).
    if (!visibleTo(r, gender)) return null;
    if (s.day != null && !sameDay(r.departureAt!, s.day!)) return null;
    final List<CpPoint> points = r.points;
    int pickup = 0;
    int dropoff = points.length - 1;
    if (s.from != null && s.from!.located) {
      final int? i = nearest(points, s.from!, radiusKm: radiusKm, last: points.length - 2);
      if (i == null) return null;
      pickup = i;
    }
    if (s.to != null && s.to!.located) {
      final int? j = nearest(points, s.to!, radiusKm: radiusKm, first: pickup + 1);
      if (j == null) return null;
      dropoff = j;
    }
    return validSegment(r, pickup, dropoff) ? CpMatch(r, pickup, dropoff) : null;
  }

  /// Soonest departure first, then the cheaper seat, then id.
  static int bySoonest(CpMatch a, CpMatch b) {
    final int byTime = _compareDates(a.ride.departureAt, b.ride.departureAt);
    if (byTime != 0) return byTime;
    final int byPrice = a.seatPrice.compareTo(b.seatPrice);
    return byPrice != 0 ? byPrice : a.ride.id.compareTo(b.ride.id);
  }

  // ---------------------------------------------------------------------------
  // The driver (phase 2 3.2)
  // ---------------------------------------------------------------------------

  /// A driver may start a ride from this long before its departure.
  static const Duration startWindow = Duration(hours: 2);

  /// The driver [uid] may accept [b]: still requested, before departure, its
  /// ride neither cancelled nor finished.
  static bool canAccept(CpBooking b, {required CpRide? ride, required String uid, required DateTime now}) =>
      uid.isNotEmpty &&
      b.driverId == uid &&
      b.status == CpBookingStatus.requested &&
      !departed(b.departureAt ?? ride?.departureAt, now) &&
      (ride == null || ride.status == CpRideStatus.published || ride.status == CpRideStatus.ongoing);

  /// The driver [uid] may refuse [b] while it is requested.
  static bool canRefuse(CpBooking b, {required String uid}) => uid.isNotEmpty && b.driverId == uid && b.status == CpBookingStatus.requested;

  /// The driver [uid] may start [r]: published, from [startWindow] before
  /// its departure.
  static bool canStart(CpRide r, {required String uid, required DateTime now}) =>
      uid.isNotEmpty && r.driverId == uid && r.isPublished && r.departureAt != null && !now.isBefore(r.departureAt!.subtract(startWindow));

  /// The driver [uid] may finish [r] once started.
  static bool canFinish(CpRide r, {required String uid}) => uid.isNotEmpty && r.driverId == uid && r.status == CpRideStatus.ongoing;

  /// The driver [uid] may cancel [r] until it is finished.
  static bool canCancelRide(CpRide r, {required String uid}) => uid.isNotEmpty && r.driverId == uid && (r.status == CpRideStatus.published || r.status == CpRideStatus.ongoing);

  /// The traveller [uid] may type the delivery code of the parcel [b]
  /// (phase 3 3.2, 4): accepted, not locked, and not being checked.
  static bool canEnterCode(CpBooking b, {required String uid}) =>
      uid.isNotEmpty && b.isParcel && b.driverId == uid && b.status == CpBookingStatus.accepted && !b.deliveryCodeLocked && b.deliveryCodeEntered.isEmpty;

  /// A delivery code as typed: exactly 6 digits.
  static bool validDeliveryCode(String code) => RegExp('^[0-9]{$cpDeliveryCodeLength}\$').hasMatch(code);

  /// What typing the code writes (phase 3 2.3, 4): the code and updatedAt.
  static Map<String, dynamic> deliveryCodeWrite(String code) => {'deliveryCodeEntered': code, 'updatedAt': FieldValue.serverTimestamp()};

  /// Where an accepted parcel's delivery code stands for its traveller:
  /// `delivered`, `locked` (5 wrong codes: Spideli checks), `checking`
  /// (typed, the server checks it within 10 minutes), `wrong` (the last one
  /// was wrong), `waiting` (not typed yet); '' for any other booking.
  static String codeState(CpBooking b) {
    if (!b.isParcel) return '';
    if (b.status == CpBookingStatus.delivered) return 'delivered';
    if (b.status != CpBookingStatus.accepted) return '';
    if (b.deliveryCodeLocked) return 'locked';
    if (b.deliveryCodeEntered.isNotEmpty) return 'checking';
    if (b.deliveryCodeAttempts > 0) return 'wrong';
    return 'waiting';
  }

  /// What the driver's answer writes (phase 2 3.2): the status and updatedAt.
  static Map<String, dynamic> answerWrite({required bool accept}) => {'status': accept ? CpBookingStatus.accepted : CpBookingStatus.refused, 'updatedAt': FieldValue.serverTimestamp()};

  /// What starting or finishing writes (phase 2 3.2).
  static Map<String, dynamic> rideStatusWrite(String status) => {'status': status, 'updatedAt': FieldValue.serverTimestamp()};

  /// The longest reason a driver gives when cancelling a ride.
  static const int maxCancelReason = 300;

  /// What the driver's cancel writes (phase 2 3.2), [reason] trimmed.
  static Map<String, dynamic> rideCancelWrite(String reason) => {
    'status': CpRideStatus.cancelled,
    'cancelledBy': 'driver',
    'cancelReason': reason.trim(),
    'cancelledAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  // ---------------------------------------------------------------------------
  // The passenger's cancel (phase 2 3.3)
  // ---------------------------------------------------------------------------

  /// The passenger [uid] may cancel [b]: open, its ride still published and
  /// not departed.
  static bool canCancelBooking(CpBooking b, {required CpRide? ride, required String uid, required DateTime now}) =>
      uid.isNotEmpty && b.passengerId == uid && b.isOpen && ride != null && ride.isPublished && !departed(ride.departureAt ?? b.departureAt, now);

  /// Whether a cancel at [now] is refunded: at least [freeCancelHours] hours
  /// before [departureAt] (phase 2 3.3; the server's time decides).
  static bool freeCancel({required DateTime departureAt, required int freeCancelHours, required DateTime now}) => !now.isAfter(departureAt.subtract(Duration(hours: freeCancelHours)));

  /// The last moment of a free cancel.
  static DateTime freeCancelUntil(DateTime departureAt, int freeCancelHours) => departureAt.subtract(Duration(hours: freeCancelHours));

  /// What the passenger's cancel writes (phase 2 3.3).
  static Map<String, dynamic> passengerCancelWrite() => {
    'status': CpBookingStatus.cancelled,
    'cancelledBy': 'passenger',
    'cancelReason': 'passenger',
    'cancelledAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  /// The passenger may see the plate once the driver accepted (phase 2 3.4);
  /// a parcel's sender too (they hand it over).
  static bool showsPlate(CpBooking b) => b.status == CpBookingStatus.accepted || b.status == CpBookingStatus.completed || b.status == CpBookingStatus.delivered;

  /// The passenger's trips: the coming open ones first (soonest first), then
  /// the others (latest first).
  static int tripOrder(CpBooking a, CpBooking b, DateTime now) {
    final bool aNext = a.isOpen && !departed(a.departureAt, now);
    final bool bNext = b.isOpen && !departed(b.departureAt, now);
    if (aNext != bNext) return aNext ? -1 : 1;
    final int byTime = aNext ? _compareDates(a.departureAt, b.departureAt) : _compareDates(b.departureAt, a.departureAt);
    return byTime != 0 ? byTime : b.id.compareTo(a.id);
  }

  /// The driver's rides: the coming ones (published / ongoing) soonest first,
  /// then the others latest first.
  static int rideOrder(CpRide a, CpRide b) {
    bool next(CpRide r) => r.status == CpRideStatus.published || r.status == CpRideStatus.ongoing;
    if (next(a) != next(b)) return next(a) ? -1 : 1;
    final int byTime = next(a) ? _compareDates(a.departureAt, b.departureAt) : _compareDates(b.departureAt, a.departureAt);
    return byTime != 0 ? byTime : b.id.compareTo(a.id);
  }

  /// A ride's bookings for its driver: requested first, then accepted, then
  /// the others; oldest first within each.
  static int bookingOrder(CpBooking a, CpBooking b) {
    int rank(CpBooking x) => switch (x.status) {
      CpBookingStatus.requested => 0,
      CpBookingStatus.accepted => 1,
      CpBookingStatus.completed || CpBookingStatus.delivered => 2,
      _ => 3,
    };
    final int byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    final int byTime = _compareDates(a.createdAt, b.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  // ---------------------------------------------------------------------------
  // Shipping requests and offers (phase 5 2.5 - 2.7, 3.4)
  // ---------------------------------------------------------------------------

  /// What the request form says when the customer's region has no parcels.
  static const String noRegionKey = "Carpool parcels are not offered in your region yet";

  /// The key of an offer refused for documents not approved (the service's
  /// notApprovedKey).
  static const String notApprovedKey = "Spideli must approve your carpool documents first.";

  /// The longest contents, receiver's name and offer note (phase 5 2.5, 2.6).
  static const int maxContents = 500;
  static const int maxReceiverName = 80;
  static const int maxOfferNote = 300;

  /// A request's id: `cpr_<milliseconds>_<10 lowercase letters / digits>`
  /// (the rides' prefix, as the spec gives it).
  static String newRequestId(DateTime now, [Random? random]) => _newId('cpr', now, random);

  /// An offer's id: `cpo_<milliseconds>_<10 lowercase letters / digits>`.
  static String newOfferId(DateTime now, [Random? random]) => _newId('cpo', now, random);

  /// The customer's region for a shipping request (phase 5 3.4.2), never
  /// chosen: the first of [userRegionIds] (`users.regionIds`) that is one of
  /// the section's [sectionRegionIds], else the section region whose
  /// country ([countryOf]: the region's `countryCode`) is [countryIso]
  /// (`users.countryISOCode`); null: parcels are not offered there.
  static String? requestRegion({required List<String> userRegionIds, required List<String> sectionRegionIds, required String countryIso, required String? Function(String regionId) countryOf}) {
    for (final String id in userRegionIds) {
      if (sectionRegionIds.contains(id)) return id;
    }
    final String iso = countryIso.trim().toUpperCase();
    if (iso.isEmpty) return null;
    for (final String id in sectionRegionIds) {
      if ((countryOf(id) ?? '').trim().toUpperCase() == iso) return id;
    }
    return null;
  }

  /// The dial code of the country [countryIso] ("CM" -> "+237", "IN" ->
  /// "+91"); '' when not known.
  static String dialCode(String? countryIso) {
    final String iso = (countryIso ?? '').trim().toUpperCase();
    if (iso.isEmpty) return '';
    return CountryCode.tryFromCountryCode(iso)?.dialCode ?? '';
  }

  /// The receiver's number as typed, digits only (spaces, dashes, dots and
  /// brackets dropped); null unless 5 to 14 digits.
  static String? phoneDigits(String typed) {
    final String d = typed.replaceAll(RegExp(r'[\s\-.()]'), '');
    return RegExp(r'^[0-9]{5,14}$').hasMatch(d) ? d : null;
  }

  /// The first moment of [day] and its last second, 23:59:59 (local time).
  static DateTime dayStart(DateTime day) => DateTime(day.year, day.month, day.day);
  static DateTime dayEnd(DateTime day) => DateTime(day.year, day.month, day.day, 23, 59, 59);

  /// The first problem of the request [d] (phase 5 2.5, 3.4.2), null when it
  /// can be posted in [regionId] ('' : none, [noRegionKey]); [currency] is
  /// the region's.
  static CpProblem? requestProblem(CpRequestDraft d, {required DateTime now, required String currency, required String regionId}) {
    if (regionId.isEmpty) return const CpProblem(noRegionKey);
    if (!d.from.located || d.from.name.trim().isEmpty) return const CpProblem("Choose where the parcel leaves from.");
    if (!d.to.located || d.to.name.trim().isEmpty) return const CpProblem("Choose where the parcel goes.");
    if (distanceKm(d.from, d.to) < 1) return const CpProblem("The two places are the same.");
    if (d.dateFrom == null || d.dateTo == null) return const CpProblem("Choose the first and the last day.");
    if (dayStart(d.dateFrom!).isBefore(dayStart(now))) return const CpProblem("The first day is past.");
    if (dayStart(d.dateTo!).isBefore(dayStart(d.dateFrom!))) return const CpProblem("The last day is before the first day.");
    if (dayStart(d.dateTo!).isAfter(now.add(maxAhead))) return const CpProblem("The last day must be within 6 months.");
    final CpItemType? t = d.type;
    if (t == null || !t.publish) return const CpProblem("Choose the item type.");
    final num? q = d.quantity;
    if (t.countUnit == CpUnit.kg) {
      if (q == null || !quantityAllowed(t, q)) return CpProblem("Enter the weight: at most @max kg, to 0.1 kg.", max: t.maxWeightKg ?? CpItemType.defaultMaxWeightKg);
    } else if (q == null || !quantityAllowed(t, q, maxCount: maxRequestCount)) {
      return const CpProblem("Enter a whole number from 1 to 50.");
    }
    if (d.contents.trim().isEmpty) return const CpProblem("Say what is in the parcel.");
    if (d.contents.trim().length > maxContents) return const CpProblem("The contents are too long.");
    final num? budget = d.budget;
    if (budget != null) {
      if (budget <= 0) return const CpProblem("The budget must be more than 0.");
      if (!ReMoney.fits(budget, ReMoney.decimals(currency))) {
        return ReMoney.isWhole(currency) ? const CpProblem("Prices in this currency are whole numbers.") : const CpProblem("A price has at most 2 decimals.");
      }
    }
    if (d.receiverName.trim().isEmpty) return const CpProblem("Enter the receiver's name.");
    if (d.receiverName.trim().length > maxReceiverName) return const CpProblem("The receiver's name is too long.");
    if (phoneDigits(d.receiverDigits) == null) return const CpProblem("Enter the receiver's phone number: 5 to 14 digits.");
    return null;
  }

  /// What posting [d] writes: `carpool_parcel_requests/{id}` (phase 5 2.5),
  /// open, from the app, never `acceptedOfferId` / `bookingId` (the
  /// server's). The window runs from the first day's 00:00 to the last
  /// day's 23:59:59, local time.
  static Map<String, dynamic> newRequest({
    required String id,
    required CpRequestDraft d,
    required String senderId,
    required String sectionId,
    required String regionId,
    required String currency,
    required String dialCode,
  }) {
    final CpItemType t = d.type!;
    return {
      'id': id,
      'senderId': senderId,
      'sectionId': sectionId,
      'regionId': regionId,
      'currency': currency.trim().toUpperCase(),
      'from': _point(d.from),
      'to': _point(d.to),
      'dateFrom': Timestamp.fromDate(dayStart(d.dateFrom!)),
      'dateTo': Timestamp.fromDate(dayEnd(d.dateTo!)),
      'categoryId': t.id,
      'categoryTitle': t.title,
      'categoryIcon': t.icon,
      'unit': t.unit,
      'bagKg': t.bagKg,
      'quantity': d.quantity,
      'contents': d.contents.trim(),
      'receiver': {'name': d.receiverName.trim(), 'phone': '$dialCode ${phoneDigits(d.receiverDigits)}'},
      'budget': d.budget,
      'status': CpRequestStatus.open,
      'source': 'app',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }

  /// The open requests of a list (phase 5 3.4.1): open and not expired,
  /// newest first.
  static List<CpParcelRequest> openRequests(Iterable<CpParcelRequest> requests, DateTime now) => requests.where((r) => r.openAt(now)).toList()..sort(newestRequestFirst);

  /// Newest first, then by id.
  static int newestRequestFirst(CpParcelRequest a, CpParcelRequest b) {
    final int byTime = _compareDates(b.createdAt, a.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  /// How many requests a list shows at first, and how many more each tap
  /// on "More" (phase 5 3.4.1).
  static const int requestsPage = 6;

  /// Whole days since [at] (0: today or not known).
  static int daysSince(DateTime? at, DateTime now) => at == null || at.isAfter(now) ? 0 : now.difference(at).inDays;

  /// The sender [uid] may close [r]: theirs, open and not expired (phase 5
  /// 3.4.5).
  static bool canCloseRequest(CpParcelRequest r, {required String uid, required DateTime now}) => uid.isNotEmpty && r.senderId == uid && r.openAt(now);

  /// What closing writes (phase 5 3.4.5).
  static Map<String, dynamic> requestCloseWrite() => {'status': CpRequestStatus.cancelled, 'cancelledBy': 'sender', 'updatedAt': FieldValue.serverTimestamp()};

  /// The rides of the traveller [uid] an offer on [r] may use (phase 5 2.6):
  /// published, not departed, in the request's section; soonest first.
  static List<CpRide> offerRides(Iterable<CpRide> rides, CpParcelRequest r, {required String uid, required DateTime now}) => [
    for (final CpRide x in rides)
      if (uid.isNotEmpty && x.driverId == uid && x.isPublished && !departed(x.departureAt, now) && x.sectionId == r.sectionId) x,
  ]..sort((a, b) => _compareDates(a.departureAt, b.departureAt));

  /// The whole parcel's price range of an offer on [r] (phase 5 2.6): the
  /// item type's limits per unit in the request's region × the quantity
  /// (the least rounded up, the most down, in the currency's unit); nulls:
  /// no limit.
  static ({num? min, num? max}) offerRange(CpParcelRequest r, CpItemType? type) {
    final ({num? min, num? max}) l = type?.limitsFor(r.regionId) ?? (min: null, max: null);
    final int dec = ReMoney.decimals(r.currency);
    final num f = pow(10, dec);
    num? up(num? x) => x == null ? null : (x * r.quantity * f - 1e-9).ceil() / f;
    num? down(num? x) => x == null ? null : (x * r.quantity * f + 1e-9).floor() / f;
    num? tidy(num? x) => x == null ? null : (dec == 0 ? x.round() : x);
    return (min: tidy(up(l.min)), max: tidy(down(l.max)));
  }

  /// The first problem of an offer of [price] (the whole parcel) on [r] by
  /// the traveller [uid] with their [ride] (phase 5 2.6, 2.7), null when it
  /// can be made: not their own request, the request open, parcels on in
  /// the section ([settings]), documents [approved] when publishing needs
  /// them, one of their published rides not departed in the section, the
  /// price per unit within the item type's limits, the note short.
  static CpProblem? offerProblem(
    CpParcelRequest r, {
    required String uid,
    required DateTime now,
    required CpRide? ride,
    required num? price,
    required String note,
    required CpItemType? type,
    required CpSettings settings,
    required bool approved,
  }) {
    if (r.senderId == uid) return const CpProblem("This is your own request.");
    if (!r.openAt(now)) return const CpProblem("This request no longer takes offers.");
    if (!settings.parcel.enabled) return const CpProblem("Parcels are not offered in this section.");
    if (settings.publishNeedsVerification && !approved) return const CpProblem(notApprovedKey);
    if (ride == null || offerRides([ride], r, uid: uid, now: now).isEmpty) return const CpProblem("Choose one of your published rides that has not left.");
    if (price == null || price <= 0) return const CpProblem("Enter your price for the whole parcel.");
    if (!ReMoney.fits(price, ReMoney.decimals(r.currency))) {
      return ReMoney.isWhole(r.currency) ? const CpProblem("Prices in this currency are whole numbers.") : const CpProblem("A price has at most 2 decimals.");
    }
    final ({num? min, num? max}) limits = type?.limitsFor(r.regionId) ?? (min: null, max: null);
    if (r.quantity > 0 && !priceWithin(price / r.quantity, limits)) {
      final ({num? min, num? max}) range = offerRange(r, type);
      final String? cur = r.currency.trim().isEmpty ? null : r.currency;
      if (range.min != null && range.max != null) return CpProblem("For this parcel, your price must be between @min and @max.", min: range.min, max: range.max, currency: cur, regionId: r.regionId);
      if (range.min != null) return CpProblem("For this parcel, your price must be at least @min.", min: range.min, currency: cur, regionId: r.regionId);
      return CpProblem("For this parcel, your price must be at most @max.", max: range.max, currency: cur, regionId: r.regionId);
    }
    if (note.trim().length > maxOfferNote) return const CpProblem("The note is too long.");
    return null;
  }

  /// What making an offer writes: `carpool_parcel_offers/{id}` (phase 5
  /// 2.6), pending, from the app; never `bookingId` (the server's).
  static Map<String, dynamic> newOffer({required String id, required CpParcelRequest r, required String travellerId, required String rideId, required num price, required String note}) => {
    'id': id,
    'requestId': r.id,
    'travellerId': travellerId,
    'rideId': rideId,
    'price': price,
    'currency': r.currency,
    'note': note.trim(),
    'status': CpOfferStatus.pending,
    'source': 'app',
    'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  /// The traveller [uid] may withdraw [o] while it is pending.
  static bool canWithdrawOffer(CpParcelOffer o, {required String uid}) => uid.isNotEmpty && o.travellerId == uid && o.isPending;

  /// What withdrawing writes (phase 5 3.4.3).
  static Map<String, dynamic> offerWithdrawWrite() => {'status': CpOfferStatus.withdrawn, 'updatedAt': FieldValue.serverTimestamp()};

  /// Offers as the sender sees them: pending and accepted first, then the
  /// cheaper, then the older.
  static int offerOrder(CpParcelOffer a, CpParcelOffer b) {
    int rank(CpParcelOffer o) => o.status == CpOfferStatus.accepted ? 0 : (o.isPending ? 1 : 2);
    final int byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    final int byPrice = a.price.compareTo(b.price);
    return byPrice != 0 ? byPrice : _compareDates(a.createdAt, b.createdAt);
  }

  // ---------------------------------------------------------------------------
  // A new ride (phase 1 2.5, 3.5)
  // ---------------------------------------------------------------------------

  /// The admin approved the customer's carpool documents (`users
  /// .carpoolDocumentVerify`, Poolmate's Approved users).
  static bool approvedDriver(Map<String, dynamic>? user) => user?['carpoolDocumentVerify'] == true;

  /// Publishing needs approved documents when the section says so (Verify
  /// Publish, on by default).
  static bool mayPublish(CpSettings s, {required bool approved}) => !s.publishNeedsVerification || approved;

  /// Why a ride cannot be published from its start ([servedRegion] found no
  /// region): the form's message and the service's refusal.
  static const String noStartRegionKey = "Spideli does not serve the place where the ride starts yet.";

  /// The region and currency of a carpool place [start], null when Spideli
  /// does not serve it for Carpool (APP-SPEC-F68-CARPOOL-DEPARTURE-SERVED 3,
  /// 23 Dec 2026). The one rule the app applies to a carpool place: the
  /// publish form, and the service before it writes the ride (its region and
  /// currency, and the parcels' price limits of that region).
  ///
  /// The place is served when at least one region R qualifies:
  /// 1. R exists in [regions] and is published;
  /// 2. R is one of the Carpool section's regions ([sectionRegionIds]; empty:
  ///    every region, as a section naming no region is offered everywhere in
  ///    the app) and the section is active ([sectionActive]);
  /// 3. the place is inside the polygon of a published zone Z of [zones]
  ///    that belongs to R: R is in `Z.regionIds`, or `Z.regionId == R`, or
  ///    Z is in `R.zoneIds`. Every zone containing the place is checked, not
  ///    only the first, and a zone's regions that are deleted or unpublished
  ///    are ignored.
  ///
  /// Of the regions that qualify: the customer's current region
  /// ([customerRegion]) when it is one of them; else the region of the
  /// smallest zone containing the place ([zoneAreaKm2]); between regions of
  /// zones of the same size (or of the same zone), the one served by the
  /// fewest published zones (Yaounde-Cameroun before Cameroun), then the
  /// smaller id, so the answer never depends on the order the zones were
  /// read in. The ride takes that region and its currency, which must be
  /// set (none: refused, as before).
  ///
  /// Our guard, not in the spec: when the place's own country is known
  /// ([CpPoint.countryCode]: Google's place details, the map's address, or
  /// the position geocoded), a region of another country (its `countryCode`
  /// set and different) does not qualify. On live the test zone "Worldwide"
  /// (a deleted region + India) covers nearly the whole map, so without it
  /// Edéa or Libreville would be filed under India in INR. Never the phone
  /// number's or the locale's country: a +91 number in Yaoundé gets
  /// Yaounde-Cameroun.
  ///
  /// Client point 68 before this: until 15 Dec 2026 the start needed exactly
  /// one region among all the zones around it (Yaoundé has four on live:
  /// refused), else the customer's region; from 16 Dec, the zones' regions
  /// (`regionIds`, else `regionId`, never `R.zoneIds`) in the parcel flow's
  /// order (`ParcelPricing.orderRegionCandidates`, the order the zones were
  /// read in on a tie), outside every zone the customer's region or their
  /// shipping requests' region, and only the regions of the country of the
  /// start, else of the customer's location or phone number. The parcel
  /// flow and traffic pricing keep that order and its fallbacks: they price
  /// the customer's own orders, not a carpool place.
  static ({String regionId, String currency})? servedRegion(
    CpPoint start, {
    required Iterable<CpZoneInfo> zones,
    required Iterable<CpRegionInfo> regions,
    List<String> sectionRegionIds = const [],
    bool sectionActive = true,
    String? customerRegion,
  }) {
    if (!sectionActive || !start.located) return null;
    final Map<String, CpRegionInfo> byId = {
      for (final CpRegionInfo r in regions)
        if (r.id.trim().isNotEmpty) r.id.trim(): r,
    };
    final Set<String> section = {
      for (final String id in sectionRegionIds)
        if (id.trim().isNotEmpty) id.trim(),
    };
    final String country = isoCountry(start.countryCode);
    // The zones each region names (`R.zoneIds`).
    final Map<String, Set<String>> named = {};
    for (final CpRegionInfo r in byId.values) {
      for (final String z in r.zoneIds) {
        if (z.trim().isNotEmpty) (named[z.trim()] ??= {}).add(r.id.trim());
      }
    }
    Set<String> regionsOf(CpZoneInfo z) => {
      for (final String id in [...z.regionIds, z.regionId, ...?named[z.id.trim()]])
        if (id.trim().isNotEmpty) id.trim(),
    };
    bool qualifies(String id) {
      final CpRegionInfo? r = byId[id];
      if (r == null || !r.publish) return false;
      if (section.isNotEmpty && !section.contains(id)) return false;
      final String own = isoCountry(r.countryCode);
      return country.isEmpty || own.isEmpty || own == country;
    }

    final List<(CpZoneInfo, Set<String>)> published = [
      for (final CpZoneInfo z in zones)
        if (z.publish && z.area.length >= 3) (z, regionsOf(z)),
    ];
    // Each region that qualifies, with the smallest zone containing the place
    // that it belongs to (km²).
    final Map<String, double> smallest = {};
    for (final (CpZoneInfo z, Set<String> ids) in published) {
      if (!inArea(start.latitude!, start.longitude!, z.area)) continue;
      final double km2 = zoneAreaKm2(z.area);
      for (final String id in ids) {
        if (qualifies(id) && km2 < (smallest[id] ?? double.infinity)) smallest[id] = km2;
      }
    }
    if (smallest.isEmpty) return null;
    String chosen = (customerRegion ?? '').trim();
    if (!smallest.containsKey(chosen)) {
      int zonesServing(String id) => published.where((p) => p.$2.contains(id)).length;
      final List<String> ids = smallest.keys.toList()
        ..sort((a, b) {
          final int byArea = smallest[a]!.compareTo(smallest[b]!);
          if (byArea != 0) return byArea;
          final int byZones = zonesServing(a).compareTo(zonesServing(b));
          return byZones != 0 ? byZones : a.compareTo(b);
        });
      chosen = ids.first;
    }
    final String currency = byId[chosen]!.currency.trim().toUpperCase();
    return currency.isEmpty ? null : (regionId: chosen, currency: currency);
  }

  /// The place ([latitude], [longitude]) is inside the polygon [area]
  /// ((latitude, longitude) points), tested as `Constant.isPointInPolygon`
  /// tests a delivery zone everywhere else in the app (the same crossings).
  static bool inArea(double latitude, double longitude, List<(double, double)> area) {
    int crossings = 0;
    for (int i = 0; i < area.length; i++) {
      final (double lat1, double lng1) = area[i];
      final (double lat2, double lng2) = area[(i + 1) % area.length];
      if (lat1 <= latitude && lat2 > latitude || lat1 > latitude && lat2 <= latitude) {
        final double t = (latitude - lat1) / (lat2 - lat1);
        if (longitude < lng1 + t * (lng2 - lng1)) crossings++;
      }
    }
    return crossings.isOdd;
  }

  /// The area of the polygon [area] ((latitude, longitude) points) in km²:
  /// the shape the app tests a place against ([inArea]: straight edges in
  /// latitude and longitude) on a sphere of 6371 km; 0 under 3 points.
  static double zoneAreaKm2(List<(double, double)> area) {
    if (area.length < 3) return 0;
    const double earthKm = 6371, rad = pi / 180;
    // The area is the integral of cos(latitude) over the shape, so the sum
    // along its edges of sin(latitude) d(longitude), the latitude changing
    // evenly along each edge.
    double sum = 0;
    for (int i = 0; i < area.length; i++) {
      final (double lat1, double lng1) = area[i];
      final (double lat2, double lng2) = area[(i + 1) % area.length];
      final double p1 = lat1 * rad, p2 = lat2 * rad, dl = (lng2 - lng1) * rad;
      sum += (p2 - p1).abs() < 1e-12 ? dl * sin(p1) : dl * (cos(p1) - cos(p2)) / (p2 - p1);
    }
    return (sum * earthKm * earthKm).abs();
  }

  /// [value] as an ISO country code ("cm " -> "CM"); '' unless two letters.
  static String isoCountry(String? value) {
    final String iso = (value ?? '').trim().toUpperCase();
    return RegExp(r'^[A-Z]{2}$').hasMatch(iso) ? iso : '';
  }

  /// A ride has at most this many stop-overs.
  static const int maxStopOvers = 5;

  /// A ride departs at least this long after it is published ...
  static const Duration minLead = Duration(minutes: 30);

  /// ... and at most this long.
  static const Duration maxAhead = Duration(days: 180);

  /// The longest notes.
  static const int maxNotes = 500;

  /// The most bags per passenger.
  static const int maxLuggage = 5;

  /// A road is about this much longer than the straight line between its
  /// ends: the estimate when the route cannot be measured.
  static const double roadFactor = 1.3;

  /// The average speed of the estimate (km/h).
  static const double estimateSpeedKmh = 60;

  /// The road length between [a] and [b] estimated from the straight line
  /// (km, one decimal).
  static double estimatedRoadKm(CpPoint a, CpPoint b) {
    final double km = distanceKm(a, b);
    return km.isFinite ? (km * roadFactor * 10).round() / 10 : 0;
  }

  /// Minutes for [km] at [estimateSpeedKmh].
  static int estimatedMinutes(num km) => (km / estimateSpeedKmh * 60).round();

  /// The suggested price of a seat on a leg of [distanceKm] km (phase 1 2.2:
  /// distance × the vehicle type's price per km), rounded to [currency]'s
  /// unit; null when the distance or the price per km is not known.
  static num? suggestedPrice(num? distanceKm, num pricePerKm, String currency) {
    if (distanceKm == null || distanceKm <= 0 || pricePerKm <= 0) return null;
    return _roundTo(distanceKm * pricePerKm, ReMoney.decimals(currency));
  }

  /// The prices allowed around [suggested]: ± [variationPercent] %, rounded
  /// outwards to [currency]'s unit (never under one unit).
  static ({num min, num max}) priceRange(num suggested, int variationPercent, String currency) {
    final int dec = ReMoney.decimals(currency);
    final num unit = 1 / pow(10, dec);
    final num factor = pow(10, dec);
    final num low = (suggested * (100 - variationPercent) / 100 * factor).floor() / factor;
    final num high = (suggested * (100 + variationPercent) / 100 * factor).ceil() / factor;
    return (min: max(unit, low), max: max(unit, high));
  }

  /// Whether a departure at [at] is less than [hoursBetween] hours from one
  /// of [others] (the customer's other rides, phase 1 2.5).
  static bool tooCloseToOtherRide(DateTime at, Iterable<DateTime> others, int hoursBetween) {
    if (hoursBetween <= 0) return false;
    final Duration gap = Duration(hours: hoursBetween);
    return others.any((o) => at.difference(o).abs() < gap);
  }

  /// The departures a new ride must keep [CpSettings.hoursBetweenRides]
  /// from: the customer's rides that are not cancelled.
  static List<DateTime> otherDepartures(Iterable<CpRide> rides) => [
    for (final CpRide r in rides)
      if (r.status != CpRideStatus.cancelled && r.departureAt != null) r.departureAt!,
  ];

  /// The first problem of [d], null when it can be published. [currency] is
  /// the ride's (whole numbers for XAF, XOF, GNF and RWF); [pricePerKm] the
  /// price per km of the car's vehicle type (0: none, no suggested price);
  /// [otherDepartures] the customer's other rides ([otherDepartures]).
  static CpProblem? rideProblem(
    CpRideDraft d, {
    required DateTime now,
    required String currency,
    CpSettings settings = const CpSettings(),
    num pricePerKm = 0,
    Iterable<DateTime> otherDepartures = const [],
    String regionId = '',
    Map<String, CpItemType> itemTypes = const {},
  }) {
    if (!d.from.located || d.from.name.trim().isEmpty) return const CpProblem("Choose where the ride starts.");
    if (!d.to.located || d.to.name.trim().isEmpty) return const CpProblem("Choose where the ride ends.");
    if (d.stopOvers.length > maxStopOvers) return const CpProblem("A ride has at most 5 stop-overs.");
    if (d.stopOvers.any((p) => !p.located || p.name.trim().isEmpty)) return const CpProblem("Choose each stop-over's place, or remove it.");
    final List<CpPoint> points = d.points;
    for (int i = 1; i < points.length; i++) {
      if (distanceKm(points[i - 1], points[i]) < 1) return const CpProblem("Two places that follow each other are the same.");
    }
    final DateTime? at = d.departureAt;
    if (at == null) return const CpProblem("Choose the departure date and time.");
    if (at.isBefore(now.add(minLead))) return const CpProblem("The departure must be at least 30 minutes from now.");
    if (at.isAfter(now.add(maxAhead))) return const CpProblem("The departure must be within 6 months.");
    if (tooCloseToOtherRide(at, otherDepartures, settings.hoursBetweenRides)) {
      return settings.hoursBetweenRides == 1
          ? const CpProblem("Leave at least 1 hour between the departures of two of your rides.")
          : CpProblem("Leave at least @n hours between the departures of two of your rides.", n: settings.hoursBetweenRides);
    }
    final CpVehicle? car = d.vehicle;
    if (car == null) return const CpProblem("Choose the car of the ride.");
    final int most = min(maxSeats, car.offerableSeats);
    if (most < 1) return const CpProblem("This car has no seat for a passenger.");
    if (d.totalSeats < 1) return const CpProblem("Offer at least 1 seat.");
    if (d.totalSeats > most) return most == 1 ? const CpProblem("This car takes only 1 passenger.") : CpProblem("This car takes at most @n passengers.", n: most);
    if (d.legPrices.length != points.length - 1) return const CpProblem("Enter the price of a seat for each part of the ride.");
    for (int k = 0; k < d.legPrices.length; k++) {
      final num? price = d.legPrices[k];
      if (price == null || price <= 0) return const CpProblem("Enter the price of a seat for each part of the ride.");
      if (!ReMoney.fits(price, ReMoney.decimals(currency))) {
        return ReMoney.isWhole(currency) ? const CpProblem("Prices in this currency are whole numbers.") : const CpProblem("A price has at most 2 decimals.");
      }
      final num? suggested = suggestedPrice(d.legDistance(k), pricePerKm, currency);
      if (suggested != null) {
        final range = priceRange(suggested, settings.priceVariationPercent, currency);
        if (price < range.min || price > range.max) {
          return CpProblem("The price of part @n must be between @min and @max.", n: k + 1, min: range.min, max: range.max, currency: currency.trim().isEmpty ? null : currency, regionId: regionId);
        }
      }
    }
    if (d.luggage < 0 || d.luggage > maxLuggage) return const CpProblem("At most 5 bags per passenger.");
    final CpProblem? parcels = parcelOffersProblem(d.parcelOffers, types: itemTypes, settings: settings.parcel, regionId: regionId, currency: currency);
    if (parcels != null) return parcels;
    if (d.notes.trim().length > maxNotes) return const CpProblem("The notes are too long.");
    return null;
  }

  /// The first problem of the parcel lines [lines] a ride offers in
  /// [regionId] (phase 5 3.1), null when none: parcels allowed in the
  /// section, at most [maxParcelLines] published item types, each with its
  /// room (kg to 0.1, or whole items / bags) and its price per unit in
  /// [currency]'s unit within the type's limits for the region.
  static CpProblem? parcelOffersProblem(List<CpParcelLine> lines, {required Map<String, CpItemType> types, required CpParcelSettings settings, required String regionId, required String currency}) {
    if (lines.isEmpty) return null;
    if (!settings.enabled) return const CpProblem("Parcels are not offered in this section.");
    if (lines.length > maxParcelLines) return const CpProblem("A ride offers at most 10 item types.");
    if ({for (final CpParcelLine l in lines) l.categoryId}.length != lines.length) return const CpProblem("Each item type once.");
    for (final CpParcelLine l in lines) {
      final CpItemType? t = types[l.categoryId];
      if (t == null || !t.publish) return const CpProblem("An item type you chose is no longer offered.");
      final String name = t.title;
      if (l.quantity <= 0) return CpProblem("@name: enter the room you offer.", name: name);
      if (t.countUnit == CpUnit.kg) {
        if (!_tenths(l.quantity) || l.quantity > maxRoomKg) return CpProblem("@name: at most 1000 kg, to 0.1 kg.", name: name);
      } else if (l.quantity != l.quantity.roundToDouble() || l.quantity > maxRoomCount) {
        return CpProblem("@name: a whole number, at most 100.", name: name);
      }
      if (l.price < 0) return CpProblem("@name: enter the price per unit.", name: name);
      if (!ReMoney.fits(l.price, ReMoney.decimals(currency))) {
        return ReMoney.isWhole(currency) ? const CpProblem("Prices in this currency are whole numbers.") : const CpProblem("A price has at most 2 decimals.");
      }
      final ({num? min, num? max}) limits = t.limitsFor(regionId);
      if (!priceWithin(l.price, limits)) {
        final String? cur = currency.trim().isEmpty ? null : currency;
        if (limits.min != null && limits.max != null) return CpProblem("@name: the price must be between @min and @max.", name: name, min: limits.min, max: limits.max, currency: cur, regionId: regionId);
        if (limits.min != null) return CpProblem("@name: the price must be at least @min.", name: name, min: limits.min, currency: cur, regionId: regionId);
        return CpProblem("@name: the price must be at most @max.", name: name, max: limits.max, currency: cur, regionId: regionId);
      }
    }
    return null;
  }

  /// What publishing [d] writes: `carpool_rides/{id}` (phase 1 2.5),
  /// published, without `bookedSeats` (the server's, phase 2 2.4).
  /// `pricePerSeat` is the whole ride (the legs' sum), `distanceKm` the
  /// legs' sum.
  static Map<String, dynamic> newRide({required String id, required CpRideDraft d, required String driverId, required String sectionId, required String regionId, required String currency}) {
    final List<CpPoint> points = d.points;
    final List<Map<String, dynamic>> legs = [
      for (int k = 0; k < points.length - 1; k++) {'from': _point(points[k]), 'to': _point(points[k + 1]), 'distanceKm': d.legDistance(k), 'price': d.legPrices.length > k ? (d.legPrices[k] ?? 0) : 0},
    ];
    final List<num> distances = [for (int k = 0; k < points.length - 1; k++) d.legDistance(k) ?? 0];
    final bool measured = distances.every((x) => x > 0);
    final CpVehicle car = d.vehicle!;
    return {
      'id': id,
      'driverId': driverId,
      'sectionId': sectionId,
      'regionId': regionId,
      'currency': currency.trim().toUpperCase(),
      'from': _point(d.from),
      'stopOvers': [for (final CpPoint p in d.stopOvers) _point(p)],
      'to': _point(d.to),
      'legs': legs,
      'pricePerSeat': [for (final Map<String, dynamic> l in legs) l['price'] as num].fold<num>(0, (a, b) => a + b),
      'distanceKm': measured ? (distances.fold<num>(0, (a, b) => a + b) * 10).round() / 10 : null,
      'durationMin': d.durationMin?.round(),
      'departureAt': Timestamp.fromDate(d.departureAt!),
      'totalSeats': d.totalSeats,
      'womenOnly': d.womenOnly,
      'luggage': d.luggage,
      'notes': d.notes.trim(),
      'vehicleId': car.id,
      'vehicle': car.rideCopy.toJson(),
      // Never parcelBooked nor bookedKg (the server's), and no longer phase
      // 3's parcelSpace (phase 5 2.3).
      if (d.parcelOffers.isNotEmpty) 'parcelOffers': [for (final CpParcelLine l in d.parcelOffers) l.toJson()],
      'status': CpRideStatus.published,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
  }

  static Map<String, dynamic> _point(CpPoint p) => p.toJson();

  static const String _idChars = 'abcdefghijklmnopqrstuvwxyz0123456789';

  static String _newId(String prefix, DateTime now, Random? random) {
    final Random r = random ?? Random.secure();
    final String tail = String.fromCharCodes(List<int>.generate(10, (_) => _idChars.codeUnitAt(r.nextInt(_idChars.length))));
    return '${prefix}_${now.millisecondsSinceEpoch}_$tail';
  }

  /// A ride's id: `cpr_<milliseconds>_<10 lowercase letters / digits>`.
  static String newRideId(DateTime now, [Random? random]) => _newId('cpr', now, random);

  // ---------------------------------------------------------------------------
  // The customer's cars (phase 1 2.4)
  // ---------------------------------------------------------------------------

  /// A car's id: `cpv_<milliseconds>_<10 lowercase letters / digits>`.
  static String newVehicleId(DateTime now, [Random? random]) => _newId('cpv', now, random);

  /// A car carries 1 to 3 photos (phase 6: Poolmate asks for a photo; the
  /// website requires at least one too).
  static const int minCarPhotos = 1;
  static const int maxCarPhotos = 3;

  /// A car has 2 to 9 seats, the driver's included.
  static const int minCarSeats = 2;
  static const int maxCarSeats = 9;

  /// The first problem of the car [v] (its photos: [photoCount]), null when
  /// it can be saved. [typesAvailable] false: the admin has no vehicle type
  /// yet (live today, phase 6 2.1), so the car is saved without one.
  static CpProblem? vehicleProblem(CpVehicle v, {required DateTime now, int? photoCount, bool typesAvailable = true}) {
    if (typesAvailable && v.vehicleTypeId.isEmpty) return const CpProblem("Choose the vehicle type.");
    if (v.makeName.trim().isEmpty) return const CpProblem("Choose the make of the car.");
    if (v.modelName.trim().isEmpty) return const CpProblem("Choose the model of the car.");
    final String plate = v.plateNumber.trim();
    if (plate.isEmpty) return const CpProblem("Enter your car's plate number.");
    if (plate.length > 20) return const CpProblem("The plate number is too long.");
    if (v.color.trim().isEmpty) return const CpProblem("Enter the colour of the car.");
    if (v.color.trim().length > 40) return const CpProblem("The colour is too long.");
    if (v.year != null && (v.year! < 1950 || v.year! > now.year + 1)) return const CpProblem("Enter the year the car was made.");
    if (v.seats < minCarSeats || v.seats > maxCarSeats) return const CpProblem("A car has 2 to 9 seats, the driver's included.");
    final int photos = photoCount ?? v.photos.length;
    if (photos < minCarPhotos) return const CpProblem("Add at least one photo of the car.");
    if (photos > maxCarPhotos) return const CpProblem("At most 3 photos of the car.");
    return null;
  }

  /// What saving [v] writes (`carpool_vehicles/{id}`); [created] keeps the
  /// first save's time.
  static Map<String, dynamic> vehicleWrite(CpVehicle v, {required String userId, required bool created}) => {
    'id': v.id,
    'userId': userId,
    'regionId': v.regionId,
    'vehicleTypeId': v.vehicleTypeId,
    'makeId': v.makeId,
    'makeName': v.makeName.trim(),
    'modelId': v.modelId,
    'modelName': v.modelName.trim(),
    'plateNumber': v.plateNumber.trim().toUpperCase(),
    'color': v.color.trim(),
    'year': v.year,
    'seats': v.seats,
    'photos': v.photos,
    // "website" stays on a car added on spideli.com (phase 6 2.2).
    'source': v.source.isEmpty ? 'app' : v.source,
    if (created) 'createdAt': FieldValue.serverTimestamp(),
    'updatedAt': FieldValue.serverTimestamp(),
  };

  // ---------------------------------------------------------------------------
  // Reviews (phase 1 2.7)
  // ---------------------------------------------------------------------------

  /// One review per booking and person: its id.
  static String reviewId(String bookingId, String fromId) => '${bookingId}_$fromId';

  /// The person [uid] rates on [b]: the driver for its passenger, the
  /// passenger for its driver; '' for anybody else.
  static String reviewTarget(CpBooking b, String uid) {
    if (uid.isEmpty) return '';
    if (b.passengerId == uid) return b.driverId;
    if (b.driverId == uid) return b.passengerId;
    return '';
  }

  /// [uid] may rate the other person of [b] once the ride is done: the
  /// booking completed (the server, with the ride), or accepted on a
  /// completed ride (the server has not run yet).
  static bool canReview(CpBooking b, {required CpRide? ride, required String uid}) =>
      // Reviews are for travelling together: not for parcels (phase 3 asks none).
      !b.isParcel && reviewTarget(b, uid).isNotEmpty && (b.status == CpBookingStatus.completed || (b.status == CpBookingStatus.accepted && ride?.status == CpRideStatus.completed));

  /// The longest comment.
  static const int maxReviewComment = 500;

  /// What a review writes (`carpool_reviews/{id}`).
  static Map<String, dynamic> newReview({required CpBooking b, required String fromId, required int rating, required String comment}) => {
    'id': reviewId(b.id, fromId),
    'rideId': b.rideId,
    'bookingId': b.id,
    'fromId': fromId,
    'toId': reviewTarget(b, fromId),
    'rating': rating.clamp(1, 5),
    'comment': comment.trim(),
    'regionId': b.regionId,
    'createdAt': FieldValue.serverTimestamp(),
  };

  /// What the review adds to the person rated, in the same batch (phase 1
  /// 2.7); `carpoolReviewLast` names the review for the rules.
  static Map<String, dynamic> ratingBump({required String reviewId, required int rating}) => {
    'carpoolReviewSum': FieldValue.increment(rating.clamp(1, 5)),
    'carpoolReviewCount': FieldValue.increment(1),
    'carpoolReviewLast': reviewId,
  };

  // ---------------------------------------------------------------------------
  // The carpool profile and documents (phase 1 2.3, 3.2)
  // ---------------------------------------------------------------------------

  /// The longest bio.
  static const int maxBio = 500;

  /// What saving the profile writes on `users/{uid}`.
  static Map<String, dynamic> profileWrite({required String bio, required Map<String, String> preferences, required String gender}) => {
    'carpoolBio': bio.trim(),
    'carpoolPreferences': CpPreferences.fromJson(preferences),
    if (gender == CpGender.male || gender == CpGender.female) 'gender': gender,
  };

  /// `documents_verify/{uid}.type` of a customer's record (the other apps
  /// write "driver", "vendor", "owner", "provider" or "worker").
  static const String documentHolderType = 'customer';

  /// Where a document stands: `missing` (never sent), `pending`, `approved`
  /// or `rejected`.
  static String docState(CpDocUpload? u) {
    if (u == null || (u.frontImage.isEmpty && u.backImage.isEmpty)) return 'missing';
    if (u.approved) return 'approved';
    if (u.rejected) return 'rejected';
    return 'pending';
  }

  /// `documents_verify/{uid}.documents` with [documentId] sent again (status
  /// `uploaded`, a new review): its entry replaced where it was (its other
  /// keys but the review's dropped), else added at the end; the other
  /// entries untouched.
  static List<Map<String, dynamic>> docUploadsWith(List<Object?> current, {required String documentId, required String frontImage, String backImage = ''}) {
    const Set<String> review = {'rejectReason', 'rejectionReason', 'reason', 'reviewedAt', 'reviewedBy', 'approvedAt', 'approvedBy', 'rejectedAt', 'rejectedBy'};
    final List<Map<String, dynamic>> out = [for (final Object? e in current) e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{}];
    final int i = out.indexWhere((e) => (e['documentId'] ?? '').toString() == documentId);
    final Map<String, dynamic> entry = {
      if (i >= 0) ...Map<String, dynamic>.from(out[i])..removeWhere((k, _) => review.contains(k)),
      'documentId': documentId,
      'frontImage': frontImage,
      'backImage': backImage.isEmpty ? null : backImage,
      'status': 'uploaded',
    };
    if (i >= 0) {
      out[i] = entry;
    } else {
      out.add(entry);
    }
    return out;
  }

  static num _roundTo(num value, int decimals) {
    final num f = pow(10, decimals);
    return (value * f).round() / f;
  }

  static int _compareDates(DateTime? x, DateTime? y) {
    if (x == null && y == null) return 0;
    if (x == null) return 1;
    if (y == null) return -1;
    return x.compareTo(y);
  }
}

/// The carpool lines of the wallet history (phase 2 2.5): their titles in
/// the app's language (the notes are the server's English) and what a tap
/// opens.
abstract final class CpWalletLine {
  static const String seatKey = 'Carpool seat';
  static const String refundKey = 'Carpool seat refunded';
  static const String earningKey = 'Carpool ride earning';
  static const String returnedKey = 'Carpool payment returned: seats no longer available';

  // A parcel's lines (phase 3 2.5).
  static const String parcelKey = 'Carpool parcel';
  static const String parcelRefundKey = 'Carpool parcel refunded';
  static const String parcelEarningKey = 'Carpool parcel earning';
  static const String parcelReturnedKey = 'Carpool payment returned: parcel space no longer available';

  static String _id(WalletTransactionModel l) => (l.id ?? '').trim();
  static String _order(WalletTransactionModel l) => (l.orderId ?? '').trim();
  static String _note(WalletTransactionModel l) => (l.note ?? '').trim().toLowerCase();

  static bool isCarpool(WalletTransactionModel l) =>
      (l.serviceType ?? '').trim().toLowerCase() == carpoolFlag ||
      _order(l).startsWith('cpb_') ||
      _order(l).startsWith('cpc_') ||
      _id(l).startsWith('refund_carpool_') ||
      _id(l).startsWith('earning_carpool_') ||
      _note(l).startsWith('carpool ');

  /// The driver's share of a completed ride.
  static bool isEarning(WalletTransactionModel l) => isCarpool(l) && (_id(l).startsWith('earning_carpool_') || _note(l) == earningKey.toLowerCase() || _note(l) == parcelEarningKey.toLowerCase());

  /// A gateway payment given back: the seats went meanwhile (no booking).
  static bool isReturned(WalletTransactionModel l) =>
      isCarpool(l) && (_order(l).startsWith('cpc_') || (_id(l).startsWith('cpc_') && _id(l).endsWith('_r')) || _note(l).startsWith('carpool payment returned'));

  /// The language key of the line's title, null for any other line.
  static String? titleKey(WalletTransactionModel l) {
    if (!isCarpool(l)) return null;
    final bool parcel = _note(l).contains('parcel');
    if (isEarning(l)) return parcel ? parcelEarningKey : earningKey;
    if (isReturned(l)) return parcel ? parcelReturnedKey : returnedKey;
    if (parcel) return l.isTopup == true ? parcelRefundKey : parcelKey;
    return l.isTopup == true ? refundKey : seatKey;
  }

  /// The booking a line is about ('' for a returned payment: its checkout
  /// is never read by the app).
  static String bookingId(WalletTransactionModel l) => _order(l).startsWith('cpb_') ? _order(l) : '';
}
