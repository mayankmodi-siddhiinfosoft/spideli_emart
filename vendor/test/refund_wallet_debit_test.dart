import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/cart_product_model.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/models/tax_model.dart';
import 'package:vendor/utils/customer_refund.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/store_order_transaction.dart';
import 'package:vendor/utils/store_order_write.dart';
import 'package:vendor/utils/transaction_guard.dart';

/// The refund of a prepaid order the store rejects or cancels is what the
/// customer paid from the wallet. The customer app writes its debit row's
/// note in its own language (`"Order Amount debited".tr`: "Montant de la
/// commande débité" in French), so matching the English note missed a French
/// customer's payment and refunded the recomputed bill instead. The row is
/// now known by the fields the app writes: `payment_method` wallet,
/// `transactionUser` customer, `isTopUp` false.
void main() {
  const String orderId = 'o1';
  const String customerId = 'cust';
  const String french = 'Montant de la commande débité';

  /// The customer app's row (cart_controller.dart), with its note in [note].
  Map<String, dynamic> appDebit(num amount, {String note = CustomerRefund.debitNote, String user = customerId}) => {
    'id': 'w1',
    'amount': amount,
    'user_id': user,
    'payment_method': 'wallet',
    'isTopUp': false,
    'order_id': orderId,
    'payment_status': 'success',
    'transactionUser': 'customer',
    'note': note,
  };

  /// Two items at 100 and 10% tax: a bill of 220. The customer paid 235 from
  /// the wallet (the store's packaging charge has changed since).
  OrderModel order() => OrderModel(
    id: orderId,
    authorID: customerId,
    paymentMethod: 'wallet',
    products: [CartProductModel(id: 'p', price: '100', discountPrice: '0', quantity: 2, extrasPrice: '0')],
    taxScope: 'order',
    taxSetting: [TaxModel(enable: true, type: 'percentage', tax: '10')],
  );

  group('the customer\'s payment from the wallet', () {
    test('a French customer\'s row counts: the refund is what was paid, not the bill (it was the bill)', () {
      final rows = [('w1', appDebit(235, note: french))];
      expect(CustomerRefund.paidFromWallet(rows, customerId: customerId), 235);
      expect(CustomerRefund.billTotal(order()), 220);
      expect(RefundPart.of(order(), rows)!.amount, 235);
    });

    test('whatever the language of the note', () {
      for (final String note in [CustomerRefund.debitNote, french, 'مبلغ الطلب المخصوم', '']) {
        expect(CustomerRefund.paidFromWallet([('w1', appDebit(235, note: note))], customerId: customerId), 235, reason: note);
      }
    });

    test('a row saved without those fields still counts by its English note, as before', () {
      final rows = [
        ('w1', {'amount': 235, 'user_id': customerId, 'isTopUp': false, 'order_id': orderId, 'note': CustomerRefund.debitNote}),
      ];
      expect(CustomerRefund.paidFromWallet(rows, customerId: customerId), 235);
      expect(RefundPart.of(order(), rows)!.amount, 235);
      // The web panel's spelling of the method, its own transactionUser.
      final web = [
        ('w2', {'amount': 235, 'user_id': customerId, 'isTopUp': false, 'payment_method': 'Wallet', 'transactionUser': 'user', 'note': CustomerRefund.debitNote}),
      ];
      expect(CustomerRefund.paidFromWallet(web, customerId: customerId), 235);
    });

    test('"Wallet" spelled as the panels write it counts too', () {
      final rows = [('w1', appDebit(235, note: french)..['payment_method'] = 'Wallet')];
      expect(CustomerRefund.paidFromWallet(rows, customerId: customerId), 235);
    });

    test('the order\'s other rows are not what the customer paid', () {
      final rows = [
        // Another person's payment.
        ('a', appDebit(100, note: french, user: 'someone-else')),
        // The store's credit and its reversal, for the store's owner.
        ('b', {'amount': 200, 'user_id': 'owner', 'isTopUp': true, 'payment_method': 'Wallet', 'transactionUser': 'vendor', 'note': 'Order Amount credited'}),
        ('c', {'amount': 200, 'user_id': 'owner', 'isTopUp': false, 'payment_method': 'Wallet', 'transactionUser': 'vendor', 'note': 'Order amount refunded to customer'}),
        // The customer's refund and cashback (money in, not out).
        ('refund_o1', CustomerRefund.row(orderId: orderId, customerId: customerId, amount: 220, date: Timestamp.fromDate(DateTime(2026, 12, 15)))),
        ('d', {'amount': 7, 'user_id': customerId, 'isTopUp': true, 'payment_method': 'Cashback Amount', 'transactionUser': 'user', 'note': 'Cashback Amount'}),
        // A store owner who ordered from the own store: the store's rows are
        // the owner's, but not the owner's payment.
        ('e', {'amount': 200, 'user_id': customerId, 'isTopUp': false, 'payment_method': 'Wallet', 'transactionUser': 'vendor', 'note': 'Montant de la commande remboursé au client'}),
        // Paid another way: no wallet row of the customer's.
        ('f', {'amount': 235, 'user_id': customerId, 'isTopUp': false, 'payment_method': 'stripe', 'transactionUser': 'customer', 'note': french}),
      ];
      expect(CustomerRefund.paidFromWallet(rows, customerId: customerId), 0);
    });

    test('no payment row: the bill, as before', () {
      expect(CustomerRefund.paidFromWallet(const [], customerId: customerId), 0);
      expect(RefundPart.of(order(), const [])!.amount, 220);
    });
  });

  group('rejecting the order of a French customer', () {
    late FakeFirebaseFirestore db;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'owner';
      NetworkMonitor.probe = () async => true;
      await db.doc('users/owner').set({'id': 'owner', 'wallet_amount': 1000});
      await db.doc('users/$customerId').set({'id': customerId, 'wallet_amount': 15});
      await db.doc('vendors/v1').set({'id': 'v1', 'author': 'owner', 'wallet_amount': 500});
    });

    test('gives back the 235 the wallet paid', () async {
      final Map<String, dynamic> data = {
        'id': orderId,
        'vendorID': 'v1',
        'authorID': customerId,
        'author': const {'id': customerId, 'firstName': 'Amina'},
        'payment_method': 'wallet',
        'status': Constant.orderPlaced,
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 15)),
        'discount': 0,
        'deliveryCharge': '0',
        'tip_amount': '0',
        'taxScope': 'order',
        'taxSetting': const [
          {'enable': true, 'type': 'percentage', 'tax': '10', 'title': 'VAT'},
        ],
        'products': const [
          {'id': 'p', 'name': 'Rice', 'price': '100', 'discountPrice': '0', 'quantity': 2, 'extras_price': '0'},
        ],
        'vendor': const {'id': 'v1', 'author': 'owner', 'title': 'Store', 'packagingCharge': '0'},
      };
      await db.doc('vendor_orders/$orderId').set(data);
      await db.doc('wallet/w1').set(appDebit(235, note: french));
      final OrderModel placed = OrderModel.fromJson(data);

      final outcome = await StoreOrderTransaction.run(
        orderId,
        action: Constant.orderRejected,
        allowed: (stored) => StoreOrderWrite.unchangedSince(stored, status: Constant.orderPlaced),
        fields: (OrderModel(status: Constant.orderRejected)..markEndedByVendor(action: 'rejected', reason: 'r', code: 'c')).endedByVendorFields(),
        proof: (field: 'cancelledBy', values: const ['vendor']),
        money: () => OrderMoney.ending(placed),
      );

      expect(outcome.written, isTrue);
      expect(outcome.failedSteps, isEmpty);
      expect((await db.doc('wallet/refund_$orderId').get()).data()!['amount'], 235);
      expect((await db.doc('users/$customerId').get()).data()!['wallet_amount'], 250);
    });
  });
}
