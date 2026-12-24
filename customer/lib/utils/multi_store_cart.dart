import 'dart:convert';
import 'dart:developer';

import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/preferences.dart';

/// Client point 115 (24 Dec 2026): one cart with products from several stores
/// of the same service. The customer pays once; one order is saved per store,
/// linked as one purchase by the fields below.
///
/// The admin switches it on or off and sets the most stores a cart may hold
/// (2 to 10) under Settings > Multi-store cart: `settings/multiStoreCart`
/// `{enabled, maxStores}` (a few other spellings are read as well). With no
/// setting the cart takes up to [defaultMaxStores] stores, as the website does.
class MultiStoreCartSettings {
  static const int defaultMaxStores = 3;
  static const int lowestMax = 2;
  static const int highestMax = 10;

  final bool enabled;
  final int maxStores;

  const MultiStoreCartSettings({required this.enabled, required this.maxStores});

  static const MultiStoreCartSettings fallback = MultiStoreCartSettings(enabled: true, maxStores: defaultMaxStores);

  /// Reads the admin's document; anything missing keeps the fallback.
  factory MultiStoreCartSettings.fromMap(Map<String, dynamic>? data) {
    if (data == null) return fallback;
    Object? first(List<String> names) {
      for (final String name in names) {
        if (data.containsKey(name) && data[name] != null) return data[name];
      }
      return null;
    }

    final Object? on = first(const ['enabled', 'isEnabled', 'enable', 'isEnable', 'active', 'status']);
    final bool enabled = switch (on) {
      bool b => b,
      num n => n != 0,
      String s => const ['true', '1', 'on', 'yes', 'enabled', 'active'].contains(s.trim().toLowerCase()),
      _ => fallback.enabled,
    };
    final Object? max = first(const ['maxStores', 'max_stores', 'maxStore', 'maximumStores', 'max', 'limit']);
    final int? parsed = switch (max) {
      num n => n.toInt(),
      String s => int.tryParse(s.trim()),
      _ => null,
    };
    return MultiStoreCartSettings(enabled: enabled, maxStores: (parsed ?? defaultMaxStores).clamp(lowestMax, highestMax));
  }

  /// The most stores this cart may hold now: 1 when the admin turned it off.
  int get storeLimit => enabled ? maxStores : 1;

  static const String collection = 'settings';
  static const List<String> docIds = ['multiStoreCart', 'multi_store_cart', 'multiStore'];

  static MultiStoreCartSettings? _cached;
  static DateTime? _readAt;
  static const Duration keep = Duration(minutes: 5);

  /// Replaced by tests: the admin's setting as read now ([fallback] when the
  /// admin has none), or null when it could not be read (offline, slow,
  /// refused).
  static Future<MultiStoreCartSettings?> Function() read = _read;

  /// Replaced by tests.
  static DateTime Function() clock = DateTime.now;

  /// Where the last setting read is kept on the phone.
  static const String savedKey = 'multiStoreCartSetting';

  /// The setting, read at most every [keep]; [fresh]: read now (the payment
  /// check). A read that fails is never kept (seen on the emulator, 24 Dec
  /// 2026: one failed read let a third store into a 2-store cart for five
  /// minutes): the next call reads again, and meanwhile the last setting read
  /// stands - this run's, else the one saved on the phone, else [fallback].
  static Future<MultiStoreCartSettings> current({bool fresh = false}) async {
    final DateTime now = clock();
    if (!fresh && _cached != null && _readAt != null && now.difference(_readAt!) < keep) return _cached!;
    final MultiStoreCartSettings? value = await read();
    if (value != null) {
      _cached = value;
      _readAt = now;
      await _save(value);
      return value;
    }
    return _cached ?? _saved() ?? fallback;
  }

  static void forget() {
    _cached = null;
    _readAt = null;
  }

  static Future<void> _save(MultiStoreCartSettings value) async {
    try {
      await Preferences.setString(savedKey, jsonEncode({'enabled': value.enabled, 'maxStores': value.maxStores}));
    } catch (e) {
      log('MultiStoreCartSettings save: $e');
    }
  }

  static MultiStoreCartSettings? _saved() {
    try {
      final String text = Preferences.getString(savedKey, defaultValue: '');
      if (text.isEmpty) return null;
      return MultiStoreCartSettings.fromMap(Map<String, dynamic>.from(jsonDecode(text) as Map));
    } catch (e) {
      return null;
    }
  }

  static Future<MultiStoreCartSettings?> _read() async {
    try {
      for (final String id in docIds) {
        final snap = await FireStoreUtils.fireStore.collection(collection).doc(id).get().timeout(const Duration(seconds: 10));
        if (snap.exists) return MultiStoreCartSettings.fromMap(snap.data());
      }
      return fallback;
    } catch (e) {
      log('MultiStoreCartSettings: $e');
      return null;
    }
  }

}

