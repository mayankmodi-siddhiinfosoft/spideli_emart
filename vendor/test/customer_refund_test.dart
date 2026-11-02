import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/models/cart_product_model.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/models/tax_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/customer_refund.dart';

/// The refund to a customer when the store rejects or cancels a prepaid
/// order: the panels' rule, so either side refunds the same, once.
void main() {
  const String orderId = 'o1';
  const String customerId = 'c1';

  Map<String, dynamic> debit(num amount, {String user = customerId, String note = CustomerRefund.debitNote}) =>
      {'amount': amount, 'user_id': user, 'isTopUp': false, 'note': note, 'order_id': orderId, 'transactionUser': 'customer'};

  Map<String, dynamic> refund(num amount, {String user = customerId, String note = CustomerRefund.note, bool topUp = true}) =>
      {'amount': amount, 'user_id': user, 'isTopUp': topUp, 'note': note, 'order_id': orderId};

  /// Two burgers at 115 with an add-on of 30 each (60), a 30 coupon and a 20 special
  /// discount, 10% order tax, delivery 40 (+5% delivery tax), tip 10,
  /// packaging 20 (+fixed 2), platform fee 11 (+10%).
  OrderModel order({String payment = 'stripe', bool takeAway = false, bool selfDelivery = false}) => OrderModel(
    id: orderId,
    authorID: customerId,
    paymentMethod: payment,
    products: [
      CartProductModel(id: 'p1', price: '115', discountPrice: '0', quantity: 2, extrasPrice: '30', extras: const ['Cheese']),
    ],
    discount: 30,
    specialDiscount: {'special_discount': 20},
    taxScope: 'order',
    taxSetting: [TaxModel(enable: true, type: 'percentage', tax: '10')],
    deliveryCharge: '40',
    driverDeliveryTax: [TaxModel(enable: true, type: 'percentage', tax: '5')],
    tipAmount: '10',
    packagingChargeEnable: true,
    packagingTax: [TaxModel(enable: true, type: 'fix', tax: '2')],
    platformFee: '11',
    platformTax: [TaxModel(enable: true, type: 'percentage', tax: '10')],
    takeAway: takeAway,
    vendor: VendorModel(packagingCharge: '20', isSelfDelivery: selfDelivery),
  );

  group('appliesTo', () {
    test('cash on delivery is never refunded', () {
      expect(CustomerRefund.appliesTo('cod'), isFalse);
      expect(CustomerRefund.appliesTo(' COD '), isFalse);
      expect(CustomerRefund.appliesTo(''), isFalse);
      expect(CustomerRefund.appliesTo(null), isFalse);
    });

    test('a prepaid order is', () {
      for (final String method in ['wallet', 'stripe', 'razorpay', 'orangeMoney']) {
        expect(CustomerRefund.appliesTo(method), isTrue, reason: method);
      }
    });
  });

  group('the amount', () {
    test("paid from the wallet: the customer's debit rows for the order", () {
      final rows = [('w1', debit(578.23))];
      expect(CustomerRefund.paidFromWallet(rows, customerId: customerId), 578.23);
      expect(CustomerRefund.amountFor(order: order(payment: 'wallet'), paidFromWallet: 578.23), 578.23);
    });

    test('other rows of the order are not what the customer paid', () {
      final rows = [
        ('w1', debit(100, user: 'store-owner')),
        ('w2', debit(100, note: 'Order Amount credited')),
        ('w3', refund(100)),
      ];
      expect(CustomerRefund.paidFromWallet(rows, customerId: customerId), 0);
    });

    test('paid another way: the bill, discounts taken off - the store app used to add them', () {
      // subtotal 2 x 115 + 2 x 30 = 290, less 50 = 240; tax 24 order + 2
      // delivery + 2 packaging + 1.10 platform = 29.10; + 40 + 10 + 20 + 11.
      expect(CustomerRefund.billTotal(order()), 350.1);
      expect(CustomerRefund.amountFor(order: order(), paidFromWallet: 0), 350.1);
    });

    test('no delivery tax on a takeaway or self-delivered order', () {
      expect(CustomerRefund.billTotal(order(takeAway: true)), 348.1);
      expect(CustomerRefund.billTotal(order(selfDelivery: true)), 348.1);
    });

    test('rounded to the currency', () {
      expect(CustomerRefund.billTotal(order(), decimals: 0), 350);
    });

    test('a bill that comes to nothing refunds nothing', () {
      expect(CustomerRefund.billTotal(OrderModel(id: orderId, products: const [])), 0);
    });
  });

  group('once only', () {
    test("the panels' row refund_{orderId} counts", () {
      expect(CustomerRefund.rowId(orderId), 'refund_o1');
      expect(CustomerRefund.alreadyRefunded([('refund_o1', refund(317.1))], customerId: customerId, orderId: orderId), isTrue);
    });

    test('a refund an older build wrote under another id counts', () {
      expect(CustomerRefund.alreadyRefunded([('random', refund(317.1, note: 'Order Refund success'))], customerId: customerId, orderId: orderId), isTrue);
    });

    test('a refund of 0 does not count: the order is still owed its money', () {
      expect(CustomerRefund.alreadyRefunded([('refund_o1', refund(0)), ('x', refund(0, note: 'Order Refund success'))], customerId: customerId, orderId: orderId), isFalse);
    });

    test("the store's own reversal rows and other people's rows do not count", () {
      final rows = [
        ('r1', refund(200, user: 'store-owner', note: 'Order amount refunded to customer', topUp: false)),
        ('r2', refund(200, user: 'someone-else')),
        ('r3', refund(200, note: 'Cashback amount credited')),
        ('r4', debit(317.1)),
      ];
      expect(CustomerRefund.alreadyRefunded(rows, customerId: customerId, orderId: orderId), isFalse);
    });

    test('inside the transaction: the refund row read back', () {
      expect(CustomerRefund.isRefundRow('refund_o1', null, customerId: customerId, orderId: orderId), isFalse);
      expect(CustomerRefund.isRefundRow('refund_o1', refund(317.1), customerId: customerId, orderId: orderId), isTrue);
    });
  });

  group('the new balance', () {
    test('a balance held as text is read, and written back as a number', () {
      expect(CustomerRefund.newBalance('1500.50', 317.1), closeTo(1817.6, 1e-9));
      expect(CustomerRefund.newBalance(' 200 ', 100), 300);
    });

    test('a number, or no balance at all', () {
      expect(CustomerRefund.newBalance(42, 8), 50);
      expect(CustomerRefund.newBalance(null, 317.1), 317.1);
      expect(CustomerRefund.newBalance('', 317.1), 317.1);
    });
  });

  test('the refund row is the one the panels write', () {
    final Timestamp at = Timestamp.fromDate(DateTime(2026, 10, 30, 16, 40));
    expect(CustomerRefund.row(orderId: orderId, customerId: customerId, amount: 317.1, date: at), {
      'amount': 317.1,
      'date': at,
      'id': 'refund_o1',
      'isTopUp': true,
      'order_id': 'o1',
      'payment_method': 'Wallet',
      'payment_status': 'success',
      'transactionUser': 'customer',
      'user_id': 'c1',
      'note': 'Order amount refunded',
    });
  });
}
