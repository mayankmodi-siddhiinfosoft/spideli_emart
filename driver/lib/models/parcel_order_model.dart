import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/models/cancellation_info.dart';
import 'package:driver/models/tax_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/models/vendor_model.dart';
import 'package:driver/utils/traffic_bill.dart';

class ParcelOrderModel {
  /// Region the parcel order was charged in, when known.
  String? regionId;
  UserModel? author;
  UserModel? driver;

  LocationInformation? sender;
  Timestamp? senderPickupDateTime;
  String? id;
  String? driverId;

  UserLocation? receiverLatLong;
  bool? paymentCollectByReceiver;
  String? adminCommissionType;
  List<dynamic>? rejectedByDrivers;
  String? adminCommission;
  List<dynamic>? parcelImages;
  String? parcelWeight;
  String? discountType;
  String? discountLabel;
  LocationInformation? receiver;
  String? paymentMethod;
  String? distance;
  Timestamp? createdAt;
  bool? isSchedule;
  String? subTotal;
  Timestamp? triggerDelevery;
  String? status;
  String? parcelType;
  bool? sendToDriver;
  String? sectionId;
  UserLocation? senderLatLong;
  String? authorID;
  String? parcelWeightCharge;
  String? parcelCategoryID;
  String? discount;
  Timestamp? receiverPickupDateTime;
  String? note;
  String? receiverNote;
  String? senderZoneId;
  String? receiverZoneId;
  G? sourcePoint;
  G? destinationPoint;
  List<ParcelStatus>? statusHistory;
  String? platformFee;
  List<TaxModel>? taxSetting;
  List<TaxModel>? platformTax;

  // ── Parcel / mail contract (PARCEL-CONTRACT.md). Read-only in this model:
  // they are NOT written back by toJson(), so the merge writes of the
  // existing eMart flow never touch them. Writes go through
  // ParcelTrackingService as field updates.
  String? shipmentType;
  String? scope;
  Map<String, dynamic>? origin;
  Map<String, dynamic>? destination;
  String? trackingNumber;
  String? qrValue;
  String? pickupMethod;
  String? originPickupPointId;
  String? deliveryMethod;
  String? destinationPickupPointId;
  String? pickupCode;
  String? declaredValue;
  Map<String, dynamic>? dimensions;
  String? contentDescription;
  String? carrierId;
  String? carrierName;
  String? carrierOwnerId;
  bool? quoteRequested;
  num? manualPrice;

  /// How the traffic priced the order (client point 103).
  Map<String, dynamic>? trafficPricing;

  /// The part of the price the traffic added, on its own row of the bill. 0 when
  /// the order records none, and on a price the admin set by hand, which holds
  /// no traffic.
  double get trafficChargeAmount => manualPrice != null ? 0 : TrafficBill.chargeOf(trafficPricing);

  /// Fixed intercity / intercountry tax the customer paid on top of subTotal (platform revenue, never credited).
  num? parcelScopeTax;

  /// Point 54 (BUG-REPORT-01-APP.md §4): the sender paid for the receiver to
  /// be told by SMS (`sendReceiverSms`), and `smsCharge` is that fee
  /// (`regions/{regionId}.parcelSmsFee` at checkout). Part of what the
  /// customer pays, outside VAT, coupons and the driver's credit - like
  /// [parcelScopeTax]. Read-only here.
  bool? sendReceiverSms;
  num? smsCharge;

  /// The receiver-SMS fee in the order total: 0 unless opted in.
  double get smsChargeAmount => sendReceiverSms == true ? (smsCharge ?? 0).toDouble() : 0;

  /// Full priceBreakdown map saved by the customer app/admin.
  Map<String, dynamic>? priceBreakdown;

  /// `priceBreakdown.options`: the door / pickup-point charges (pickupCharge +
  /// deliveryCharge, app-spec-parcel-pricing step 5), charged on top of
  /// subTotal. 0 when absent, not a number or negative.
  double get optionsAmount {
    final dynamic opt = priceBreakdown?['options'];
    final double? d = opt is num ? opt.toDouble() : double.tryParse(opt?.toString().trim() ?? '');
    return d == null || !d.isFinite || d < 0 ? 0.0 : d;
  }

