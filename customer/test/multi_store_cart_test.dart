// Client point 115 (24 Dec 2026): one cart with products from several stores
// of the same service, paid once, saved as one order per store.

import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cart_controller.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/platform_fee_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/cart_attempt.dart';
import 'package:customer/utils/multi_store_cart.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory, databaseFactorySqflitePlugin;

CartProductModel _line(String id, String vendor, String price, int qty) =>
    CartProductModel(id: id, name: id, price: price, discountPrice: '0', quantity: qty, extrasPrice: '0', vendorID: vendor, taxSetting: const []);

void main() {
  group('the admin\'s setting', () {
    test('on, 2 to 10 stores, 3 when not set; a few spellings read', () {
      expect(MultiStoreCartSettings.fromMap(null).storeLimit, 3);
      expect(MultiStoreCartSettings.fromMap({}).storeLimit, 3);
      expect(MultiStoreCartSettings.fromMap({'enabled': true, 'maxStores': 5}).storeLimit, 5);
      expect(MultiStoreCartSettings.fromMap({'isEnabled': true, 'max_stores': '4'}).storeLimit, 4);
      expect(MultiStoreCartSettings.fromMap({'enabled': true, 'maxStores': 1}).storeLimit, 2, reason: 'at least 2');
      expect(MultiStoreCartSettings.fromMap({'enabled': true, 'maxStores': 25}).storeLimit, 10, reason: 'at most 10');
      expect(MultiStoreCartSettings.fromMap({'enabled': false, 'maxStores': 5}).storeLimit, 1, reason: 'off: one store per cart');
      expect(MultiStoreCartSettings.fromMap({'status': 'off'}).storeLimit, 1);
      expect(MultiStoreCartSettings.fromMap({'enable': 0}).storeLimit, 1);
    });

    group('read and kept', () {
      final Future<MultiStoreCartSettings?> Function() realRead = MultiStoreCartSettings.read;
      MultiStoreCartSettings? answer;
      int reads = 0;
      DateTime now = DateTime(2026, 12, 24, 12);
      setUp(() async {
        SharedPreferences.setMockInitialValues({});
        await Preferences.initPref();
        MultiStoreCartSettings.forget();
        reads = 0;
        now = DateTime(2026, 12, 24, 12);
        MultiStoreCartSettings.clock = () => now;
        MultiStoreCartSettings.read = () async {
          reads++;
          return answer;
        };
      });
      tearDown(() {
        MultiStoreCartSettings.forget();
        MultiStoreCartSettings.clock = DateTime.now;
        MultiStoreCartSettings.read = realRead;
      });

      test('a good read is kept five minutes; the payment check reads again', () async {
        answer = MultiStoreCartSettings.fromMap({'enabled': true, 'maxStores': 2});
        expect((await MultiStoreCartSettings.current()).storeLimit, 2);
        expect((await MultiStoreCartSettings.current()).storeLimit, 2);
        expect(reads, 1);
        expect((await MultiStoreCartSettings.current(fresh: true)).storeLimit, 2);
        expect(reads, 2);
        now = now.add(const Duration(minutes: 6));
        await MultiStoreCartSettings.current();
        expect(reads, 3);
      });

      test('emulator, 24 Dec 2026: a failed read is never kept, and the last setting read stands', () async {
        answer = MultiStoreCartSettings.fromMap({'enabled': true, 'maxStores': 2});
        await MultiStoreCartSettings.current();
        now = now.add(const Duration(minutes: 6));
        answer = null; // offline, slow or refused
        expect((await MultiStoreCartSettings.current()).storeLimit, 2, reason: 'not the default 3');
        expect((await MultiStoreCartSettings.current()).storeLimit, 2);
        expect(reads, 3, reason: 'each call after a failure reads again');
        answer = MultiStoreCartSettings.fromMap({'enabled': true, 'maxStores': 4});
        expect((await MultiStoreCartSettings.current()).storeLimit, 4);
      });

      test('nothing read this run: the setting saved on the phone, else the default', () async {
        answer = null;
        expect((await MultiStoreCartSettings.current()).storeLimit, 3, reason: 'never read: the default');
        answer = MultiStoreCartSettings.fromMap({'enabled': false});
        expect((await MultiStoreCartSettings.current()).storeLimit, 1);
        MultiStoreCartSettings.forget(); // the app starts again
        answer = null;
        expect((await MultiStoreCartSettings.current()).storeLimit, 1, reason: 'the one saved on the phone');
      });
    });
  });

  group('adding a product', () {
    MultiStoreAdd add(List<String> cart, String vendor, {String? cartSection = 'food', String? section = 'food', int limit = 3}) =>
        MultiStoreCart.canAdd(cartVendorIds: cart, cartSectionId: cartSection, vendorId: vendor, sectionId: section, storeLimit: limit);

    test('another store of the same service, up to the limit', () {
      expect(add([], 'a'), MultiStoreAdd.sameStore);
      expect(add(['a', 'a'], 'a'), MultiStoreAdd.sameStore);
      expect(add(['a'], 'b'), MultiStoreAdd.newStore);
      expect(add(['a', 'b'], 'c'), MultiStoreAdd.newStore);
      expect(add(['a', 'b', 'c'], 'd'), MultiStoreAdd.overLimit);
      expect(add(['a', 'b', 'c'], 'b'), MultiStoreAdd.sameStore, reason: 'a store already in the cart');
      expect(add(['a'], 'b', limit: 1), MultiStoreAdd.overLimit, reason: 'switched off');
    });

    test('another service\'s product is not mixed in; an unknown service neither', () {
      expect(add(['a'], 'b', section: 'pharmacy'), MultiStoreAdd.otherService);
      expect(add(['a'], 'b', cartSection: null), MultiStoreAdd.otherService);
    });

    test('stores in the order their first product was added', () {
      final lines = [_line('1', 'b', '1', 1), _line('2', 'a', '1', 1), _line('3', 'b', '1', 1)];
      expect(MultiStoreCart.storeIds(lines, (CartProductModel l) => l.vendorID), ['b', 'a']);
      expect(MultiStoreCart.byStore(lines, (CartProductModel l) => l.vendorID).map((k, v) => MapEntry(k, v.map((l) => l.id).toList())), {
        'b': ['1', '3'],
        'a': ['2'],
      });
    });
  });

  group('shares to the cent', () {
    test('the tip, equally; the first store takes what rounding leaves', () {
      expect(MultiStoreCart.splitEvenly(1000, 3), [333.34, 333.33, 333.33]);
      expect(MultiStoreCart.splitEvenly(500, 2), [250, 250]);
      expect(MultiStoreCart.splitEvenly(0, 3), [0, 0, 0]);
    });

    test('a coupon for every store, by item total; the largest takes the rest', () {
      expect(MultiStoreCart.splitByWeight(300, [2000, 1000]), [200, 100]);
      final shares = MultiStoreCart.splitByWeight(100, [1, 1, 1]);
      expect(shares.fold<double>(0, (a, b) => a + b), closeTo(100, 1e-9));
      expect(MultiStoreCart.splitByWeight(90, [0, 0]), [45, 45]);
    });

    test('which coupons are for every store', () {
      for (final v in [null, '', 'all', 'ALL', '*']) {
        expect(MultiStoreCart.isForAllStores(v), isTrue, reason: '$v');
      }
      expect(MultiStoreCart.isForAllStores('v1'), isFalse);
    });

    test('an order\'s purchase size', () {
      expect(MultiStoreFields.countOf(null), 1);
      expect(MultiStoreFields.countOf({'multiStoreCount': 3}), 3);
      expect(MultiStoreFields.countOf({'multiStoreCount': '2'}), 2);
      final f = MultiStoreFields.of(orderIds: ['o1', 'o2'], storeNames: ['A', 'B']);
      expect(f, {'multiStorePurchaseId': 'o1', 'multiStoreCount': 2, 'multiStoreOrderIds': ['o1', 'o2'], 'multiStoreStoreNames': ['A', 'B']});
    });
  });

  group('the bill', () {
    late FakeFirebaseFirestore db;
    final DeliveryCharge charge = DeliveryCharge(minimumDeliveryChargesWithinKm: 5, minimumDeliveryCharges: 500, deliveryChargesPerKm: 100, vendorCanModify: true);
    final VendorModel storeA = VendorModel(id: 'vA', title: 'Chez Ama', latitude: 4.05, longitude: 9.70, deliveryCharge: charge);
    final VendorModel storeB = VendorModel(id: 'vB', title: 'Bole Market', latitude: 4.05, longitude: 9.70, deliveryCharge: DeliveryCharge(minimumDeliveryChargesWithinKm: 5, minimumDeliveryCharges: 700, deliveryChargesPerKm: 100, vendorCanModify: true));

    CartController cart() {
      final CartController controller = CartController();
      controller.selectedFoodType.value = 'Delivery';
      controller.selectedPaymentMethod.value = 'cod';
      controller.vendorModel.value = storeA;
      controller.cartStores.assignAll([storeA, storeB]);
      controller.userModel.value = UserModel(id: 'u1', walletAmount: 100000);
      controller.selectedAddress.value = ShippingAddress(location: UserLocation(latitude: 4.05, longitude: 9.7));
      return controller;
    }

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.sectionConstantModel = SectionModel(id: 's1');
      cartItem.assignAll([_line('rice', 'vA', '1100', 2), _line('soap', 'vB', '500', 2), _line('oil', 'vA', '800', 1)]);
    });

    tearDown(cartItem.clear);

    test('each store its own products and delivery; the cart shows the total', () async {
      final CartController controller = cart();
      expect(controller.isMultiStore, isTrue);
      await controller.calculatePrice();
      expect(controller.billWorkedOut, isTrue);
      final bills = controller.storeBills;
      expect(bills.map((b) => b.store.id), ['vA', 'vB']);
      expect(bills.map((b) => b.lines.map((l) => l.id).toList()), [
        ['rice', 'oil'],
        ['soap'],
      ]);
      expect(bills.map((b) => b.subTotal), [3000, 1000]);
      expect(bills.map((b) => b.deliveryCharge), [500, 700], reason: 'each store\'s own delivery charge');
      expect(controller.subTotal.value, 4000);
      expect(controller.deliveryCharges.value, 1200);
      expect(controller.totalAmount.value, 5200);
    });

    test('a store\'s coupon on its own products only', () async {
      final CartController controller = cart()..selectedCouponModel.value = CouponModel(id: 'c1', code: 'AMA10', discountType: 'Percentage', discount: '10', vendorID: 'vA');
      await controller.calculatePrice();
      expect(controller.storeBills.map((b) => b.couponAmount), [300, 0]);
      expect(controller.couponAmount.value, 300);
      expect(controller.couponBaseFor(controller.selectedCouponModel.value), 3000);
      expect(controller.totalAmount.value, 4900);
    });

    test('a coupon for every store is shared by item total', () async {
      final CartController controller = cart()..selectedCouponModel.value = CouponModel(id: 'c2', code: 'ALL400', discountType: 'Fix Price', discount: '400', vendorID: '');
      await controller.calculatePrice();
      expect(controller.storeBills.map((b) => b.couponAmount), [300, 100]);
      expect(controller.couponBaseFor(controller.selectedCouponModel.value), 4000);
      expect(controller.totalAmount.value, 4800);
    });

    test('the tip shared between the orders; the platform fee once, on the first', () async {
      Constant.sectionConstantModel = SectionModel(id: 's1', platformFee: PlatformFeeModel(fee: '150', enable: true));
      final CartController controller = cart()..deliveryTips.value = 301;
      await controller.calculatePrice();
      expect(controller.storeBills.map((b) => b.tip), [150.5, 150.5]);
      expect(controller.storeBills.map((b) => b.platformFee), [controller.platformFee.value, 0]);
      final double sum = controller.storeBills.fold(0.0, (a, b) => a + b.total);
      expect(controller.totalAmount.value, closeTo(sum, 1e-9), reason: 'paid once: the orders add up to it');
      expect(controller.platformFee.value, 150);
      expect(controller.totalAmount.value, closeTo(5200 + 301 + 150, 1e-9));
    });

    test('takeaway: no delivery, no tip', () async {
      final CartController controller = cart()
        ..selectedFoodType.value = 'TakeAway'
        ..deliveryTips.value = 200;
      await controller.calculatePrice();
      expect(controller.deliveryCharges.value, 0);
      expect(controller.storeBills.map((b) => b.tip), [0, 0]);
      expect(controller.totalAmount.value, 4000);
    });

    test('a store not loaded yet: no total, nothing can be paid', () async {
      final CartController controller = cart();
      controller.cartStores.assignAll([storeA]);
      await controller.calculatePrice();
      expect(controller.billWorkedOut, isFalse);
    });

    test('one store: the bill as ever, no store parts', () async {
      cartItem.assignAll([_line('rice', 'vA', '1100', 2)]);
      final CartController controller = cart();
      expect(controller.isMultiStore, isFalse);
      await controller.calculatePrice();
      expect(controller.storeBills, isEmpty);
      expect(controller.totalAmount.value, 2700);
    });

    testWidgets('paid once, cash on delivery: one order per store, linked as one purchase', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'), (call) async {
        switch (call.method) {
          case 'getDatabasesPath':
            return '/tmp';
          case 'openDatabase':
            return {'id': 1};
          case 'query':
            final String sql = '${(call.arguments as Map)['sql']}';
            return sql.contains('user_version') ? {'columns': ['user_version'], 'rows': [[3]]} : {'columns': <String>[], 'rows': <List<Object?>>[]};
        }
        return null;
      });
      databaseFactory = databaseFactorySqflitePlugin;
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      NetworkMonitor.probe = () async => true;
      FireStoreUtils.signedInUid = () => 'u1';
      TransactionGuard.reset();
      CartAttempt.lines = () async => cartItem.toList();
      CartAttempt.empty = () async {};
      for (final id in ['rice', 'soap', 'oil']) {
        await db.collection('vendor_products').doc(id).set({'id': id, 'name': id, 'quantity': -1, 'vendorID': id == 'soap' ? 'vB' : 'vA'});
      }
      await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
      final CartController controller = cart()..deliveryTips.value = 300;
      controller.selectedCouponModel.value = CouponModel(id: 'c1', code: 'AMA10', discountType: 'Percentage', discount: '10', vendorID: 'vA');
      await tester.runAsync(() async {
        await controller.calculatePrice();
        await controller.placeOrder();
      });
      await tester.pump(const Duration(milliseconds: 300));
      final orders = (await tester.runAsync(() => db.collection('vendor_orders').get()))!.docs.map((d) => d.data()).toList();
      expect(orders, hasLength(2));
      final a = orders.firstWhere((o) => o['vendorID'] == 'vA');
      final b = orders.firstWhere((o) => o['vendorID'] == 'vB');
      expect([for (final p in a['products'] as List) p['id']], ['rice', 'oil']);
      expect([for (final p in b['products'] as List) p['id']], ['soap']);
      expect(a['deliveryCharge'], '500.0');
      expect(b['deliveryCharge'], '700.0');
      expect(a['discount'], 300);
      expect(b['discount'], 0);
      expect(a['couponCode'], 'AMA10');
      expect(b['couponCode'], isNull);
      expect(a['tip_amount'] ?? a['tipAmount'], '150.0');
      expect(b['tip_amount'] ?? b['tipAmount'], '150.0');
      expect(a['payment_method'], 'cod');
      for (final o in [a, b]) {
        expect(o['multiStoreCount'], 2);
        expect(o['multiStorePurchaseId'], a['id']);
        expect(o['multiStoreOrderIds'], [a['id'], b['id']]);
        expect(o['multiStoreStoreNames'], ['Chez Ama', 'Bole Market']);
      }
      // The order-placed screen lists both orders, each under its store.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2 orders, one per store'), findsOneWidget);
      expect(find.text('Chez Ama'), findsOneWidget);
      expect(find.text('Bole Market'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      Get.reset();
    });
  });
}
