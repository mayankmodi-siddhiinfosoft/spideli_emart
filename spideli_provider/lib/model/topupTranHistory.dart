import 'package:cloud_firestore/cloud_firestore.dart';

class TopupTranHistoryModel {
  String userId;
  String paymentMethod;
  num amount;
  bool isTopup;
  String orderId;
  String paymentStatus;
  Timestamp date;
  String id;
  String transactionUser;
  String? serviceType;
  String? note;


  TopupTranHistoryModel({
    required this.amount,
    required this.userId,
    required this.orderId,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.date,
    required this.id,
    required this.isTopup,
    required this.serviceType,
    required this.transactionUser,
    required this.note,
  });

  /// The note of the provider's credit for a client's subscription to one of
  /// their plans (client point 114, APP-SPEC-114 §3.4), written by the
  /// website's server with the subscription's id as `order_id`.
  static const String subscriptionNote = 'Subscription payment';

  /// A credit for a client's subscription, not for a booking: its `order_id`
  /// is a `provider_subscriptions` id (`ps_…`), never a booking to open.
  bool get isSubscriptionPayment => note?.trim() == subscriptionNote || orderId.startsWith('ps_');

  /// [docId]: the line's document id, its `id` when the line has none (the
  /// website's subscription line, `wallet/psc_…_p`, lists no `id` field in
  /// APP-SPEC-114 §3.4; without this it was left out of the history).
  factory TopupTranHistoryModel.fromJson(Map<String, dynamic> parsedJson, {String? docId}) {
    final dynamic amount = parsedJson['amount'];
    return TopupTranHistoryModel(
      amount: amount is num ? amount : num.tryParse('${amount ?? ''}') ?? 0.0,
      id: (parsedJson['id']?.toString() ?? '').isNotEmpty ? parsedJson['id'].toString() : (docId ?? parsedJson['id']),
      isTopup: parsedJson['isTopUp'] == true || parsedJson['isTopUp']?.toString() == 'true',
      date: parsedJson['date'] ?? '',
      orderId: parsedJson['order_id'] ?? '',
      paymentMethod: parsedJson['payment_method'] ?? '',
      paymentStatus: parsedJson['payment_status'] ?? false,
      userId: parsedJson['user_id'],
      serviceType: parsedJson['serviceType'] ?? '',
      transactionUser: parsedJson['transactionUser'],
      note: parsedJson['note'],
    );
  }

  Map<String, dynamic> toJson() {
    Map<String, dynamic> json = {
      'amount': this.amount,
      'id': this.id,
      'date': this.date,
      'isTopUp': this.isTopup,
      'payment_status': this.paymentStatus,
      'order_id': this.orderId,
      'payment_method': this.paymentMethod,
      'user_id': this.userId,
      'transactionUser': this.transactionUser,
      'serviceType': serviceType,
      'note': note,
    };
    return json;
  }
}
