import 'package:cloud_firestore/cloud_firestore.dart' show DocumentSnapshot;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/vendor_model.dart';

/// One page of a store's `vendor_products`, as the shop screen loads them:
/// [size] documents at a time with `limit()` / `startAfterDocument()`, the
/// next page when the customer scrolls near the end.
class ProductPage {
  /// Documents read per page (12–20 asked for).
  static const int size = 16;

  /// The page's products this customer may see, of this store only.
  final List<ProductModel> products;

  /// The last document read, to start the next page after.
  final DocumentSnapshot<Map<String, dynamic>>? last;

  /// False once a page came back short: the store has no more products.
  final bool hasMore;

  const ProductPage({required this.products, required this.last, required this.hasMore});
}

/// How many products the store's subscription plan lets it show, or null for
/// no limit - the rule the shop screen always applied to the whole list.
int? storeItemLimit(VendorModel store) {
  final bool planApplies = (Constant.isSubscriptionModelApplied == true || store.adminCommission?.isEnabled == true) && store.subscriptionPlan != null;
  if (!planApplies) return null;
  final String limit = store.subscriptionPlan?.itemLimit ?? '0';
  if (limit == '-1') return null;
  return int.tryParse(limit) ?? 0;
}

/// [loaded] followed by the [page]'s products not already in it, cut at
/// [limit] when the store's plan has one.
List<ProductModel> appendProductPage(List<ProductModel> loaded, List<ProductModel> page, {int? limit}) {
  final Set<String?> ids = loaded.map((p) => p.id).toSet();
  final List<ProductModel> all = <ProductModel>[...loaded, ...page.where((p) => ids.add(p.id))];
  if (limit != null && all.length > limit) return all.sublist(0, limit < 0 ? 0 : limit);
  return all;
}

/// A store's products, paged in: [next] reads the page after the last one
/// read, appends what is new and works out whether there is more - none once
/// a page comes back short or the store's plan [limit] is reached.
class StoreProductPager {
  /// Reads the page after the given document (null: the first page).
  final Future<ProductPage> Function(DocumentSnapshot<Map<String, dynamic>>? after) read;

  /// The store's plan limit ([storeItemLimit]); null for none.
  final int? limit;

  StoreProductPager({required this.read, this.limit});

  List<ProductModel> loaded = <ProductModel>[];
  DocumentSnapshot<Map<String, dynamic>>? _last;
  bool hasMore = true;

  /// The next page: the products it added to [loaded] (none at the end).
  Future<List<ProductModel>> next() async {
    if (!hasMore) return const <ProductModel>[];
    final ProductPage page = await read(_last);
    _last = page.last;
    final int before = loaded.length;
    loaded = appendProductPage(loaded, page.products, limit: limit);
    hasMore = page.hasMore && (limit == null || loaded.length < limit!);
    return loaded.sublist(before);
  }

  /// Whether to read another page straight away rather than wait for the
  /// customer to scroll: a search must reach the whole catalogue, and a list
  /// the filters leave shorter than a page (or that a page did not grow)
  /// cannot be scrolled to ask for more.
  static bool keepLoading({required bool hasMore, required bool searching, required int shown, required int shownBefore}) {
    if (!hasMore) return false;
    return searching || shown < ProductPage.size || shown == shownBefore;
  }
}
