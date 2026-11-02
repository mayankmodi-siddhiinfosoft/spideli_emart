import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/cancellation_fields.dart';
import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/models/tax_model.dart';
import 'package:customer/models/user_model.dart';

class OnProviderOrderModel with CancellationFields {
  String authorID, payment_method;
  UserModel author;
  Timestamp createdAt;
  String? sectionId;
  ProviderServiceModel provider;
  String status;
  ShippingAddress? address;
  String id;
  List<TaxModel>? taxModel;
  Timestamp? scheduleDateTime;
  Timestamp? newScheduleDateTime;
  Timestamp? startTime;
  Timestamp? endTime;
  String? notes;
  String? discount;
  String? discountType;
  String? discountLabel;
  String? couponCode;
  double quantity;
  String? reason;
  String? otp;
  String? adminCommission;
  String? adminCommissionType;
  String? extraCharges;
  String? extraChargesDescription;
  /// Several extra charges (`extraChargesList`); null on an older booking,
  /// whose one charge is [extraCharges] / [extraChargesDescription].
  List<ExtraCharge>? extraChargesList;
  bool? paymentStatus;
  bool? extraPaymentStatus;
  String? workerId;
  String? platformFee;
  List<TaxModel>? platformTax;

  /// The provider's region (spec 18.12). History amounts use its currency.
  String? regionId;

  OnProviderOrderModel({
    this.sectionId = '',
    this.authorID = '',
    this.payment_method = '',
    author,
    createdAt,
    provider,
    this.status = '',
    this.address,
    this.id = '',
    this.taxModel,
    scheduleDateTime,
    this.newScheduleDateTime,
    this.startTime,
    this.endTime,
    this.notes = '',
    this.discount,
    this.discountType,
    this.discountLabel,
    this.couponCode,
    this.quantity = 0.0,
    this.reason,
    this.otp,
    this.adminCommission,
    this.adminCommissionType,
    this.extraCharges = '',
    this.extraChargesDescription = '',
    this.extraChargesList,
    this.paymentStatus,
    this.extraPaymentStatus,
    this.workerId,
    this.platformFee,
    this.platformTax,
    this.regionId,
  }) : author = author ?? UserModel(),
       createdAt = createdAt ?? Timestamp.now(),
       provider = provider ?? ProviderServiceModel(),
       scheduleDateTime = scheduleDateTime ?? Timestamp.now();

  factory OnProviderOrderModel.fromJson(Map<String, dynamic> parsedJson) {
    List<TaxModel>? taxList;
    if (parsedJson['taxSetting'] != null) {
      taxList = <TaxModel>[];
      parsedJson['taxSetting'].forEach((v) {
        taxList!.add(TaxModel.fromJson(v));
      });
    }
    List<TaxModel>? platformTax;
    if (parsedJson['platformTax'] != null) {
      platformTax = <TaxModel>[];
      parsedJson['platformTax'].forEach((v) {
        platformTax!.add(TaxModel.fromJson(v));
      });
    }
    final model = OnProviderOrderModel(
      author: parsedJson.containsKey('author') ? UserModel.fromJson(parsedJson['author']) : UserModel(),
      authorID: parsedJson['authorID'] ?? '',
      address: parsedJson.containsKey('address') ? ShippingAddress.fromJson(parsedJson['address']) : ShippingAddress(),
      createdAt: parsedJson['createdAt'] ?? Timestamp.now(),
      id: parsedJson['id'] ?? '',
      payment_method: parsedJson['payment_method'] ?? '',
      taxModel: taxList,
      sectionId: parsedJson['sectionId'] ?? '',
      status: parsedJson['status'] ?? '',
      provider: parsedJson.containsKey('provider') ? ProviderServiceModel.fromJson(parsedJson['provider']) : ProviderServiceModel(),
      notes: parsedJson['notes'] ?? "",
      scheduleDateTime: parsedJson['scheduleDateTime'] ?? Timestamp.now(),
      newScheduleDateTime: parsedJson['newScheduleDateTime'],
      startTime: parsedJson['startTime'],
      endTime: parsedJson['endTime'],
      discount: parsedJson['discount'] ?? "0.0",
      discountLabel: parsedJson['discountLabel'] ?? "0.0",
      discountType: parsedJson['discountType'] ?? "",
      couponCode: parsedJson['couponCode'] ?? "",
      quantity: double.parse("${parsedJson['quantity'] ?? 0.0}"),
      reason: parsedJson['reason'] ?? '',
      otp: parsedJson['otp'] ?? '',
      adminCommission: parsedJson['adminCommission'] ?? "",
      adminCommissionType: parsedJson['adminCommissionType'] ?? "",
      extraCharges: parsedJson["extraCharges"] ?? "0.0",
      paymentStatus: parsedJson['paymentStatus'],
      extraPaymentStatus: parsedJson['extraPaymentStatus'],
      workerId: parsedJson['workerId'] ?? "",
      extraChargesDescription: parsedJson['extraChargesDescription'] ?? "",
      extraChargesList: ExtraCharge.tryParseList(parsedJson['extraChargesList']),
      platformFee: parsedJson['platformFee'],
      platformTax: platformTax,
      regionId: (parsedJson['regionId'] == null || parsedJson['regionId'].toString().isEmpty) ? null : parsedJson['regionId'].toString(),
    );
    model.readCancellation(parsedJson);
    return model;
  }

