import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/subscription_plan_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/withdrawal_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/store_money.dart';
import 'package:vendor/utils/transaction_guard.dart';

/// Spec F27: the store's withdrawals and platform plans.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(FakeFirebaseFirestore.new);

  late FakeFirebaseFirestore db;

  Future<Map<String, dynamic>?> read(String path) async => (await db.doc(path).get()).data();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'owner';
    NetworkMonitor.probe = () async => true;
    await db.doc('users/owner').set({'id': 'owner', 'wallet_amount': 1000, 'role': 'vendor'});
    await db.doc('vendors/v1').set({'id': 'v1', 'author': 'owner', 'wallet_amount': '500.00'});
  });

  Future<void> withdraw(String id, {num amount = 200, String vendorId = 'v1'}) => StoreWithdrawal.request(
    WithdrawalModel(id: id, amount: '$amount', vendorID: vendorId, withdrawMethod: 'bank', paymentStatus: 'Pending', paidDate: Timestamp.now(), note: 'n'),
    amount: amount,
    vendorId: vendorId,
    ownerId: 'owner',
  );

  group('withdrawal', () {
    test('debits the store and the owner and creates the request together', () async {
      await withdraw('w1');
      expect((await read('users/owner'))!['wallet_amount'], 800);
      expect((await read('vendors/v1'))!['wallet_amount'], 300);
      expect((await read('payouts/w1'))!['paymentStatus'], 'Pending');
    });

    test('the same request sent again moves nothing', () async {
      await withdraw('w1');
      await withdraw('w1');
      expect((await read('vendors/v1'))!['wallet_amount'], 300);
    });

    test('too much, or no store: nothing moves, and it is not pending', () async {
      await expectLater(withdraw('w1', amount: 501), throwsA(isA<InsufficientStoreFunds>()));
      await expectLater(withdraw('w2', vendorId: 'gone'), throwsA(isA<InsufficientStoreFunds>()));
      expect((await read('users/owner'))!['wallet_amount'], 1000);
      expect(await read('payouts/w1'), isNull);
      expect(TransactionGuard.pending, isEmpty);
    });

    test('an owner that does not exist: the store is not debited', () async {
      await db.doc('users/owner').delete();
      await expectLater(withdraw('w1'), throwsStateError);
      expect((await read('vendors/v1'))!['wallet_amount'], '500.00');
    });

    test('offline: nothing is sent', () async {
      NetworkMonitor.probe = () async => false;
      await expectLater(withdraw('w1'), throwsA(isA<OfflineException>()));
      expect(await read('payouts/w1'), isNull);
    });
  });

  group('platform plan', () {
    StorePlanPurchase purchase({String method = 'wallet', String vendorId = 'v1', num amount = 99}) => StorePlanPurchase.of(
      user: UserModel(id: 'owner', role: 'vendor', vendorID: vendorId),
      plan: SubscriptionPlanModel(id: 'p1', name: 'Pro', expiryDay: '30', orderLimit: '10', itemLimit: '5', price: '99.00'),
      section: SectionModel(id: 's1'),
      method: method,
      amount: amount,
      userId: 'owner',
    );

    test('from the wallet: debit, row, plan and history in one go', () async {
      final p = purchase();
      expect(await p.buy(), 901);
      expect((await read('vendors/v1'))!['wallet_amount'], 401);
      expect((await read('vendors/v1'))!['subscriptionPlanId'], 'p1');
      expect((await read('vendors/v1'))!['subscriptionTotalOrders'], '10');
      // The plan is the store's; the account keeps the section only.
      expect((await read('users/owner'))!.containsKey('subscriptionPlanId'), isFalse);
      expect((await read('users/owner'))!['sectionId'], 's1');
      final history = (await read('subscription_history/${p.id}'))!;
      expect(history['vendorID'], 'v1');
      expect(history['payment_type'], 'wallet');
      final row = (await read('wallet/${p.walletRow!.id}'))!;
      expect(row['subscription_id'], p.id);
      expect(row['note'], 'Subscription Amount debited');
      expect(row['amount'], 99);
    });

    test('one identifier until the result is known, a new one after', () async {
      final first = purchase();
      expect(purchase().id, first.id);
      expect(purchase(method: 'free').id, isNot(first.id));
      await first.buy();
      expect(purchase().id, isNot(first.id));
    });

    test('the same purchase sent again is not charged again', () async {
      final p = purchase();
      await p.buy();
      await p.buy();
      expect((await read('vendors/v1'))!['wallet_amount'], 401);
    });

    test('not enough: nothing is granted', () async {
      await expectLater(purchase(amount: 600).buy(), throwsA(isA<InsufficientStoreFunds>()));
      expect((await read('vendors/v1'))!.containsKey('subscriptionPlanId'), isFalse);
      expect((await db.collection('subscription_history').get()).docs, isEmpty);
    });

    test('before the first store: the account is debited and holds the plan', () async {
      await purchase(vendorId: '').buy();
      expect((await read('users/owner'))!['wallet_amount'], 901);
      expect((await read('users/owner'))!['subscriptionPlanId'], 'p1');
      expect((await read('vendors/v1'))!['wallet_amount'], '500.00');
    });

    test('free: the plan and its history, no money', () async {
      final p = purchase(method: 'free', amount: 0);
      await p.buy();
      expect((await read('vendors/v1'))!['subscriptionPlanId'], 'p1');
      expect((await read('vendors/v1'))!['wallet_amount'], '500.00');
      expect((await db.collection('wallet').get()).docs, isEmpty);
    });

    test('paid by a gateway: recorded once, also when told twice', () async {
      final p = purchase(method: 'stripe');
      await p.recordPaid();
      await db.doc('vendors/v1').update({'subscriptionTotalOrders': '4'});
      await p.recordPaid();
      expect((await read('subscription_history/${p.id}'))!['payment_type'], 'stripe');
      expect((await read('vendors/v1'))!['subscriptionTotalOrders'], '4');
      expect((await read('vendors/v1'))!['wallet_amount'], '500.00');
      expect(StorePlanPurchase.paidNotSaved, isFalse);
    });

    test('paid and not saved: kept on the device, and no other plan is sold', () async {
      final p = purchase(method: 'stripe');
      TransactionGuard.db = () => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
      await expectLater(p.recordPaid(), throwsA(isA<UnconfirmedException>()));
      expect(StorePlanPurchase.paidNotSaved, isTrue);
      TransactionGuard.db = () => db;
      await TransactionGuard.settlePending();
      expect((await read('vendors/v1'))!['subscriptionPlanId'], 'p1');
      expect(StorePlanPurchase.paidNotSaved, isFalse);
    });
  });
}
