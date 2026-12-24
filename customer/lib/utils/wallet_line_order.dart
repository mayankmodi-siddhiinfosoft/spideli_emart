import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/order_notification_opener.dart';

/// The order a wallet line opens when it is tapped: only the signed-in
/// customer's own order (its `authorID`, as for a Notification Center row,
/// [OrderNotificationOpener.isOwn]).
///
/// A referral line is paid for the order of the friend who used the code.
/// The Driver app wrote that order's id on it (rides, parcels and rentals
/// from 13 Oct 2026, deliveries from 17 Dec 2026), and tapping the line
/// opened the friend's order: their address, phone, items and receipt. New
/// referral lines carry no order id (21 Dec 2026); this covers the lines
/// already written.
abstract final class WalletLineOrder {
  /// The order [line] is about, with its `collection_name`
  /// ([FireStoreUtils.getOrderByIdFromAllCollections]), or null: no order id,
  /// no signed-in user ([uid]), not found, or someone else's order.
  static Future<Map<String, dynamic>?> find(WalletTransactionModel line, String? uid) async {
    final String orderId = (line.orderId ?? '').trim();
    if (orderId.isEmpty || (uid ?? '').trim().isEmpty) return null;
    final dynamic order = await FireStoreUtils.getOrderByIdFromAllCollections(orderId);
    if (order is! Map<String, dynamic>) return null;
    return OrderNotificationOpener.isOwn(order, uid) ? order : null;
  }
}