  /// This booking's extra charges ([ExtraCharge.ofBooking]).
  List<ExtraCharge> get extraChargeItems =>
      ExtraCharge.ofBooking(list: extraChargesList, legacyAmount: extraCharges, legacyDescription: extraChargesDescription, extraPaymentStatus: extraPaymentStatus);

  double get extraChargesTotal => extraChargeItems.fold(0.0, (total, e) => total + e.amount);

  double get unpaidExtraChargesTotal => extraChargeItems.where((e) => !e.paid).fold(0.0, (total, e) => total + e.amount);

  bool get hasExtraCharges => extraChargeItems.isNotEmpty;

  /// [toJson] less the extra charges, for writing an existing booking back:
  /// the provider and the worker add them (one transaction each) and the
  /// customer pays them ([ExtraCharge.paidFields]). Written back as the
  /// customer loaded them, they dropped a charge added since.
  Map<String, dynamic> toJsonWithoutCharges() => toJson()
    ..remove('extraChargesList')
    ..remove('extraPaymentStatus');

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{
      'address': address?.toJson(),
      'author': author.toJson(),
      'authorID': authorID,
      'payment_method': payment_method,
      'createdAt': createdAt,
      'id': id,
      'status': status,
      'provider': provider.toJson(),
      'sectionId': sectionId,
      "taxSetting": taxModel?.map((v) => v.toJson()).toList(),
      "scheduleDateTime": scheduleDateTime,
      "newScheduleDateTime": newScheduleDateTime,
      "startTime": startTime,
      "endTime": endTime,
      "notes": notes,
      'discount': discount,
      "discountLabel": discountLabel,
      "discountType": discountType,
      "couponCode": couponCode,
      'quantity': quantity,
      'reason': reason,
      'otp': otp,
      "adminCommission": adminCommission,
      "adminCommissionType": adminCommissionType,
      'extraCharges': extraCharges,
      'paymentStatus': paymentStatus,
      'extraPaymentStatus': extraPaymentStatus,
      'workerId': workerId,
      'extraChargesDescription': extraChargesDescription,
      if (extraChargesList != null) 'extraChargesList': extraChargesList!.map((e) => e.toJson()).toList(),
      'platformFee': platformFee,
      'platformTax': platformTax?.map((v) => v.toJson()).toList(),
      if (regionId != null) 'regionId': regionId,
    };
    writeCancellation(data);
    return data;
  }
}

/// One extra charge on a booking (`provider_orders.extraChargesList[]`),
/// added by the worker or the provider during the job:
/// `{ amount, description, addedAt, paid }`. A booking can carry several.
class ExtraCharge {
  final double amount;
  final String description;
  final Timestamp? addedAt;
  final bool paid;

  const ExtraCharge({required this.amount, this.description = '', this.addedAt, this.paid = false});

