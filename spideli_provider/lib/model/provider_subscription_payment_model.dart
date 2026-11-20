import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/model/provider_subscription_plan_model.dart';

/// What a client paid for one of the provider's plans (client point 114,
/// APP-SPEC-114 §3.3): `provider_subscription_payments/{id}`, written only by
/// the website's server, with the commission and the provider's earning as
/// they were computed then. Read-only in this app; the figures are shown as
/// stored, never recomputed.
class ProviderSubscriptionPaymentModel {
  static const String collection = 'provider_subscription_payments';

  String id;
  String subscriptionId;
  String planId;
  String providerId;
  String customerId;
  String planTitle;

  /// What the client paid (the plan's price).
  double amount;

  /// The platform's cut, taken out of [amount].
  double adminCommission;
  String adminCommissionType;

  /// `amount − adminCommission`, as stored; null when the payment has none.
  double? providerEarning;

  /// True once [providerEarning] was added to the provider's wallet.
  bool walletCredited;

  /// "wallet", "mycoolpay", "mypvit", "sebpay_cm", "sebpay_gn" or "pispi".
  String paymentMethod;
  String status;
  String regionId;
  Timestamp? createdAt;

  ProviderSubscriptionPaymentModel({
    this.id = '',
    this.subscriptionId = '',
    this.planId = '',
    this.providerId = '',
    this.customerId = '',
    this.planTitle = '',
    this.amount = 0,
    this.adminCommission = 0,
    this.adminCommissionType = '',
    this.providerEarning,
    this.walletCredited = false,
    this.paymentMethod = '',
    this.status = '',
    this.regionId = '',
    this.createdAt,
  });

  factory ProviderSubscriptionPaymentModel.fromJson(Map<String, dynamic> json, {String? docId}) {
    String text(String key) => json[key] == null ? '' : json[key].toString();
    double? number(String key) {
      final dynamic value = json[key];
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString().trim() ?? '');
    }

    final String id = text('id');
    return ProviderSubscriptionPaymentModel(
      id: id.isNotEmpty ? id : (docId ?? ''),
      subscriptionId: text('subscriptionId'),
      planId: text('planId'),
      providerId: text('providerId'),
      customerId: text('customerId'),
      planTitle: text('planTitle'),
      amount: number('amount') ?? 0,
      adminCommission: number('adminCommission') ?? 0,
      adminCommissionType: text('adminCommissionType'),
      providerEarning: number('providerEarning'),
      walletCredited: json['walletCredited'] == true || json['walletCredited']?.toString() == 'true',
      // `payment_method` is the stored name; camelCase is tolerated on read.
      paymentMethod: json['payment_method'] != null ? text('payment_method') : text('paymentMethod'),
      status: text('status'),
      regionId: text('regionId'),
      createdAt: subscriptionTimestamp(json['createdAt']),
    );
  }

  /// What the provider earned: the stored `providerEarning`; a payment
  /// written without one counts as the amount less the commission.
  double get earning => providerEarning ?? (amount - adminCommission);
}
