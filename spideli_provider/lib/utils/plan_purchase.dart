import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/sectionModel.dart';
import 'package:spideliprovider/model/subscription_history.dart';
import 'package:spideliprovider/model/subscription_plan_model.dart';
import 'package:spideliprovider/model/topupTranHistory.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';

/// The wallet does not cover what was asked of it. Nothing was written.
class InsufficientBalanceException implements Exception {
  const InsufficientBalanceException();

  @override
  String toString() => 'InsufficientBalanceException';
}

/// One purchase of a platform plan: everything it writes, worked out once,
/// before the payment, so a retry or a late save writes the same (spec F27).
///
/// All of it goes in ONE transaction, the services included: a commit is limited
/// by its size (10 MiB, some 5 000 services), far from what a provider has.
class PlanPurchase {
  /// The note of the wallet line a plan bought from the wallet writes.
  static const String walletNote = 'Subscription amount debit';

  PlanPurchase({required this.plan, required this.section, required this.user, required this.method, required this.amount, required this.serviceIds})
      : id = AttemptIds.of(scopeOf(plan, method, amount), getUuid),
        walletRowId = AttemptIds.of('${scopeOf(plan, method, amount)}#wallet', getUuid);

  static const String scopePrefix = 'plan:';

  static String scopeOf(SubscriptionPlanModel plan, String method, num amount) => '$scopePrefix${plan.id}:$method:$amount';

  /// A purchase paid by a gateway that is still to be saved: nothing is to be
  /// paid again before it is. One the server keeps refusing stops blocking other
  /// plans after a day.
  static bool get paidToSave => TransactionGuard.pending
      .any((p) => p.paid && p.scope.startsWith(scopePrefix) && TransactionGuard.now().difference(p.startedAt) < const Duration(days: 1));

  final SubscriptionPlanModel plan;
  final SectionModel section;
  final User user;

  /// `free`, `wallet` or a gateway's name.
  final String method;
  final num amount;
  final List<String> serviceIds;

  /// `subscription_history/{id}`.
  final String id;
  final String walletRowId;

  String get scope => scopeOf(plan, method, amount);

  bool get byWallet => method == 'wallet';

  bool get byGateway => method != 'wallet' && method != 'free';

  Timestamp? _expiry(Timestamp now) => plan.expiryDay == '-1' ? null : addDayInTimestamp(days: plan.expiryDay, date: now);

  Map<String, dynamic> _plan(Timestamp now) => {...plan.toJson(), 'createdAt': now};

  Map<String, dynamic> serviceFields(Timestamp now) => {
        'subscriptionTotalOrders': plan.orderLimit,
        'subscriptionPlanId': plan.id,
        'subscription_plan': _plan(now),
        'subscriptionExpiryDate': _expiry(now),
      };

  Map<String, dynamic> userFields(Timestamp now) => {
        'section_id': section.id.toString(),
        ...serviceFields(now),
        if (user.adminCommission == null && section.adminCommision != null) 'adminCommission': section.adminCommision!.toJson(),
      };

  Map<String, dynamic> history(Timestamp now) => {
        ...SubscriptionHistoryModel(id: id, createdAt: now, expiryDate: _expiry(now), subscriptionPlan: plan, paymentType: method, userId: user.id).toJson(),
        'subscription_plan': _plan(now),
      };

  Map<String, dynamic> walletRow(Timestamp now) => TopupTranHistoryModel(
        amount: amount,
        orderId: id,
        serviceType: 'ondemand-service',
        id: walletRowId,
        userId: user.id,
        date: now,
        isTopup: false,
        paymentMethod: "wallet",
        paymentStatus: "success",
        transactionUser: "provider",
        note: walletNote,
      ).toJson();

  /// What a payment a gateway already took writes ([TransactionGuard.record]).
  /// The services are set, not updated: an update of one deleted meanwhile would
  /// refuse the whole record.
  List<GuardWrite> paidWrites(Timestamp now, {String? regionId}) => [
        GuardWrite.set('$subscriptionHistory/$id', history(now)),
        for (final String service in serviceIds) GuardWrite.set('$PROVIDERS_SERVICES/$service', {...serviceFields(now), 'regionId': ?regionId}),
        GuardWrite.update('$USERS/${user.id}', userFields(now)),
      ];

  /// The plan on the account in memory, once it is saved.
  void applyTo(User account, Timestamp now) {
    account.sectionId = section.id.toString();
    account.subscriptionPlanId = plan.id;
    plan.createdAt = now;
    account.subscriptionPlan = plan;
    account.subscriptionTotalOrders = plan.orderLimit;
    account.subscriptionExpiryDate = _expiry(now);
    account.adminCommission ??= section.adminCommision;
  }
}
