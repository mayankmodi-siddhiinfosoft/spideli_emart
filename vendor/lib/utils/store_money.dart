import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/subscription_history.dart';
import 'package:vendor/models/subscription_plan_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/wallet_transaction_model.dart';
import 'package:vendor/models/withdrawal_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/transaction_guard.dart';

/// Thrown inside a transaction when a debit would take the store's balance
/// below zero.
class InsufficientStoreFunds implements Exception {
  const InsufficientStoreFunds();
}

/// A store's earnings inside one transaction.
///
/// A vendor account can own several stores, and each store keeps its own
/// balance at `vendors/{vendorId}.wallet_amount` — the store panel caps
/// withdrawals at it. The owner's account total at
/// `users/{ownerId}.wallet_amount` moves too, by the same amount, as both
/// panels do. A missing or string-typed balance (older panel writes stored
/// `toFixed()` output) reads as its numeric value, or 0.
class VendorWallets {
  final DocumentReference<Map<String, dynamic>> _ownerRef;
  final DocumentReference<Map<String, dynamic>>? _storeRef;
  final Map<String, dynamic>? owner;
  final Map<String, dynamic>? store;

  VendorWallets._(this._ownerRef, this._storeRef, this.owner, this.store);

  static num parse(dynamic value) => num.tryParse(value?.toString() ?? '') ?? 0;

  /// [vendorId] is empty for a vendor who has no store yet.
  static Future<VendorWallets> read(Transaction t, {required String vendorId, required String ownerId}) async {
    final FirebaseFirestore db = FireStoreUtils.fireStore;
    final ownerRef = db.collection(CollectionName.users).doc(ownerId);
    final storeRef = vendorId.isEmpty ? null : db.collection(CollectionName.vendors).doc(vendorId);
    final owner = await t.get(ownerRef);
    final store = storeRef == null ? null : await t.get(storeRef);
    return VendorWallets._(ownerRef, storeRef, owner.data(), store?.data());
  }

  num get ownerBalance => parse(owner?['wallet_amount']);
  num get storeBalance => parse(store?['wallet_amount']);

  /// Credits (or debits, when negative) both by [amount], with the other
  /// fields that go with it. Returns the owner's new account total, null when
  /// there is no such account. [totals]: the balances this transaction has
  /// already changed, by document path.
  num? move(Transaction t, num amount, {Map<String, dynamic> ownerFields = const {}, Map<String, dynamic> storeFields = const {}, Map<String, num>? totals}) {
    num? total;
    if (owner != null) {
      total = (totals?[_ownerRef.path] ?? ownerBalance) + amount;
      totals?[_ownerRef.path] = total;
      t.update(_ownerRef, {'wallet_amount': total, ...ownerFields});
    }
    if (_storeRef != null && store != null) {
      t.update(_storeRef, {'wallet_amount': storeBalance + amount, ...storeFields});
    }
    return total;
  }

  /// Only the fields, no money.
  void setFields(Transaction t, {required Map<String, dynamic> ownerFields, required Map<String, dynamic> storeFields}) {
    if (ownerFields.isNotEmpty) {
      owner != null ? t.update(_ownerRef, ownerFields) : t.set(_ownerRef, ownerFields, SetOptions(merge: true));
    }
    if (_storeRef != null && store != null && storeFields.isNotEmpty) t.update(_storeRef, storeFields);
  }

  /// Keeps the signed-in user's copy in step, so a later full save of it does
  /// not write the old balance back.
  static void keepCopy(String ownerId, num? total) {
    if (total != null && Constant.userModel?.id == ownerId) Constant.userModel!.walletAmount = total;
  }
}

/// A store's payout request.
abstract final class StoreWithdrawal {
  static String scope({required String vendorId, required num amount, required String? method}) => 'withdraw:$vendorId:$amount:$method';

  /// Takes the amount out of the store's balance and creates the request, or
  /// does nothing at all: one transaction, the balance checked inside it.
  /// Throws [InsufficientStoreFunds], or what [TransactionGuard.run] throws.
  static Future<void> request(WithdrawalModel payout, {required num amount, required String vendorId, required String ownerId, Future<void> Function()? onLate}) async {
    final String path = '${CollectionName.payouts}/${payout.id}';
    final num? total = await TransactionGuard.run<num?>(
      () => FireStoreUtils.fireStore.runTransaction<num?>((t) async {
        final ref = FireStoreUtils.fireStore.doc(path);
        // An earlier attempt of the same request.
        if ((await t.get(ref)).exists) return null;
        final wallets = await VendorWallets.read(t, vendorId: vendorId, ownerId: ownerId);
        // Checked inside the transaction, so two withdrawals racing each
        // other (double tap, owner and employee) can't both pass.
        if (wallets.store == null || wallets.storeBalance - amount < 0) throw const InsufficientStoreFunds();
        if (wallets.owner == null) throw StateError('owner $ownerId not found');
        final num? newTotal = wallets.move(t, -amount);
        t.set(ref, payout.toJson());
        return newTotal;
      }),
      scope: scope(vendorId: vendorId, amount: amount, method: payout.withdrawMethod),
      id: payout.id!,
      label: 'Withdrawal',
      checks: [GuardCheck(path)],
      onLate: onLate,
    );
    VendorWallets.keepCopy(ownerId, total);
  }
}

/// One purchase of a platform plan: everything it writes, worked out before
/// it is paid and the same on every attempt.
///
/// The platform plan is per store (app-spec-multiple-stores, answer 3): it
/// goes on the store being worked on. With no store yet (a vendor buying
/// before creating one) it stays on the account, and the first store created
/// copies it.
class StorePlanPurchase {
  static const String scopePrefix = 'plan:';

  final String scope;

