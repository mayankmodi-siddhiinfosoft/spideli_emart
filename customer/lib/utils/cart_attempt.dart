import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:customer/models/cart_product_model.dart';
import 'package:customer/service/database_helper.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The order being placed from the cart (spec F27): which cart it is for, so
/// that an order only confirmed later (the app may have been closed since)
/// empties the cart it came from, and no other.
abstract final class CartAttempt {
  static const String scope = 'cart';
  static const String storeKey = 'cartAttempt';

  /// The saved cart and its emptying. Replaced by tests.
  static Future<List<CartProductModel>> Function() lines = () => DatabaseHelper.instance.fetchCartProducts();
  static Future<void> Function() empty = () => DatabaseHelper.instance.deleteAllCartProducts();

  /// What is left to do for an order the gateway was paid for, once it is
  /// saved, while the app still runs. By order id.
  static final Map<String, FutureOr<void> Function()> late = {};

  static void register() => TransactionGuard.settled[scope] = _settled;

  /// Remembers that [ids] (the order, and the wallet row paying for it) are for
  /// the cart as it is now, ordered as [how] says (method, total).
  static Future<void> remember(List<String> ids, {String how = ''}) async {
    try {
      final String text = jsonEncode({'ids': ids, 'cart': _signature(await lines()), 'how': how});
      await (await SharedPreferences.getInstance()).setString(storeKey, text);
    } catch (e) {
      log('cart attempt not kept: $e');
    }
  }

  /// Whether [id] is for the cart as it is now (and ordered as [how] says).
  static Future<bool> isFor(String id, {String? how}) async {
    try {
      final stored = jsonDecode((await SharedPreferences.getInstance()).getString(storeKey) ?? '{}');
      final Object? ids = stored is Map ? stored['ids'] : null;
      return ids is List && ids.contains(id) && (how == null || stored['how'] == how) && stored['cart'] == _signature(await lines());
    } catch (e) {
      log('cart attempt not read: $e');
      return false;
    }
  }

  /// Empties the cart when [id] is for it.
  static Future<void> emptyFor(String id) async {
    if (await isFor(id)) await empty();
  }

  static Future<void> _settled(PendingTransaction t, bool done) async {
    final step = late.remove(t.id);
    if (!done) return;
    await emptyFor(t.id);
    await step?.call();
  }

  static String _signature(List<CartProductModel> cart) => ([
        for (final line in cart) jsonEncode([line.id, line.quantity, line.extras, line.addons?.map((e) => e.toJson()).toList()]),
      ]..sort())
          .join('|');
}