  /// `priceBreakdown.commission`: the parcel section's commission the customer
  /// app added to the delivery company's price (`settings/ParcelPricing.
  /// commissionAsExtra`), inside [subTotal] but never taxed. 0 when it was not
  /// charged as an extra, absent, not a number or negative.
  double get extraCommission {
    final dynamic c = priceBreakdown?['commission'];
    final double? d = c is num ? c.toDouble() : double.tryParse(c?.toString().trim() ?? '');
    return d == null || !d.isFinite || d < 0 ? 0.0 : d;
  }

  /// `priceBreakdown.pickupCharge`: collection from the sender's home, or
  /// drop-off at a pickup point. 0 when absent, not a number or negative.
  double get pickupChargeAmount => _breakdownAmount('pickupCharge');

  /// `priceBreakdown.deliveryCharge`: delivery to the receiver's door, or
  /// collection at a pickup point. 0 when absent, not a number or negative.
  double get deliveryChargeAmount => _breakdownAmount('deliveryCharge');

  double _breakdownAmount(String key) {
    final dynamic v = priceBreakdown?[key];
    final double? d = v is num ? v.toDouble() : double.tryParse(v?.toString().trim() ?? '');
    return d == null || !d.isFinite || d < 0 ? 0.0 : d;
  }

  /// `priceBreakdown.total`: what the customer's checkout charged (written
  /// by the customer app when the order is placed or a quote is paid, the
  /// receiver-SMS fee included). Null when absent or not a number. Read-only
  /// here (never written back by toJson()); `ParcelAmounts` reconciles its
  /// lines with it.
  num? chargedTotal;

  /// The receiver as flat fields (app-spec-parcel-sms.md, "parcel_orders -
  /// new fields"): the name, the national number (digits, no country code)
  /// and the dialling code ("+237") apart. Written at creation by the
  /// customer app / website next to the [receiver] map; a panel-created order
  /// may carry only these. Read-only here, like [sendReceiverSms]: never
  /// written back by toJson(), and neither are the server-owned `smsSent` /
  /// `smsOptOut` (not modelled at all).
  String? receiverName;
  String? receiverPhone;
  String? receiverCountryCode;

  /// The receiver's name for display: the flat field, else the map's.
  String get receiverNameDisplay {
    final String flat = (receiverName ?? '').trim();
    return flat.isNotEmpty ? flat : (receiver?.name ?? '').trim();
  }

  /// The receiver's phone for display: "+237 677123456" from the flat fields
  /// when both are there, else the map's own text ("(+237) 677123456"), else
  /// the bare flat number.
  String get receiverPhoneDisplay {
    final String phone = (receiverPhone ?? '').trim();
    final String code = (receiverCountryCode ?? '').trim();
    if (phone.isNotEmpty && code.isNotEmpty) return '$code $phone';
    final String mapPhone = (receiver?.phone ?? '').trim();
    if (mapPhone.isNotEmpty) return mapPhone;
    return phone;
  }

  /// [receiverPhoneDisplay] as a number to dial: digits only, keeping a
  /// leading "+" ("(+237) 677 12 34 56" -> "+237677123456"). '' when none.
  String get receiverDialNumber {
    final String shown = receiverPhoneDisplay;
    final String digits = shown.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    return shown.contains('+') ? '+$digits' : digits;
  }

  /// Set once every wallet movement of the completion is done
  /// (`ParcelCompletionRules`): the earnings were paid.
  bool? driverCredited;

  /// Set by the completion claim with `Order Completed`, cleared once the
  /// earnings are credited: true = completed but the earnings are still owed.
  bool? creditPending;
  String? parcelStatus;
  List<ParcelTrackingEvent> trackingEvents = [];
  Map<String, dynamic>? deliveryProof;

  /// The parcel's weight in kg as the customer app writes it (`weightKg`).
  /// Read-only here, like the contract fields.
  num? weightKg;

  /// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4
  /// 2.4), the server's: the paid handover of this order and the carrying
  /// company (B). Read-only: no app writes them.
  String? companyHandoverId;
  String? handedOverToOwnerId;

