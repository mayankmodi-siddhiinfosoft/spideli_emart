import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/models/order_model.dart';
import 'package:driver/models/section_model.dart';
import 'package:driver/services/product_service_commission.dart';
import 'package:driver/services/vendor_wallet_service.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// A driver completing a delivery credits the store: with the Admin Product &
/// Service Commission taken in the same transaction (client point 87), and the
/// same figures as the Store app.
void main() {
  late FakeFirebaseFirestore db;

  Map<String, dynamic> order({Map<String, dynamic> extra = const {'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0}}) => {
    'id': 'o1',
    'vendorID': 'v1',
    'status': 'Order Shipped',
    'section_id': '',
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

  test('the section\'s current commission, as the panel stores it, stays out of the store\'s credit', () {
    final OrderModel o = OrderModel.fromJson(order(extra: const {'adminCommission': '10', 'adminCommissionType': 'percentage'}));
    SectionModel section(Map<String, dynamic> commission) => SectionModel.fromJson({'adminCommision': commission});
    expect(VendorWalletService.creditFor(o, section: section({'enable': true, 'type': 'percentage', 'commission': 10})).basePrice, closeTo(200 / 1.1, 0.001));
    expect(VendorWalletService.creditFor(o, section: section({'enable': false, 'type': 'percentage', 'commission': 10})).basePrice, 200);
    expect(VendorWalletService.creditFor(o).basePrice, 200);
  });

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

  test('it comes off the credit, once, with its own row', () async {
    final o = await seed(order());
    await VendorWalletService.creditStoreForCompletedOrder(o);
    await VendorWalletService.creditStoreForCompletedOrder(o);
    expect(await owner(), closeTo(1000 + 220 - 10, 0.001));
    expect(await store(), closeTo(500 + 220 - 10, 0.001));
    final row = (await db.collection('wallet').doc('pscommission_o1').get()).data()!;
    expect(row['amount'], 10);
    expect(row['transactionUser'], 'vendor');
    expect((await db.collection('wallet').doc('vendorcredit_o1').get()).data()!['amount'], 200);
  });

  test('a store that credited first: the driver takes nothing', () async {
    await db.collection('wallet').doc('vendorcredit_o1').set({'order_id': 'o1', 'transactionUser': 'vendor', 'isTopUp': true, 'payment_method': 'Wallet', 'amount': 200});
    await VendorWalletService.creditStoreForCompletedOrder(await seed(order()));
    expect(await store(), 500);
    expect((await db.collection('wallet').doc('pscommission_o1').get()).exists, isFalse);
  });

  test('an order that records no rule is not charged, whatever is set now', () async {
    await db.collection('settings').doc('AdminProductServiceCommission').set({'isEnabled': true});
    await db.collection('vendors').doc('v1').set({'productServiceCommission': {'enable': true, 'type': 'fixed', 'commission': 15}}, SetOptions(merge: true));
    await VendorWalletService.creditStoreForCompletedOrder(await seed(order(extra: const {})));
    expect(await store(), closeTo(720, 0.001));
    expect((await db.collection('vendor_orders').doc('o1').get()).data()!.containsKey(ProductServiceCommission.amountField), isFalse);
  });

  test('a panel took it first: not again', () async {
    await VendorWalletService.creditStoreForCompletedOrder(await seed(order(extra: const {'productServiceCommission': 10.0, 'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0})));
    expect(await store(), closeTo(720, 0.001));
    expect((await db.collection('wallet').doc('pscommission_o1').get()).exists, isFalse);
  });

  test('a fixed amount is for each product ordered, the same as the Store app', () async {
    await VendorWalletService.creditStoreForCompletedOrder(await seed(order(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 15.0})));
    expect(await store(), closeTo(720 - 30, 0.001));
    expect((await db.collection('vendor_orders').doc('o1').get()).data()![ProductServiceCommission.amountField], 30);
  });

  test('never more than the base', () async {
    await VendorWalletService.creditStoreForCompletedOrder(await seed(order(extra: const {'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 900.0})));
    expect(await store(), closeTo(720 - 200, 0.001));
  });
}
