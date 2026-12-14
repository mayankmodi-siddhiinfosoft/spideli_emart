import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4,
// OF3 c), the data the owner and driver screens read and write: company B's
// routes (`company_routes`), company A's handovers of its parcel orders to
// them (`company_handovers`) and the region's setting
// (`regions/{id}.companyRoutes`). Spideli's server (the company:handovers
// job, every 10 minutes) moves the money: `bookedKg`, the price, the
// commission, `paymentStatus` and every `*At` / `*Reason` field are its own;
// the app only reads them.

abstract final class CrCollections {
  static const String routes = 'company_routes';
  static const String handovers = 'company_handovers';
}

/// `company_routes.status` (spec 2.2).
abstract final class CrRouteStatus {
  static const String published = 'published';
  static const String cancelled = 'cancelled';
  static const String completed = 'completed';
}

/// `company_handovers.status` (spec 2.3).
abstract final class CrHandoverStatus {
  static const String requested = 'requested';
  static const String accepted = 'accepted';
  static const String refused = 'refused';
  static const String cancelled = 'cancelled';
  static const String collected = 'collected';
  static const String delivered = 'delivered';

  /// The server's: A's wallet was too low when B accepted.
  static const String paymentFailed = 'payment_failed';
}

/// `company_handovers.paymentStatus` (server only).
abstract final class CrPayment {
  static const String unpaid = 'unpaid';
  static const String paid = 'paid';
  static const String settled = 'settled';
  static const String refunded = 'refunded';
}

/// A number as any writer stored it (number or numeric text); null when it
/// is none.
num? crNum(Object? v) {
  if (v is num) return v.isFinite ? v : null;
  final num? n = num.tryParse((v ?? '').toString().trim().replaceAll(',', '.'));
  return n != null && n.isFinite ? n : null;
}

String crText(Object? v) => (v ?? '').toString().trim();

DateTime? crTime(Object? v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

/// A place of a route: `{name, latitude, longitude}` (and its address when
/// the picker gave one).
class CrPoint {
  final String name;
  final String address;
  final double latitude;
  final double longitude;

  const CrPoint({required this.name, this.address = '', required this.latitude, required this.longitude});

  /// Null when [json] is no place with a position.
  static CrPoint? fromJson(Object? json) {
    if (json is! Map) return null;
    final num? lat = crNum(json['latitude']);
    final num? lng = crNum(json['longitude']);
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) return null;
    final String name = crText(json['name']);
    final String address = crText(json['address']);
    return CrPoint(name: name.isNotEmpty ? name : address, address: address, latitude: lat.toDouble(), longitude: lng.toDouble());
  }

  Map<String, dynamic> toJson() => {'name': name, if (address.isNotEmpty && address != name) 'address': address, 'latitude': latitude, 'longitude': longitude};

  bool samePlace(CrPoint other) => (latitude - other.latitude).abs() < 1e-6 && (longitude - other.longitude).abs() < 1e-6;
}

/// The region's setting (spec 2.1): `{enabled, commissionType, commission}`.
/// Anything but `enabled: true` is off.
class CrRegionSetting {
  final bool enabled;
  final String commissionType;
  final num commission;

  const CrRegionSetting({this.enabled = false, this.commissionType = 'percentage', this.commission = 0});

  factory CrRegionSetting.fromRegion(Map<String, dynamic>? region) {
    final Object? m = region?['companyRoutes'];
    if (m is! Map) return const CrRegionSetting();
    return CrRegionSetting(enabled: m['enabled'] == true, commissionType: crText(m['commissionType']) == 'fixed' ? 'fixed' : 'percentage', commission: max(0, crNum(m['commission']) ?? 0));
  }
}

/// `company_routes/{id}` (spec 2.2).
class CrRoute {
  final String id;
  final String ownerId;
  final String regionId;
  final String currency;
  final CrPoint? from;
  final CrPoint? to;
  final List<CrPoint> stopOvers;
  final DateTime? departureAt;
  final num capacityKg;
  final num pricePerKg;
  final String notes;
  final String status;

  /// The server's: kg taken by paid handovers.
  final num bookedKg;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CrRoute({
    required this.id,
    this.ownerId = '',
    this.regionId = '',
    this.currency = '',
    this.from,
    this.to,
    this.stopOvers = const [],
    this.departureAt,
    this.capacityKg = 0,
    this.pricePerKg = 0,
    this.notes = '',
    this.status = '',
    this.bookedKg = 0,
    this.createdAt,
    this.updatedAt,
  });

