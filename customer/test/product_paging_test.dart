import 'package:cloud_firestore/cloud_firestore.dart' show DocumentSnapshot;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/admin_commission_model.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/subscription_plan_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/utils/product_paging.dart';
import 'package:flutter_test/flutter_test.dart';

/// The shop screen pages a store's `vendor_products` in with `limit()` and
/// `startAfterDocument()`: 16 at a time, the next page on scroll, never past
/// the store's plan limit, and the whole catalogue only while searching.
class _Doc implements DocumentSnapshot<Map<String, dynamic>> {
  _Doc(this.id);

  @override
  final String id;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A store of [count] products read [ProductPage.size] at a time, as the
/// paged query returns them; records the cursor each read starts after.
class _FakeStore {
  _FakeStore(int count) : products = List.generate(count, (i) => ProductModel(id: 'p$i', vendorID: 'store-1', categoryID: 'c${i % 3}', name: 'Product $i'));

  final List<ProductModel> products;
  final List<String?> cursors = <String?>[];

  Future<ProductPage> read(DocumentSnapshot<Map<String, dynamic>>? after) async {
    cursors.add(after?.id);
    final int start = after == null ? 0 : products.indexWhere((p) => p.id == after.id) + 1;
    final List<ProductModel> page = products.skip(start).take(ProductPage.size).toList();
    return ProductPage(products: page, last: page.isEmpty ? after : _Doc(page.last.id!), hasMore: page.length == ProductPage.size);
  }
}

void main() {
  test('a page is 12-20 products', () {
    expect(ProductPage.size, inInclusiveRange(12, 20));
  });

  group('StoreProductPager', () {
    test('each page starts after the last document of the one before', () async {
      final _FakeStore store = _FakeStore(40);
      final StoreProductPager pager = StoreProductPager(read: store.read);
      expect((await pager.next()).map((p) => p.id), List.generate(16, (i) => 'p$i'));
      expect((await pager.next()).first.id, 'p16');
      expect(store.cursors, [null, 'p15']);
      expect(pager.loaded.length, 32);
      expect(pager.hasMore, isTrue);
    });

    test('a short page is the end: no further read', () async {
      final _FakeStore store = _FakeStore(20);
      final StoreProductPager pager = StoreProductPager(read: store.read);
      await pager.next();
      await pager.next();
      expect(pager.loaded.length, 20);
      expect(pager.hasMore, isFalse);
      expect(await pager.next(), isEmpty);
      expect(store.cursors.length, 2);
    });

    test('the store plan limit stops the paging', () async {
      final _FakeStore store = _FakeStore(100);
      final StoreProductPager pager = StoreProductPager(read: store.read, limit: 20);
      await pager.next();
      final List<ProductModel> second = await pager.next();
      expect(pager.loaded.length, 20);
      expect(second.length, 4);
      expect(pager.hasMore, isFalse);
      expect(store.cursors.length, 2);
    });

    test('a store with no products ends at once', () async {
      final StoreProductPager pager = StoreProductPager(read: _FakeStore(0).read);
      expect(await pager.next(), isEmpty);
      expect(pager.hasMore, isFalse);
    });
  });

  group('keepLoading', () {
    test('waits for the scroll once a page of products is showing', () {
      expect(StoreProductPager.keepLoading(hasMore: true, searching: false, shown: 16, shownBefore: 0), isFalse);
    });

    test('reads on while the filters leave too few to scroll', () {
      expect(StoreProductPager.keepLoading(hasMore: true, searching: false, shown: 5, shownBefore: 0), isTrue);
    });

    test('reads on when a page added nothing to what is shown', () {
      expect(StoreProductPager.keepLoading(hasMore: true, searching: false, shown: 20, shownBefore: 20), isTrue);
    });

    test('reads the whole catalogue while searching', () {
      expect(StoreProductPager.keepLoading(hasMore: true, searching: true, shown: 40, shownBefore: 10), isTrue);
    });

    test('stops at the end of the store', () {
      expect(StoreProductPager.keepLoading(hasMore: false, searching: true, shown: 0, shownBefore: 0), isFalse);
    });
  });

  group('appendProductPage', () {
    final List<ProductModel> loaded = [ProductModel(id: 'a'), ProductModel(id: 'b')];

    test('adds the new products in order, once each', () {
      expect(appendProductPage(loaded, [ProductModel(id: 'b'), ProductModel(id: 'c')]).map((p) => p.id), ['a', 'b', 'c']);
    });

    test('cuts at the limit', () {
      expect(appendProductPage(loaded, [ProductModel(id: 'c'), ProductModel(id: 'd')], limit: 3).map((p) => p.id), ['a', 'b', 'c']);
    });
  });

  group('storeItemLimit (the store plan, from its own vendors document)', () {
    tearDown(() => Constant.isSubscriptionModelApplied = false);

    test('no plan: no limit', () {
      expect(storeItemLimit(VendorModel()), isNull);
    });

    test('an unlimited plan', () {
      Constant.isSubscriptionModelApplied = true;
      expect(storeItemLimit(VendorModel()..subscriptionPlan = SubscriptionPlanModel(itemLimit: '-1')), isNull);
    });

    test('a plan of 30 items', () {
      Constant.isSubscriptionModelApplied = true;
      expect(storeItemLimit(VendorModel()..subscriptionPlan = SubscriptionPlanModel(itemLimit: '30')), 30);
    });

    test('the store commission plan applies too', () {
      expect(storeItemLimit(VendorModel(adminCommission: AdminCommission(isEnabled: true))..subscriptionPlan = SubscriptionPlanModel(itemLimit: '12')), 12);
    });

    test('a plan that is not in force does not limit', () {
      expect(storeItemLimit(VendorModel()..subscriptionPlan = SubscriptionPlanModel(itemLimit: '12')), isNull);
    });
  });
}
