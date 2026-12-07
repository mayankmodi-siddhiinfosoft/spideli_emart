import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/store_order_transaction.dart';
import 'package:vendor/utils/store_order_write.dart';
import 'package:vendor/utils/transaction_guard.dart';

/// Spec F27: the store's order actions and their money in one transaction.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(FakeFirebaseFirestore.new);

  late FakeFirebaseFirestore db;

  Map<String, dynamic> orderData({String status = Constant.orderPlaced, Map<String, dynamic> extra = const {}}) => {
    'id': 'o1',
    'vendorID': 'v1',
    'authorID': 'cust',
    'author': const {'id': 'cust', 'firstName': 'C'},
    'payment_method': 'wallet',
    'status': status,
    'createdAt': Timestamp.fromDate(DateTime(2026, 12, 2)),
    'discount': 0,
    'deliveryCharge': '0',
    'tip_amount': '0',
    'taxScope': 'order',
    'taxSetting': const [
      {'enable': true, 'type': 'percent', 'tax': '10', 'title': 'VAT'},
    ],
    'products': const [
      {'id': 'p', 'name': 'Rice', 'price': '100', 'discountPrice': '0', 'quantity': 2, 'extras_price': '0'},
    ],
    'vendor': const {'id': 'v1', 'author': 'owner', 'title': 'Store', 'packagingCharge': '0'},
    ...extra,
  };

  Future<OrderModel> seed(Map<String, dynamic> data) async {
    await db.collection('vendor_orders').doc('o1').set(data);
    return OrderModel.fromJson(data);
  }

  Future<Map<String, dynamic>?> read(String path) async => (await db.doc(path).get()).data();
  Future<num> balance(String path) async => (await read(path))!['wallet_amount'] as num;

  Future<OrderWriteOutcome> accept(OrderModel order, {PlanOrderPart? planOrder}) => StoreOrderTransaction.run(
    'o1',
    action: Constant.orderAccepted,
    allowed: StoreOrderWrite.canAccept,
    fields: StoreOrderWrite.acceptFields(),
    proof: (field: 'status', values: const [...StoreOrderWrite.liveStatuses, Constant.orderCompleted]),
    money: () => OrderMoney.accepting(order, planOrder: planOrder),
  );

  Future<OrderWriteOutcome> cancel(OrderModel order, {String shown = Constant.orderAccepted}) => StoreOrderTransaction.run(
    'o1',
    action: Constant.orderCancelled,
    allowed: (stored) => StoreOrderWrite.unchangedSince(stored, status: shown),
    fields: (OrderModel(status: Constant.orderCancelled)..markEndedByVendor(action: 'cancelled', reason: 'r', code: 'c')).endedByVendorFields(),
    proof: (field: 'cancelledBy', values: const ['vendor']),
    money: () => OrderMoney.ending(order),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'owner';
    NetworkMonitor.probe = () async => true;
    await db.doc('users/owner').set({'id': 'owner', 'wallet_amount': 1000});
    await db.doc('users/cust').set({'id': 'cust', 'wallet_amount': '50'});
    await db.doc('vendors/v1').set({'id': 'v1', 'author': 'owner', 'wallet_amount': 500, 'subscriptionTotalOrders': '3'});
  });

  test('accept writes the status, the store credit and the plan order together', () async {
    String? left;
    final outcome = await accept(await seed(orderData()), planOrder: PlanOrderPart('v1', (l) => left = l));
    expect(outcome.written, isTrue);
    expect(outcome.failedSteps, isEmpty);
    expect((await read('vendor_orders/o1'))!['status'], Constant.orderAccepted);
    expect((await read('vendor_orders/o1'))!['vendorCredited'], isTrue);
    expect(await balance('users/owner'), 1220);
    expect(await balance('vendors/v1'), 720);
    expect((await read('vendors/v1'))!['subscriptionTotalOrders'], '2');
    expect(left, '2');
    expect((await read('wallet/vendorcredit_o1'))!['amount'], 200);
    expect(TransactionGuard.pending, isEmpty);
  });

  test('a second accept is refused and moves nothing', () async {
    final order = await seed(orderData());
    await accept(order, planOrder: PlanOrderPart('v1', (_) {}));
    final again = await accept(order, planOrder: PlanOrderPart('v1', (_) {}));
    expect(again.written, isFalse);
    expect(again.changedMeanwhile, isTrue);
    expect(await balance('users/owner'), 1220);
    expect((await read('vendors/v1'))!['subscriptionTotalOrders'], '2');
  });

  test('a plan with no order left never becomes unlimited', () async {
    await db.doc('vendors/v1').update({'subscriptionTotalOrders': '0'});
    await accept(await seed(orderData()), planOrder: PlanOrderPart('v1', (_) {}));
    expect((await read('vendors/v1'))!['subscriptionTotalOrders'], '0');
  });

  test('offline: nothing is sent', () async {
    final order = await seed(orderData());
    NetworkMonitor.probe = () async => false;
    final outcome = await accept(order);
    expect(outcome.failed, isTrue);
    expect(TransactionGuard.failureOf(outcome.error!), TransactionFailure.offline);
    expect((await read('vendor_orders/o1'))!['status'], Constant.orderPlaced);
  });

  test('an attempt of before the restart that went through is found, not refused', () async {
    final order = await seed(orderData(status: Constant.driverPending));
    SharedPreferences.setMockInitialValues({
      TransactionGuard.storeKey:
          '[{"scope":"order:o1:${Constant.orderAccepted}","id":"o1","uid":"owner","label":"Order","startedAt":${DateTime.now().millisecondsSinceEpoch},"limit":30000,'
          '"checks":[{"path":"vendor_orders/o1","field":"status","values":["${Constant.orderAccepted}","${Constant.driverPending}"]}]}]',
    });
    final outcome = await accept(order, planOrder: PlanOrderPart('v1', (_) {}));
    expect(outcome.written, isTrue);
    // Its credit, when it was missing; its plan order was counted with it.
    expect(await balance('vendors/v1'), 720);
    expect((await read('vendors/v1'))!['subscriptionTotalOrders'], '3');
    expect((await read('vendor_orders/o1'))!['status'], Constant.driverPending);
  });

  test('complete pays the cashback and the credit once, with the status', () async {
    final order = await seed(orderData(status: Constant.orderShipped, extra: {
      'cashback': {'id': 'cb', 'cashbackValue': 7},
    }));
    Future<OrderWriteOutcome> complete() => StoreOrderTransaction.run(
      'o1',
      action: Constant.orderCompleted,
      allowed: StoreOrderWrite.canComplete,
      fields: StoreOrderWrite.completeFields(),
      proof: (field: 'status', values: const [Constant.orderCompleted]),
      money: () => OrderMoney.completing(order),
    );
    expect((await complete()).failedSteps, isEmpty);
    expect((await complete()).written, isFalse);
    expect(await balance('users/cust'), 57);
    expect(await balance('users/owner'), 1220);
    expect((await read('wallet/cashback_o1'))!['payment_method'], 'Cashback Amount');
  });

  test('cancel refunds the customer and takes the credit back with the status', () async {
    final order = await seed(orderData());
    await accept(order);
    final outcome = await cancel(order);
    expect(outcome.written, isTrue);
    expect(outcome.failedSteps, isEmpty);
    expect(await balance('users/owner'), 1000);
    expect(await balance('vendors/v1'), 500);
    expect(await balance('users/cust'), 270);
    expect((await read('wallet/refund_o1'))!['amount'], 220);
    expect((await read('wallet/vendorcreditreversal_o1'))!['note'], 'Order amount refunded to customer');
    expect((await read('wallet/vendortaxreversal_o1'))!['amount'], 20);
    // Again: the order is no longer as shown.
    expect((await cancel(order)).written, isFalse);
    expect(await balance('users/cust'), 270);
  });

  test('cancel: the customer may be the owner of the store', () async {
    final order = await seed(orderData(extra: const {
      'authorID': 'owner',
      'author': {'id': 'owner'},
    }));
    await accept(order);
    await cancel(order);
    expect(await balance('users/owner'), 1220 + 220 - 220);
  });

  test('a reversal of an older build (random ids) is not made again', () async {
    final order = await seed(orderData());
    await accept(order);
    await db.doc('wallet/x1').set({'order_id': 'o1', 'transactionUser': 'vendor', 'isTopUp': false, 'payment_method': 'Wallet', 'amount': 200});
    await db.doc('wallet/x2').set({'order_id': 'o1', 'transactionUser': 'vendor', 'isTopUp': false, 'payment_method': 'tax', 'amount': 20});
    await cancel(order);
    expect(await balance('vendors/v1'), 720);
    expect(await read('wallet/vendorcreditreversal_o1'), isNull);
  });

  test('a deleted customer does not stop the cancellation; the refund is reported', () async {
    final order = await seed(orderData());
    await db.doc('users/cust').delete();
    final outcome = await cancel(order, shown: Constant.orderPlaced);
    expect(outcome.written, isTrue);
    expect(outcome.failedSteps, ['Refund']);
    expect(await read('wallet/refund_o1'), isNull);
  });
}
