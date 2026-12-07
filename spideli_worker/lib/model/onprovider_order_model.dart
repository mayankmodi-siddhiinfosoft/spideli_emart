import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliworker/model/cancellation_info.dart';
import 'package:spideliworker/model/address_model.dart';
import 'package:spideliworker/model/provider_service_model.dart';
import 'package:spideliworker/model/tax_model.dart';
import 'package:spideliworker/model/user.dart';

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

  // Additive, READ ONLY here (never in toJson, so a save cannot erase them):
  // `regionId` = the provider's region (spec 18.12); `completionPhotos` =
  // photo URLs the worker attached when completing the job (written by a
  // targeted update, FireStoreUtils.completeBooking).
  String? regionId;
  List<String> completionPhotos;
  // `completionSignature` = PNG URL of the customer's signature (optional).
  String? completionSignature;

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
    this.quantity = 0,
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
    this.completionPhotos = const [],
    this.completionSignature,
  })  : cancellation = cancellation ?? CancellationInfo(),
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
    final OnProviderOrderModel model = OnProviderOrderModel(
      author: parsedJson.containsKey('author') ? User.fromJson(parsedJson['author']) : User(),
      authorID: parsedJson['authorID'] ?? '',
      address: parsedJson.containsKey('address') ? AddressModel.fromJson(parsedJson['address']) : AddressModel(),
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
      quantity: double.parse(parsedJson['quantity'].toString()),
      reason: parsedJson['reason'] ?? '',
      otp: parsedJson['otp'] ?? '',
      adminCommission: parsedJson['adminCommission'] ?? "",
      adminCommissionType: parsedJson['adminCommissionType'] ?? "",
      extraCharges: parsedJson["extraCharges"] ?? "0.0",
      extraChargesDescription: parsedJson["extraChargesDescription"] ?? "",
      extraChargesList: ExtraCharge.tryParseList(parsedJson['extraChargesList']),
      paymentStatus: parsedJson['paymentStatus'],
      extraPaymentStatus: parsedJson['extraPaymentStatus'],
      workerId: parsedJson['workerId'] ?? "",
      cancellation: CancellationInfo.fromJson(parsedJson),
      regionId: (parsedJson['regionId']?.toString().isNotEmpty == true) ? parsedJson['regionId'].toString() : null,
      completionSignature: (parsedJson['completionSignature'] ?? '').toString().isEmpty ? null : parsedJson['completionSignature'].toString(),
      completionPhotos: parsedJson['completionPhotos'] is List ? (parsedJson['completionPhotos'] as List).map((e) => e.toString()).toList() : const [],
    );
    model.stored = parsedJson;
    return model;
  }

  /// The customer's uid (F33 badge): `authorID`, else the saved author's id.
  String get customerId => authorID.trim().isNotEmpty ? authorID.trim() : author.id.trim();

  /// The document as read. The task job and commission fields are read from it
  /// and never written back through this model: their own writes keep them.
  Map<String, dynamic> stored = const {};

  /// A job over several days, made of tasks (client point 88).
  bool get hasTasks => TaskJob.isTaskJob(stored);

  int get tasksDone => TaskJob.count(stored[TaskJob.tasksDone]);

  int get tasksCount => TaskJob.count(stored[TaskJob.tasksCount]);

  /// The tasks' total, added to the service's price and paid separately.
  double get tasksTotal => TaskJob.number(stored[TaskJob.tasksTotal]);

  double get tasksPaid => TaskJob.number(stored[TaskJob.tasksPaid]);

  /// The service's price by quantity, before tax and discount.
  double get jobPrice {
    final String offer = provider.disPrice ?? '';
    return (double.tryParse(offer == '' || offer == '0' ? provider.price.toString() : offer) ?? 0) * quantity;
  }

  /// This booking's extra charges ([ExtraCharge.ofBooking]).
  List<ExtraCharge> get extraChargeItems =>
      ExtraCharge.ofBooking(list: extraChargesList, legacyAmount: extraCharges, legacyDescription: extraChargesDescription, extraPaymentStatus: extraPaymentStatus);

  double get extraChargesTotal => extraChargeItems.fold(0.0, (total, e) => total + e.amount);

  double get unpaidExtraChargesTotal => extraChargeItems.where((e) => !e.paid).fold(0.0, (total, e) => total + e.amount);

  bool get hasExtraCharges => extraChargeItems.isNotEmpty;

  Map<String, dynamic> toJson() {
    return {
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
      'extraChargesDescription': extraChargesDescription,
      if (extraChargesList != null) 'extraChargesList': extraChargesList!.map((e) => e.toJson()).toList(),
      'paymentStatus': paymentStatus,
      'extraPaymentStatus': extraPaymentStatus,
      'workerId': workerId,
      ...cancellation.toJson(),
    };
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

  /// On the booking: the proof that attempt [id] (its `addedAt` in microseconds)
  /// added its charge, after a lost connection (spec F27). One field per attempt,
  /// so another charge never hides it; removed by a later charge after two days.
  static String proofField(String id) => '$_proofPrefix$id';

  static const String _proofPrefix = 'extraChargeDone_';

  static Map<String, dynamic> _withoutOldProofs(Map<String, dynamic> data) {
    final int oldest = DateTime.now().subtract(const Duration(days: 2)).microsecondsSinceEpoch;
    return {
      for (final String key in data.keys)
        if (key.startsWith(_proofPrefix) && (int.tryParse(key.substring(_proofPrefix.length)) ?? oldest) < oldest) key: FieldValue.delete(),
    };
  }

  /// [addTo] and its proof.
  static Map<String, dynamic> addOnce(Map<String, dynamic> data, ExtraCharge charge, String id) => {...addTo(data, charge), ..._withoutOldProofs(data), proofField(id): true};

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
}