/// What adding a product from another store does to the cart.
enum MultiStoreAdd {
  /// Its store is already in the cart, or the cart is empty.
  sameStore,

  /// A new store of the same service, within the limit.
  newStore,

  /// The cart already holds the most stores the admin allows.
  overLimit,

  /// The cart holds another service's products.
  otherService,
}

abstract final class MultiStoreCart {
  /// Where adding a product of [vendorId] ([sectionId]) leaves a cart with
  /// [cartVendorIds] from [cartSectionId].
  static MultiStoreAdd canAdd({
    required List<String> cartVendorIds,
    required String? cartSectionId,
    required String vendorId,
    required String? sectionId,
    required int storeLimit,
  }) {
    final Set<String> stores = cartVendorIds.where((id) => id.isNotEmpty).toSet();
    if (stores.isEmpty || stores.contains(vendorId)) return MultiStoreAdd.sameStore;
    final bool sameService = (cartSectionId ?? '').isNotEmpty && cartSectionId == sectionId;
    if (!sameService) return MultiStoreAdd.otherService;
    if (stores.length >= storeLimit) return MultiStoreAdd.overLimit;
    return MultiStoreAdd.newStore;
  }

  /// The cart's store ids, in the order their first product was added.
  static List<String> storeIds<T>(Iterable<T> lines, String? Function(T line) vendorOf) {
    final List<String> ids = [];
    for (final T line in lines) {
      final String id = vendorOf(line) ?? '';
      if (!ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  /// The lines of each store, stores in [storeIds]'s order.
  static Map<String, List<T>> byStore<T>(Iterable<T> lines, String? Function(T line) vendorOf) {
    final Map<String, List<T>> groups = {};
    for (final T line in lines) {
      groups.putIfAbsent(vendorOf(line) ?? '', () => []).add(line);
    }
    return groups;
  }

  static double _cents(double v) => (v * 100).roundToDouble() / 100;

  /// [amount] in [parts] equal shares to the cent; the first takes what the
  /// rounding leaves, so the shares add up to [amount] exactly.
  static List<double> splitEvenly(double amount, int parts) {
    if (parts <= 0) return const [];
    final double share = (amount / parts * 100).floorToDouble() / 100;
    final List<double> shares = List.filled(parts, share);
    shares[0] = _cents(amount - share * (parts - 1));
    return shares;
  }

  /// [amount] shared by [weights] (each store's item total) to the cent; the
  /// largest weight takes what the rounding leaves.
  static List<double> splitByWeight(double amount, List<double> weights) {
    if (weights.isEmpty) return const [];
    final double sum = weights.fold(0.0, (a, b) => a + (b > 0 ? b : 0));
    if (sum <= 0) return splitEvenly(amount, weights.length);
    final List<double> shares = [for (final w in weights) _cents(amount * (w > 0 ? w : 0) / sum)];
    int largest = 0;
    for (int i = 1; i < weights.length; i++) {
      if (weights[i] > weights[largest]) largest = i;
    }
    final double rest = shares.fold(0.0, (a, b) => a + b) - shares[largest];
    shares[largest] = _cents(amount - rest);
    return shares;
  }

  /// A coupon for every store (the admin's, with no store of its own).
  static bool isForAllStores(String? couponVendorId) {
    final String v = (couponVendorId ?? '').trim().toLowerCase();
    return v.isEmpty || v == 'all' || v == 'any' || v == '*';
  }
}

/// The fields linking the orders of one purchase, on every order of it
/// (`vendor_orders`). A one-store order has none of them.
abstract final class MultiStoreFields {
  /// The purchase: the same id on each of its orders (the first order's id).
  static const String purchaseId = 'multiStorePurchaseId';

  /// How many orders (stores) the purchase has.
  static const String count = 'multiStoreCount';

  /// Every order id of the purchase, this one included, in store order.
  static const String orderIds = 'multiStoreOrderIds';

  /// The stores' names, in the same order, for the "Multi-store purchase" box.
  static const String storeNames = 'multiStoreStoreNames';

  static Map<String, dynamic> of({required List<String> orderIds, required List<String> storeNames}) => {
        purchaseId: orderIds.first,
        count: orderIds.length,
        MultiStoreFields.orderIds: orderIds,
        MultiStoreFields.storeNames: storeNames,
      };

  /// How many stores an order's purchase has: 1 when it is a one-store order.
  static int countOf(Map<String, dynamic>? order) {
    final Object? n = order?[count];
    final int value = n is num ? n.toInt() : int.tryParse('${n ?? ''}') ?? 1;
    return value < 1 ? 1 : value;
  }
}
