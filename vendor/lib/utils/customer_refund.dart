import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/order_model.dart';

/// What the customer gets back when the store rejects or cancels a prepaid
/// order - the rule the panels use, so the order is refunded the same
/// whichever side ends it:
///
/// * cash on delivery (`payment_method` `cod`): nothing;
/// * the order's `wallet` debit rows for the customer ([isWalletDebit])
///   when there are some, else the order's bill;
/// * once only: never when the customer already has a refund row above 0
///   for the order - the row is [rowId], the id the panels write too.
///
/// Pure: [FireStoreUtils.refundCustomerForOrder] reads the rows, decides with
/// this, and writes the row and the new balance in one transaction.
abstract final class CustomerRefund {
  /// The refund row's id, written by this app and the panels alike.
  static String rowId(String orderId) => 'refund_$orderId';

  /// The note of the refund row.
  static const String note = 'Order amount refunded';

  /// The note of the customer app's row when an order is paid from the
  /// wallet, in English: the app writes it in its own language
  /// ([isWalletDebit]).
  static const String debitNote = 'Order Amount debited';

  /// Whether an order paid this way is refunded at all: not cash on delivery.
  static bool appliesTo(String? paymentMethod) {
    final String method = (paymentMethod ?? '').trim().toLowerCase();
    return method.isNotEmpty && method != 'cod';
  }

  static double _amount(Map<String, dynamic> row) => (double.tryParse('${row['amount'] ?? ''}') ?? 0).abs();

  /// A refund of the order to [customerId] above 0: the panels' row
  /// ([rowId]), or one an older build wrote under another id ("Order Refund
  /// success"). The store's own reversal rows ("Order amount refunded to
  /// customer") belong to the store's owner and are not top-ups.
  static bool isRefundRow(String id, Map<String, dynamic>? row, {required String customerId, required String orderId}) {
    if (row == null || row['user_id'] != customerId || row['isTopUp'] != true || _amount(row) <= 0) return false;
    return id == rowId(orderId) || '${row['note'] ?? ''}'.toLowerCase().contains('refund');
  }

  /// Whether some row among the order's `wallet` rows already refunds it.
  static bool alreadyRefunded(Iterable<(String, Map<String, dynamic>)> rows, {required String customerId, required String orderId}) =>
      rows.any((r) => isRefundRow(r.$1, r.$2, customerId: customerId, orderId: orderId));

  /// Whether [row], one of the order's rows, is the customer's payment from
  /// the wallet, by the fields the customer app writes on it: `payment_method`
  /// wallet, `transactionUser` customer, `isTopUp` false. Its note is written
  /// in the app's language ("Montant de la commande débité" in French), so
  /// the note alone missed it; a row with the English [debitNote] still counts
  /// whatever else it holds, as it always did.
  static bool isWalletDebit(Map<String, dynamic> row) =>
      row['note'] == debitNote ||
      ('${row['payment_method'] ?? ''}'.trim().toLowerCase() == 'wallet' && row['transactionUser'] == 'customer' && row['isTopUp'] == false);

  /// What the customer paid from the wallet for the order: its
  /// [isWalletDebit] rows for [customerId].
  static double paidFromWallet(Iterable<(String, Map<String, dynamic>)> rows, {required String customerId}) {
    double paid = 0;
    for (final (_, Map<String, dynamic> row) in rows) {
      if (row['user_id'] != customerId || row['isTopUp'] == true || !isWalletDebit(row)) continue;
      paid += _amount(row);
    }
    return paid;
  }

  static double _num(dynamic value) => double.tryParse('${value ?? ''}'.trim()) ?? 0;

  /// The order's bill, for an order paid another way (card, mobile money):
  /// the item subtotal less the coupon and special discounts, plus the taxes,
  /// the delivery charge, the tip, packaging and the platform fee - the
  /// customer app's checkout total. Rounded to [decimals].
  static double billTotal(OrderModel order, {int decimals = 2}) {
    double subTotal = 0;
    for (final line in order.products ?? const []) {
      subTotal += line.unitPrice * _num(line.quantity) + line.addonsTotal;
    }
    final double coupon = _num(order.discount);
    final double special = _num(order.specialDiscount?['special_discount']);
    final double discount = coupon + special;
    final double ratio = subTotal > 0 && discount > 0 ? discount / subTotal : 0;

    double tax = 0;
    if (order.taxScope == 'product') {
      for (final line in order.products ?? const []) {
        final double qty = _num(line.quantity);
        final double itemAmount = line.unitPrice * qty + line.addonsTotal;
        final double discounted = itemAmount - itemAmount * ratio;
        for (final t in line.taxSetting ?? const []) {
          tax += Constant.calculateTax(amount: discounted.toString(), taxModel: t) * (t.type == 'fix' ? qty : 1);
        }
      }
    }
    if (order.taxScope == 'order') {
      for (final t in order.taxSetting ?? const []) {
        tax += Constant.calculateTax(amount: (subTotal - discount).toString(), taxModel: t);
      }
    }

    final double delivery = _num(order.deliveryCharge);
    final double tip = _num(order.tipAmount);
    final double packaging = order.packagingChargeEnable == true ? _num(order.vendor?.packagingCharge) : 0;
    final double platformFee = _num(order.platformFee);
    if (order.takeAway != true && order.vendor?.isSelfDelivery != true) {
      for (final t in order.driverDeliveryTax ?? const []) {
        tax += Constant.calculateTax(amount: delivery.toString(), taxModel: t);
      }
    }
    if (packaging > 0) {
      for (final t in order.packagingTax ?? const []) {
        tax += Constant.calculateTax(amount: packaging.toString(), taxModel: t);
      }
    }
    if (platformFee > 0) {
      for (final t in order.platformTax ?? const []) {
        tax += Constant.calculateTax(amount: platformFee.toString(), taxModel: t);
      }
    }

    final double total = (subTotal - discount) + tax + delivery + tip + packaging + platformFee;
    return total <= 0 ? 0 : double.parse(total.toStringAsFixed(decimals < 0 ? 0 : decimals));
  }

  /// The refund: what was paid from the wallet when the order has debit rows,
  /// else the bill ([billTotal]).
  static double amountFor({required OrderModel order, required double paidFromWallet, int decimals = 2}) =>
      paidFromWallet > 0 ? paidFromWallet : billTotal(order, decimals: decimals);

  /// The customer's balance after the refund. Some customers hold
  /// `wallet_amount` as text, so it is read whatever it is and written back
  /// as a number (an increment on a text field would overwrite it).
  static num newBalance(dynamic stored, double amount) => (num.tryParse('${stored ?? ''}'.trim()) ?? 0) + amount;

  /// The refund row, as the panels write it.
  static Map<String, dynamic> row({required String orderId, required String customerId, required double amount, required Timestamp date}) => {
    'amount': amount,
    'date': date,
    'id': rowId(orderId),
    'isTopUp': true,
    'order_id': orderId,
    'payment_method': 'Wallet',
    'payment_status': 'success',
    'transactionUser': 'customer',
    'user_id': customerId,
    'note': note,
  };
}