  /// Handed over to another company, paid: that company's drivers deliver it.
  bool get isHandedOver => (handedOverToOwnerId ?? '').trim().isNotEmpty;

  /// The company that handed the order over (its earnings stay its own), or
  /// null when the order was not handed over.
  String? get handedOverFromOwnerId => isHandedOver && (carrierOwnerId ?? '').trim().isNotEmpty ? carrierOwnerId!.trim() : null;

  /// Cancel-reason contract fields (`cancelReason`, `cancelledBy`, ...) and
  /// the drivers' `driverRejections`; written back only when known.
  CancellationInfo cancellation = CancellationInfo();

  ParcelOrderModel({
    this.author,
    this.sender,
    this.senderPickupDateTime,
    this.id,
    this.driverId,
    this.receiverLatLong,
    this.paymentCollectByReceiver,
    this.adminCommissionType,
    this.rejectedByDrivers,
    this.adminCommission,
    this.parcelImages,
    this.parcelWeight,
    this.discountType,
    this.discountLabel,
    this.receiver,
    this.paymentMethod,
    this.distance,
    this.createdAt,
    this.isSchedule,
    this.subTotal,
    this.triggerDelevery,
    this.status,
    this.parcelType,
    this.sendToDriver,
    this.sectionId,
    this.senderLatLong,
    this.authorID,
    this.parcelWeightCharge,
    this.parcelCategoryID,
    this.discount,
    this.receiverPickupDateTime,
    this.note,
    this.receiverNote,
    this.senderZoneId,
    this.sourcePoint,
    this.destinationPoint,
    this.receiverZoneId,
    this.driver,
    this.statusHistory,
    this.platformFee,
    this.taxSetting,
    this.platformTax,
  });