  /// The `subscription_history` document: the purchase's identifier.
  final String id;
  final String userId;
  final String vendorId;
  final num amount;
  final SubscriptionPlanModel plan;
  final SectionModel section;
  final Timestamp? expiry;
  final Map<String, dynamic> userFields;
  final Map<String, dynamic> storeFields;
  final Map<String, dynamic> history;

  /// The wallet row of a plan paid from the wallet.
  final WalletTransactionModel? walletRow;

  const StorePlanPurchase._({
    required this.scope,
    required this.id,
    required this.userId,
    required this.vendorId,
    required this.amount,
    required this.plan,
    required this.section,
    required this.expiry,
    required this.userFields,
    required this.storeFields,
    required this.history,
    required this.walletRow,
  });

  /// [method]: 'free', 'wallet' or a gateway.
  factory StorePlanPurchase.of({
    required UserModel user,
    required SubscriptionPlanModel plan,
    required SectionModel section,
    required String method,
    required num amount,
    required String userId,
  }) {
    final String vendorId = user.vendorID ?? '';
    final String scope = '$scopePrefix$method:$vendorId:${plan.id}:$amount';
    final String id = AttemptIds.of(scope, Constant.getUuid);
    final Timestamp now = Timestamp.now();
    final Timestamp? expiry = plan.expiryDay == '-1' ? null : Constant().addDayInTimestamp(days: plan.expiryDay, date: now);
    plan.createdAt = now;
    final Map<String, dynamic> planFields = {
      'subscriptionPlanId': plan.id,
      'subscription_plan': plan.toJson(),
      'subscriptionExpiryDate': expiry,
    };
    return StorePlanPurchase._(
      scope: scope,
      id: id,
      userId: userId,
      vendorId: vendorId,
      amount: amount,
      plan: plan,
      section: section,
      expiry: expiry,
      // As a save of the user writes them (FireStoreUtils.userWriteData).
      userFields: {
        if (user.role == Constant.userRoleVendor && vendorId.isEmpty) ...planFields,
        'sectionId': section.id ?? '',
        if (section.adminCommision != null) 'adminCommission': section.adminCommision!.toJson(),
      },
      storeFields: vendorId.isEmpty
          ? const {}
          : {
              ...planFields,
              'subscriptionTotalOrders': plan.orderLimit,
              if (section.adminCommision != null) 'adminCommission': section.adminCommision!.toJson(),
            },
      history: SubscriptionHistoryModel(
        id: id,
        createdAt: now,
        expiryDate: expiry,
        subscriptionPlan: plan,
        paymentType: method,
        userId: user.id,
        vendorID: vendorId.isEmpty ? null : vendorId,
      ).toJson(),
      walletRow: method != 'wallet'
          ? null
          : WalletTransactionModel(
              id: AttemptIds.of('$scope#wallet', Constant.getUuid),
              amount: double.parse(amount.toString()),
              date: now,
              paymentMethod: method,
              transactionUser: "user",
              userId: userId,
              isTopup: false,
              subscriptionId: id,
              note: "Subscription Amount debited",
              paymentStatus: "success",
            ),
    );
  }

  String get historyPath => '${CollectionName.subscriptionHistory}/$id';

  /// A free plan, or one paid from the wallet: the debit (out of the current
  /// store's balance, the money a store can withdraw; of the account total
  /// with no store yet), its row, the plan and its history in ONE
  /// transaction. Returns the owner's new account total when it is known.
  /// Throws [InsufficientStoreFunds], or what [TransactionGuard.run] throws.
  Future<num?> buy() async {
    final num? total = await TransactionGuard.run<num?>(
      () => FireStoreUtils.fireStore.runTransaction<num?>((t) async {
        final db = FireStoreUtils.fireStore;
        if ((await t.get(db.doc(historyPath))).exists) return null;
        final wallets = await VendorWallets.read(t, vendorId: vendorId, ownerId: userId);
        num? newTotal;
        if (walletRow == null) {
          wallets.setFields(t, ownerFields: userFields, storeFields: storeFields);
        } else {
          if (vendorId.isNotEmpty && wallets.store == null) throw const InsufficientStoreFunds();
          if ((vendorId.isEmpty ? wallets.ownerBalance : wallets.storeBalance) - amount < 0) throw const InsufficientStoreFunds();
          if (wallets.owner == null) throw StateError('account $userId not found');
          newTotal = wallets.move(t, -amount, ownerFields: userFields, storeFields: storeFields);
          t.set(db.collection(CollectionName.wallet).doc(walletRow!.id), walletRow!.toJson());
        }
        t.set(db.doc(historyPath), history);
        return newTotal;
      }),
      scope: scope,
      id: id,
      label: 'Subscription',
      checks: [GuardCheck(historyPath)],
    );
    VendorWallets.keepCopy(userId, total);
    return total;
  }

  /// A gateway has taken the money: the plan and its history, kept on the
  /// device until they are saved.
  Future<void> recordPaid() => TransactionGuard.record(
        scope: scope,
        id: id,
        label: 'Subscription',
        guard: historyPath,
        writes: [
          GuardWrite.set(historyPath, history),
          if (vendorId.isNotEmpty) GuardWrite.update('${CollectionName.vendors}/$vendorId', storeFields),
          GuardWrite.set('${CollectionName.users}/$userId', userFields),
        ],
      );

  /// A plan a gateway was paid for that is not saved yet. One the server keeps
  /// refusing (a deleted store) stops blocking other plans after a day.
  static bool get paidNotSaved => TransactionGuard.pending.any(
      (p) => p.paid && p.scope.startsWith(scopePrefix) && TransactionGuard.now().difference(p.startedAt) < const Duration(days: 1));
}
