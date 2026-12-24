import 'package:get/get.dart';

/// Client point 115 (24 Dec 2026): an order of a purchase from several stores
/// (the Customer app's `multiStoreCount`): a "Multi-store · n" label on the
/// orders list and a note on the order page.
abstract final class MultiStoreNote {
  static const String badgeKey = 'Multi-store · @count';
  static const String messageKey =
      'The customer bought from @count stores at once and paid once. This order holds only your products, with your share of the delivery charge, discount and tip.';

  static String badge(int count) => badgeKey.trParams({'count': '$count'});

  static String message(int count) => messageKey.trParams({'count': '$count'});
}