  ParcelOrderModel.fromJson(Map<String, dynamic> json) {
    author = json['author'] != null ? UserModel.fromJson(json['author']) : null;
    driver = json['driver'] != null ? UserModel.fromJson(json['driver']) : null;
    sender = json['sender'] != null ? LocationInformation.fromJson(json['sender']) : null;
    senderPickupDateTime = json['senderPickupDateTime'];
    id = json['id'];
    driverId = json['driverId'];
    receiverLatLong = json['receiverLatLong'] != null ? UserLocation.fromJson(json['receiverLatLong']) : null;
    paymentCollectByReceiver = json['paymentCollectByReceiver'];
    adminCommissionType = json['adminCommissionType'];
    rejectedByDrivers = json['rejectedByDrivers'] ?? [];
    adminCommission = json['adminCommission'];
    parcelImages = json['parcelImages'] ?? [];
    parcelWeight = json['parcelWeight'];
    discountType = json['discountType'];
    discountLabel = json['discountLabel'];
    receiver = json['receiver'] != null ? LocationInformation.fromJson(json['receiver']) : null;
    paymentMethod = json['payment_method'];
    distance = json['distance'];
    createdAt = json['createdAt'];
    isSchedule = json['isSchedule'];
    subTotal = json['subTotal'];
    triggerDelevery = json['trigger_delevery'];
    status = json['status'];
    parcelType = json['parcelType'];
    sendToDriver = json['sendToDriver'];
    sectionId = json['sectionId'];
    senderLatLong = json['senderLatLong'] != null ? UserLocation.fromJson(json['senderLatLong']) : null;
    authorID = json['authorID'];
    parcelWeightCharge = json['parcelWeightCharge'];
    parcelCategoryID = json['parcelCategoryID'];
    discount = json['discount'];
    receiverPickupDateTime = json['receiverPickupDateTime'];
    note = json['note'];
    senderZoneId = json['senderZoneId'];
    receiverZoneId = json['receiverZoneId'];
    receiverNote = json['receiverNote'];
    sourcePoint = json['sourcePoint'] != null ? G.fromJson(json['sourcePoint']) : null;
    destinationPoint = json['destinationPoint'] != null ? G.fromJson(json['destinationPoint']) : null;
    platformFee = json['platformFee'];
    if (json['taxSetting'] != null) {
      taxSetting = <TaxModel>[];
      json['taxSetting'].forEach((v) {
        taxSetting!.add(TaxModel.fromJson(v));
      });
    }
    if (json['platformTax'] != null) {
      platformTax = <TaxModel>[];
      json['platformTax'].forEach((v) {
        platformTax!.add(TaxModel.fromJson(v));
      });
    }
    regionId = json['regionId']?.toString();

    String? str(dynamic v) => v?.toString();
    Map<String, dynamic>? map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : null;
    shipmentType = str(json['shipmentType']);
    scope = str(json['scope']);
    origin = map(json['origin']);
    destination = map(json['destination']);
    trackingNumber = str(json['trackingNumber']);
    qrValue = str(json['qrValue']);
    pickupMethod = str(json['pickupMethod']);
    originPickupPointId = str(json['originPickupPointId']);
    deliveryMethod = str(json['deliveryMethod']);
    destinationPickupPointId = str(json['destinationPickupPointId']);
    pickupCode = str(json['pickupCode']);
    declaredValue = str(json['declaredValue']);
    dimensions = map(json['dimensions']);
    contentDescription = str(json['contentDescription']);
    carrierId = str(json['carrierId']);
    carrierName = str(json['carrierName']);
    carrierOwnerId = str(json['carrierOwnerId']) ?? str(json['companyOwnerId']);
    quoteRequested = json['quoteRequested'] is bool ? json['quoteRequested'] as bool : null;
    manualPrice = json['manualPrice'] is num ? json['manualPrice'] as num : num.tryParse('${json['manualPrice']}');
    parcelScopeTax = json['parcelScopeTax'] is num ? json['parcelScopeTax'] as num : num.tryParse('${json['parcelScopeTax']}');
    sendReceiverSms = json['sendReceiverSms'] is bool ? json['sendReceiverSms'] as bool : null;
    smsCharge = json['smsCharge'] is num ? json['smsCharge'] as num : num.tryParse('${json['smsCharge']}');
    trafficPricing = json['trafficPricing'] is Map ? Map<String, dynamic>.from(json['trafficPricing'] as Map) : null;
    final dynamic breakdown = json['priceBreakdown'];
    priceBreakdown = breakdown is Map ? Map<String, dynamic>.from(breakdown) : null;
    final dynamic charged = breakdown is Map ? breakdown['total'] : null;
    chargedTotal = charged is num ? charged : num.tryParse('${charged ?? ''}'.trim());
    receiverName = str(json['receiverName']);
    receiverPhone = str(json['receiverPhone']);
    receiverCountryCode = str(json['receiverCountryCode']);
    driverCredited = json['driverCredited'] == true;
    weightKg = json['weightKg'] is num ? json['weightKg'] as num : num.tryParse('${json['weightKg'] ?? ''}'.trim());
    companyHandoverId = str(json['companyHandoverId']);
    handedOverToOwnerId = str(json['handedOverToOwnerId']);
    creditPending = json['creditPending'] == true;
    parcelStatus = str(json['parcelStatus']);
    deliveryProof = map(json['deliveryProof']);
    trackingEvents = [];
    if (json['trackingEvents'] is List) {
      for (final e in json['trackingEvents'] as List) {
        if (e is Map) trackingEvents.add(ParcelTrackingEvent.fromMap(Map<String, dynamic>.from(e)));
      }
    }
    cancellation = CancellationInfo.fromJson(json);
  }

  /// The date an order card shows: when it was booked for a scheduled
  /// parcel, else its pickup time (else when it was booked). Null when the
  /// record has neither (a website / panel order may not): never a `!` crash.
  Timestamp? get orderDateStamp => isSchedule == true ? (createdAt ?? senderPickupDateTime) : (senderPickupDateTime ?? createdAt);

