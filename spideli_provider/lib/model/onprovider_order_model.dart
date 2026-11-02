import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/model/cancellation_info.dart';
import 'package:spideliprovider/model/address_model.dart';
import 'package:spideliprovider/model/provider_service_model.dart';
import 'package:spideliprovider/model/tax_model.dart';
import 'package:spideliprovider/model/user.dart';

class OnProviderOrderModel {
  String authorID, payment_method;
  User author;
  Timestamp createdAt;
  String? sectionId;
  ProviderServiceModel provider;
  String status;
  AddressModel? address;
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

  /// Cancel-reason contract fields (who cancelled / rejected and why). The
  /// pre-contract [reason] (a customer's cancellation) is kept alongside.
  /// Written back only when known, so a later save never clears them.
  CancellationInfo cancellation;

  /// Region the booking was charged in (`provider_orders.regionId`). Read-only
  /// here: [toJson] never writes it and updates merge, so it is kept.
  String? regionId;

  /// Append-only worker assignment log (spec 10), written with arrayUnion by
  /// [FireStoreUtils.logWorkerAssignment]. Read-only here.
  List<AssignmentLogEntry> assignmentLog;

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
    CancellationInfo? cancellation,
    this.regionId,
    List<AssignmentLogEntry>? assignmentLog,
  })  : cancellation = cancellation ?? CancellationInfo(),
        assignmentLog = assignmentLog ?? const [],
        author = author ?? User(),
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
    return OnProviderOrderModel(
      author: parsedJson.containsKey('author')
          ? User.fromJson(parsedJson['author'])
          : User(),
      authorID: parsedJson['authorID'] ?? '',
      address: parsedJson.containsKey('address')
          ? AddressModel.fromJson(parsedJson['address'])
          : AddressModel(),
      createdAt: parsedJson['createdAt'] ?? Timestamp.now(),
      id: parsedJson['id'] ?? '',
      payment_method: parsedJson['payment_method'] ?? '',
      taxModel: taxList,
      sectionId: parsedJson['sectionId'] ?? '',
      status: parsedJson['status'] ?? '',
      provider: parsedJson.containsKey('provider')
          ? ProviderServiceModel.fromJson(parsedJson['provider'])
          : ProviderServiceModel(),
      notes: parsedJson['notes'] ?? "",
      scheduleDateTime: parsedJson['scheduleDateTime'] ?? Timestamp.now(),
      newScheduleDateTime: parsedJson['newScheduleDateTime'],
      startTime: parsedJson['startTime'],
      endTime: parsedJson['endTime'],
      discount: parsedJson['discount'] ?? "0.0",
      discountLabel: parsedJson['discountLabel'] ?? "0.0",
      discountType: parsedJson['discountType'] ?? "",
      couponCode: parsedJson['couponCode'] ?? "",
      quantity: double.parse("${parsedJson['quantity'] ?? '0.0'}"),
      reason: parsedJson['reason'] ?? '',
      otp: parsedJson['otp'] ?? '',
      adminCommission: parsedJson['adminCommission'] ?? "",
      adminCommissionType: parsedJson['adminCommissionType'] ?? "",
      extraCharges: parsedJson["extraCharges"] ?? "0.0",
      paymentStatus: parsedJson['paymentStatus'],
      extraPaymentStatus: parsedJson['extraPaymentStatus'],
      workerId: parsedJson['workerId'] ?? "",
      cancellation: CancellationInfo.fromJson(parsedJson),
      extraChargesDescription: parsedJson['extraChargesDescription'] ?? "",
      extraChargesList: ExtraCharge.tryParseList(parsedJson['extraChargesList']),
      regionId: (parsedJson['regionId']?.toString().isNotEmpty ?? false) ? parsedJson['regionId'].toString() : null,
      assignmentLog: parsedJson['assignmentLog'] is List
          ? (parsedJson['assignmentLog'] as List).whereType<Map>().map((e) => AssignmentLogEntry.fromJson(Map<String, dynamic>.from(e))).toList()
          : const [],
    );
  }

  /// This booking's extra charges ([ExtraCharge.ofBooking]).
  List<ExtraCharge> get extraChargeItems =>
      ExtraCharge.ofBooking(list: extraChargesList, legacyAmount: extraCharges, legacyDescription: extraChargesDescription, extraPaymentStatus: extraPaymentStatus);

  double get extraChargesTotal => extraChargeItems.fold(0.0, (total, e) => total + e.amount);

  double get unpaidExtraChargesTotal => extraChargeItems.where((e) => !e.paid).fold(0.0, (total, e) => total + e.amount);

  bool get hasExtraCharges => extraChargeItems.isNotEmpty;

  /// [toJson] less the extra charges, for writing a booking back: they are
  /// written only by [FireStoreUtils.addExtraCharge] (one transaction) and
  /// by the customer's payment. Written back as loaded, they dropped a charge
  /// the worker added, or a payment the customer made, since.
  Map<String, dynamic> toJsonWithoutCharges() => toJson()
    ..remove('extraChargesList')
    ..remove('extraPaymentStatus');

  Map<String, dynamic> toJson() {
    return {
      'address': address == null ? null : this.address!.toJson(),
      'author': author.toJson(),
      'authorID': authorID,
      'payment_method': payment_method,
      'createdAt': createdAt,
      'id': id,
      'status': status,
      'provider': provider.toJson(),
      'sectionId': sectionId,
      "taxSetting":
          taxModel != null ? taxModel!.map((v) => v.toJson()).toList() : null,
      "scheduleDateTime": scheduleDateTime,
      "newScheduleDateTime": newScheduleDateTime,
      "startTime": startTime,
      "endTime": endTime,
      "notes": notes,
      'discount': discount,
      "discountLabel": discountLabel,
      "discountType": discountType,
      "couponCode": couponCode,
      'quantity': this.quantity,
      'reason': this.reason,
      'otp': this.otp,
      "adminCommission": adminCommission,
      "adminCommissionType": adminCommissionType,
      'extraCharges': extraCharges,
      'paymentStatus': paymentStatus,
      'extraPaymentStatus': extraPaymentStatus,
      'workerId': workerId,
      ...cancellation.toJson(),
      'extraChargesDescription': extraChargesDescription,
      if (extraChargesList != null) 'extraChargesList': extraChargesList!.map((e) => e.toJson()).toList(),
    };
  }
}

/// One row of `provider_orders.assignmentLog`:
/// `{ workerId, workerName, assignedBy, at, previousWorkerId? }`.
class AssignmentLogEntry {
  final String workerId;
  final String workerName;
  final String assignedBy;
  final Timestamp? at;
  final String? previousWorkerId;

  const AssignmentLogEntry({required this.workerId, required this.workerName, required this.assignedBy, this.at, this.previousWorkerId});

  factory AssignmentLogEntry.fromJson(Map<String, dynamic> json) {
    final String? previous = json['previousWorkerId']?.toString();
    return AssignmentLogEntry(
      workerId: json['workerId']?.toString() ?? '',
      workerName: json['workerName']?.toString() ?? '',
      assignedBy: json['assignedBy']?.toString() ?? '',
      at: json['at'] is Timestamp ? json['at'] : null,
      previousWorkerId: (previous == null || previous.isEmpty) ? null : previous,
    );
  }

  Map<String, dynamic> toJson() => {
        'workerId': workerId,
        'workerName': workerName,
        'assignedBy': assignedBy,
        'at': at ?? Timestamp.now(),
        'previousWorkerId': previousWorkerId,
      };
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
}