  factory CrRoute.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? stops = json['stopOvers'];
    return CrRoute(
      id: crText(json['id']).isNotEmpty ? crText(json['id']) : (id ?? ''),
      ownerId: crText(json['ownerId']),
      regionId: crText(json['regionId']),
      currency: crText(json['currency']),
      from: CrPoint.fromJson(json['from']),
      to: CrPoint.fromJson(json['to']),
      stopOvers: stops is List ? [for (final Object? s in stops) ?CrPoint.fromJson(s)] : const [],
      departureAt: crTime(json['departureAt']),
      capacityKg: max(0, crNum(json['capacityKg']) ?? 0),
      pricePerKg: max(0, crNum(json['pricePerKg']) ?? 0),
      notes: crText(json['notes']),
      status: crText(json['status']),
      bookedKg: max(0, crNum(json['bookedKg']) ?? 0),
      createdAt: crTime(json['createdAt']),
      updatedAt: crTime(json['updatedAt']),
    );
  }

  /// Start, stop-overs, end.
  List<CrPoint> get points => [?from, ...stopOvers, ?to];

  num get freeKg => max(0, capacityKg - bookedKg);

  bool get isPublished => status == CrRouteStatus.published;

  String get label => '${from?.name ?? '-'} → ${to?.name ?? '-'}';
}

/// `company_handovers/{id}` (spec 2.3).
class CrHandover {
  final String id;
  final String orderId;
  final String routeId;
  final String fromOwnerId;
  final String toOwnerId;
  final num weightKg;
  final String status;

  /// B's driver chosen by B to collect the parcel (an app field beside the
  /// spec's: B "assigns one of its drivers").
  final String assignedDriverId;
  final String collectedByDriverId;
  final DateTime? collectedAt;

  // The server's.
  final num? price;
  final num? pricePerKg;
  final num? total;
  final num? commission;
  final num? commissionRate;
  final num? ownerEarning;
  final String currency;
  final String paymentStatus;
  final String payFailReason;
  final String refuseReason;
  final String refundReason;
  final String refusedBy;
  final DateTime? paidAt;
  final DateTime? settledAt;
  final DateTime? refundedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CrHandover({
    required this.id,
    this.orderId = '',
    this.routeId = '',
    this.fromOwnerId = '',
    this.toOwnerId = '',
    this.weightKg = 0,
    this.status = '',
    this.assignedDriverId = '',
    this.collectedByDriverId = '',
    this.collectedAt,
    this.price,
    this.pricePerKg,
    this.total,
    this.commission,
    this.commissionRate,
    this.ownerEarning,
    this.currency = '',
    this.paymentStatus = '',
    this.payFailReason = '',
    this.refuseReason = '',
    this.refundReason = '',
    this.refusedBy = '',
    this.paidAt,
    this.settledAt,
    this.refundedAt,
    this.createdAt,
    this.updatedAt,
  });

  factory CrHandover.fromJson(Map<String, dynamic> json, {String? id}) => CrHandover(
    id: crText(json['id']).isNotEmpty ? crText(json['id']) : (id ?? ''),
    orderId: crText(json['orderId']),
    routeId: crText(json['routeId']),
    fromOwnerId: crText(json['fromOwnerId']),
    toOwnerId: crText(json['toOwnerId']),
    weightKg: max(0, crNum(json['weightKg']) ?? 0),
    status: crText(json['status']),
    assignedDriverId: crText(json['assignedDriverId']),
    collectedByDriverId: crText(json['collectedByDriverId']),
    collectedAt: crTime(json['collectedAt']),
    price: crNum(json['price']),
    pricePerKg: crNum(json['pricePerKg']),
    total: crNum(json['total']),
    commission: crNum(json['commission']),
    commissionRate: crNum(json['commissionRate']),
    ownerEarning: crNum(json['ownerEarning']),
    currency: crText(json['currency']),
    paymentStatus: crText(json['paymentStatus']),
    payFailReason: crText(json['payFailReason']),
    refuseReason: crText(json['refuseReason']),
    refundReason: crText(json['refundReason']),
    refusedBy: crText(json['refusedBy']),
    paidAt: crTime(json['paidAt']),
    settledAt: crTime(json['settledAt']),
    refundedAt: crTime(json['refundedAt']),
    createdAt: crTime(json['createdAt']),
    updatedAt: crTime(json['updatedAt']),
  );

  /// What A pays: the server's `price` (= `total`).
  num? get amount => price ?? total;

  bool get isPaid => paymentStatus == CrPayment.paid;

  /// Still going: asked, accepted (paid or not yet) or on its way.
  bool get isOpen => status == CrHandoverStatus.requested || status == CrHandoverStatus.accepted || status == CrHandoverStatus.collected;
}