  /// True when the order was created with the parcel/mail contract fields.
  bool get hasTrackingContract => parcelStatus != null || trackingNumber != null || qrValue != null;

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    if (author != null) {
      data['author'] = author!.toJson();
    }
    if (driver != null) {
      data['driver'] = driver!.toJson();
    }
    if (sender != null) {
      data['sender'] = sender!.toJson();
    }
    data['senderPickupDateTime'] = senderPickupDateTime;
    data['id'] = id;
    if (receiverLatLong != null) {
      data['receiverLatLong'] = receiverLatLong!.toJson();
    }
    data['paymentCollectByReceiver'] = paymentCollectByReceiver;
    data['driverId'] = driverId;
    data['adminCommissionType'] = adminCommissionType;
    data['rejectedByDrivers'] = rejectedByDrivers;
    data['adminCommission'] = adminCommission;
    data['parcelImages'] = parcelImages;
    data['parcelWeight'] = parcelWeight;
    data['discountType'] = discountType;
    data['discountLabel'] = discountLabel;
    if (receiver != null) {
      data['receiver'] = receiver!.toJson();
    }
    data['payment_method'] = paymentMethod;
    data['distance'] = distance;
    data['createdAt'] = createdAt;
    data['isSchedule'] = isSchedule;
    data['subTotal'] = subTotal;
    data['trigger_delevery'] = triggerDelevery;
    data['status'] = status;
    data['parcelType'] = parcelType;
    data['sendToDriver'] = sendToDriver;
    data['sectionId'] = sectionId;
    if (senderLatLong != null) {
      data['senderLatLong'] = senderLatLong!.toJson();
    }
    if (sourcePoint != null) {
      data['sourcePoint'] = sourcePoint!.toJson();
    }
    if (destinationPoint != null) {
      data['destinationPoint'] = destinationPoint!.toJson();
    }
    data['authorID'] = authorID;
    data['parcelWeightCharge'] = parcelWeightCharge;
    data['parcelCategoryID'] = parcelCategoryID;
    data['discount'] = discount;
    data['receiverPickupDateTime'] = receiverPickupDateTime;
    data['note'] = note;
    data['senderZoneId'] = senderZoneId;
    data['receiverZoneId'] = receiverZoneId;
    data['receiverNote'] = receiverNote;
    data['platformFee'] = platformFee;
    if (taxSetting != null) {
      data['taxSetting'] = taxSetting!.map((v) => v.toJson()).toList();
    }
    if (platformTax != null) {
      data['platformTax'] = platformTax!.map((v) => v.toJson()).toList();
    }
    if (regionId != null && regionId!.isNotEmpty) data['regionId'] = regionId;
    data.addAll(cancellation.toJson());

    return data;
  }
}

class LocationInformation {
  String? address;
  String? name;
  String? phone;
  String? email;

  LocationInformation({this.address, this.name, this.phone, this.email});

  LocationInformation.fromJson(Map<String, dynamic> json) {
    address = json['address'];
    name = json['name'];
    phone = json['phone'];
    email = json['email']?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['address'] = address;
    data['name'] = name;
    data['phone'] = phone;
    if (email != null) data['email'] = email;
    return data;
  }
}

class ParcelStatus {
  final String? status;
  final DateTime? time;

  ParcelStatus({this.status, this.time});

  factory ParcelStatus.fromMap(Map<String, dynamic> map) {
    return ParcelStatus(status: map['status'] as String?, time: map['time'] != null ? (map['time'] as Timestamp).toDate() : null);
  }

  Map<String, dynamic> toMap() {
    return {'status': status, 'time': time != null ? Timestamp.fromDate(time!) : null};
  }
}

/// One entry of `parcel_orders.trackingEvents` (append-only, newest last).
class ParcelTrackingEvent {
  final String? status;
  final Timestamp? at;
  final String? by;
  final String? role;
  final String? pickupPointId;
  final String? note;
  final num? lat;
  final num? lng;

  ParcelTrackingEvent({this.status, this.at, this.by, this.role, this.pickupPointId, this.note, this.lat, this.lng});

  factory ParcelTrackingEvent.fromMap(Map<String, dynamic> map) {
    return ParcelTrackingEvent(
      status: map['status']?.toString(),
      at: map['at'] is Timestamp ? map['at'] as Timestamp : null,
      by: map['by']?.toString(),
      role: map['role']?.toString(),
      pickupPointId: map['pickupPointId']?.toString(),
      note: map['note']?.toString(),
      lat: map['lat'] is num ? map['lat'] as num : null,
      lng: map['lng'] is num ? map['lng'] as num : null,
    );
  }
}