  ExtraCharge markPaid() => ExtraCharge(amount: amount, description: description, addedAt: addedAt, paid: true);

  /// The same charge: two are never added at the same moment, and an older
  /// booking's carried-over charge has no time.
  bool sameAs(ExtraCharge other) => amount == other.amount && description == other.description && addedAt == other.addedAt;

  Map<String, dynamic> toJson() => {'amount': amount, 'description': description, 'addedAt': addedAt, 'paid': paid};

  static ExtraCharge? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final dynamic a = raw['amount'];
    final double amount = a is num ? a.toDouble() : double.tryParse('${a ?? ''}') ?? 0;
    if (amount <= 0) return null;
    final dynamic at = raw['addedAt'];
    return ExtraCharge(amount: amount, description: (raw['description'] ?? '').toString().trim(), addedAt: at is Timestamp ? at : null, paid: raw['paid'] == true);
  }

  /// Null when the booking has no list (an older booking, read from its
  /// `extraCharges` / `extraChargesDescription` instead).
  static List<ExtraCharge>? tryParseList(dynamic raw) {
    if (raw is! List) return null;
    return raw.map(tryParse).whereType<ExtraCharge>().toList();
  }

  /// A booking's charges: its list when it has one, else its one older
  /// charge (`extraCharges` / `extraChargesDescription`, paid when
  /// `extraPaymentStatus` is true), else none.
  static List<ExtraCharge> ofBooking({List<ExtraCharge>? list, dynamic legacyAmount, dynamic legacyDescription, bool? extraPaymentStatus}) {
    if (list != null) return list;
    final double amount = double.tryParse('${legacyAmount ?? ''}') ?? 0;
    if (amount <= 0) return const <ExtraCharge>[];
    return [ExtraCharge(amount: amount, description: '${legacyDescription ?? ''}'.trim(), paid: extraPaymentStatus == true)];
  }

  /// The fields that add [charge] to a booking stored as [data]: its charges
  /// so far (an older booking's one charge becomes the list's first) followed
  /// by [charge], and `extraPaymentStatus` false - there is something to pay.
  static Map<String, dynamic> addTo(Map<String, dynamic> data, ExtraCharge charge) {
    final List<ExtraCharge> charges = <ExtraCharge>[
      ...ofBooking(
        list: tryParseList(data['extraChargesList']),
        legacyAmount: data['extraCharges'],
        legacyDescription: data['extraChargesDescription'],
        extraPaymentStatus: data['extraPaymentStatus'] == true,
      ),
      charge,
    ];
    return {'extraChargesList': charges.map((e) => e.toJson()).toList(), 'extraPaymentStatus': false};
  }

  /// The fields that mark paid, on a booking stored as [stored] (read in the
  /// payment's transaction), the unpaid charges of [charged] - those in the
  /// amount the customer paid. A charge added since they opened the booking
  /// stays pending, and `extraPaymentStatus` is true only when nothing is
  /// left to pay.
  static Map<String, dynamic> paidFields(Map<String, dynamic> stored, Iterable<ExtraCharge> charged) {
    final List<ExtraCharge>? list = tryParseList(stored['extraChargesList']);
    final List<ExtraCharge> current = ofBooking(
      list: list,
      legacyAmount: stored['extraCharges'],
      legacyDescription: stored['extraChargesDescription'],
      extraPaymentStatus: stored['extraPaymentStatus'] == true,
    );
    // Each charge paid for marks one stored charge, never two.
    final List<ExtraCharge> paying = charged.where((c) => !c.paid).toList();
    bool take(ExtraCharge c) {
      final int i = paying.indexWhere(c.sameAs);
      if (i < 0) return false;
      paying.removeAt(i);
      return true;
    }

    final List<ExtraCharge> after = [for (final ExtraCharge c in current) !c.paid && take(c) ? c.markPaid() : c];
    return {
      if (list != null || after.isNotEmpty) 'extraChargesList': after.map((e) => e.toJson()).toList(),
      'extraPaymentStatus': after.every((e) => e.paid),
    };
  }
}
