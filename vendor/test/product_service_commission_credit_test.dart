import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/product_service_commission.dart';

/// The Admin Product & Service Commission on a store's credit (client point 87):
/// placing an order records the rule, the credit works out the amount and takes
/// it in its own transaction, and a refund gives it back.
void main() {
  late FakeFirebaseFirestore db;

  Map<String, dynamic> order({Map<String, dynamic> extra = const {'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0}}) => {
    'id': 'o1',
    'vendorID': 'v1',
    'status': 'Order Placed',
    'section_id': 's1',
    'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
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

  Future<num> owner() async => (await db.collection('users').doc('owner').get()).data()!['wallet_amount'] as num;

  Future<num> store() async => (await db.collection('vendors').doc('v1').get()).data()!['wallet_amount'] as num;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    await db.collection('users').doc('owner').set({'id': 'owner', 'wallet_amount': 1000});
    await db.collection('vendors').doc('v1').set({'id': 'v1', 'author': 'owner', 'wallet_amount': 500});
  });

  test('it comes off the credit, for the owner and the store alike, with its own row', () async {
    expect(await FireStoreUtils.restaurantVendorWalletSet(await seed(order())), isTrue);
    expect(await owner(), closeTo(1000 + 200 + 20 - 10, 0.001));
    expect(await store(), closeTo(500 + 200 + 20 - 10, 0.001));
    final row = (await db.collection('wallet').doc('pscommission_o1').get()).data()!;
    expect(row['amount'], 10);
    expect(row['isTopUp'], isFalse);
    expect(row['transactionUser'], 'vendor', reason: 'the value the store ledger is read by');
    expect(row['note'], ProductServiceCommission.deductedNote);
    expect(row['user_id'], 'owner');
  });

  test('credited once, whatever calls it again', () async {
    final o = await seed(order());
    await FireStoreUtils.restaurantVendorWalletSet(o);
    expect(await FireStoreUtils.restaurantVendorWalletSet(o), isFalse);
    expect(await store(), closeTo(710, 0.001));
  });

  test('the credit row and the order stay as they were, so a re-credit is still seen', () async {
    await FireStoreUtils.restaurantVendorWalletSet(await seed(order()));
    expect((await db.collection('wallet').doc('vendorcredit_o1').get()).data()!['amount'], 200);
    expect((await db.collection('vendor_orders').doc('o1').get()).data()!['vendorCredited'], isTrue);
  });

  test('the amount it worked out is written on the order', () async {
    await FireStoreUtils.restaurantVendorWalletSet(await seed(order()));
    expect((await db.collection('vendor_orders').doc('o1').get()).data()![ProductServiceCommission.amountField], 10);
  });

  test('a rule of none: nothing extra moves, and no rate is looked up', () async {
    await db.collection('vendors').doc('v1').set({'productServiceCommission': {'enable': true, 'type': 'fixed', 'commission': 99}}, SetOptions(merge: true));
    await FireStoreUtils.restaurantVendorWalletSet(await seed(order(extra: const {'productServiceCommissionType': null, 'productServiceCommissionValue': 0.0})));
    expect(await store(), closeTo(720, 0.001));
    expect((await db.collection('wallet').doc('pscommission_o1').get()).exists, isFalse);
  });

  test('an order that records no rule is not charged, whatever is set now', () async {
    await db.collection('settings').doc('AdminProductServiceCommission').set({'isEnabled': true});
    await db.collection('vendors').doc('v1').set({'productServiceCommission': {'enable': true, 'type': 'percentage', 'commission': 10}}, SetOptions(merge: true));
    await FireStoreUtils.restaurantVendorWalletSet(await seed(order(extra: const {})));
    expect(await store(), closeTo(720, 0.001));
    expect((await db.collection('vendor_orders').doc('o1').get()).data()!.containsKey(ProductServiceCommission.amountField), isFalse);
  });

  test('a panel took it first: not again', () async {
    await FireStoreUtils.restaurantVendorWalletSet(await seed(order(extra: const {'productServiceCommission': 10.0, 'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0})));
    expect(await store(), closeTo(720, 0.001));
    expect((await db.collection('wallet').doc('pscommission_o1').get()).exists, isFalse);
    expect((await db.collection('vendor_orders').doc('o1').get()).data()![ProductServiceCommission.amountField], 10);
  });

  test('a fixed amount is for each product ordered', () async {
    await FireStoreUtils.restaurantVendorWalletSet(await seed(order(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 15.0})));
    expect(await store(), closeTo(720 - 30, 0.001));
  });

  test('a percentage is of the price after the coupon and special discount, no tax', () async {
    await FireStoreUtils.restaurantVendorWalletSet(
      await seed(order(extra: const {
        'productServiceCommissionType': 'percentage',
        'productServiceCommissionValue': 10.0,
        'discount': 20,
        'specialDiscount': {'special_discount': 30},
      })),
    );
    expect((await db.collection('vendor_orders').doc('o1').get()).data()![ProductServiceCommission.amountField], 15);
  });

  test('never more than the base', () async {
    await FireStoreUtils.restaurantVendorWalletSet(await seed(order(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 900.0})));
    expect(await store(), closeTo(500 + 200 + 20 - 200, 0.001));
  });

  test('a refund takes back what the store really received: the commission is not charged twice', () async {
    final o = await seed(order());
    await FireStoreUtils.restaurantVendorWalletSet(o);
    final credited = await FireStoreUtils.netVendorCreditForOrder('o1');
    expect(credited.orderAmount, 190);
    expect(credited.total, 210);
    await FireStoreUtils.reverseVendorCreditForOrder(o);
    expect(await owner(), closeTo(1000, 0.001));
    expect(await store(), closeTo(500, 0.001));
  });

  test('the order reads it, and its saves never write it', () {
    final OrderModel o = OrderModel.fromJson(order(extra: const {'productServiceCommission': 10.0, 'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0}));
    expect(o.productServiceCommission, 10);
    expect(o.productServiceRate!.type, ProductServiceCommission.percentage);
    expect(o.productServiceRate!.value, 5);
    expect(o.toJson().keys, isNot(contains(ProductServiceCommission.amountField)));
    expect(OrderModel.fromJson(order(extra: const {})).productServiceCommission, 0);
  });

  test('before the credit, the screens show what the rule will take, and the rule', () {
    String money(double amount) => '$amount FCFA';
    final OrderModel percent = OrderModel.fromJson(order());
    expect(percent.productServiceCommissionOn(200), 10);
    expect(percent.productServiceRule(money), '5%');
    final OrderModel fixed = OrderModel.fromJson(order(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 15.0}));
    expect(fixed.productServiceCommissionOn(200), 30);
    expect(fixed.productServiceRule(money), '15.0 FCFA x 2');
    final OrderModel taken = OrderModel.fromJson(order(extra: const {'productServiceCommission': 12.0}));
    expect(taken.productServiceCommissionOn(200), 12);
    expect(taken.productServiceRule(money), isEmpty);
  });
}
