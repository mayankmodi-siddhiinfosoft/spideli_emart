import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/wallet_controller.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/order_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/wallet_line_order.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A wallet line opens its order only when the order is the signed-in
/// customer's own (21 Dec 2026). The Driver app wrote the order of the
/// friend who used the referral code on the referrer's line (rides, parcels
/// and rentals from 13 Oct 2026, deliveries from 17 Dec 2026), and tapping
/// that line opened the friend's order: address, phone, items, receipt.
void main() {
  late FakeFirebaseFirestore db;
  late String Function() uidBefore;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    uidBefore = TransactionGuard.uid;
    TransactionGuard.uid = () => 'me';
    // The friend's orders, one in each collection a line can open.
    await db.collection('vendor_orders').doc('o1').set({'id': 'o1', 'authorID': 'friend', 'address': {'address': '12 Rue X'}});
    await db.collection('rides').doc('r1').set({'id': 'r1', 'authorID': 'friend'});
    await db.collection('parcel_orders').doc('p1').set({'id': 'p1', 'authorID': 'friend'});
    await db.collection('rental_orders').doc('b1').set({'id': 'b1', 'authorID': 'friend'});
    await db.collection('provider_orders').doc('s1').set({'id': 's1', 'authorID': 'friend'});
    // The customer's own.
    await db.collection('vendor_orders').doc('o2').set({'id': 'o2', 'authorID': 'me'});
    await db.collection('rides').doc('r2').set({'id': 'r2', 'authorID': 'me'});
  });

  tearDown(() => TransactionGuard.uid = uidBefore);

  WalletTransactionModel line(String? orderId) => WalletTransactionModel(
      id: 'referral_$orderId',
      userId: 'me',
      amount: 500,
      isTopup: true,
      orderId: orderId,
      paymentMethod: 'Referral Amount',
      paymentStatus: 'success',
      note: 'You referral user has complete his this order #$orderId');

  group('WalletLineOrder.find', () {
    test('someone else\'s order, in any collection: none', () async {
      for (final String id in ['o1', 'r1', 'p1', 'b1', 's1']) {
        expect(await WalletLineOrder.find(line(id), 'me'), isNull, reason: id);
      }
    });

    test('the customer\'s own order: found, with its collection', () async {
      expect((await WalletLineOrder.find(line('o2'), 'me'))?['collection_name'], 'vendor_orders');
      expect((await WalletLineOrder.find(line('r2'), 'me'))?['collection_name'], 'rides');
      // The friend opens their own order.
      expect((await WalletLineOrder.find(line('o1'), 'friend'))?['collection_name'], 'vendor_orders');
    });

    test('no order id (a referral line from now on), no such order or no signed-in user: none', () async {
      expect(await WalletLineOrder.find(line(null), 'me'), isNull);
      expect(await WalletLineOrder.find(line(''), 'me'), isNull);
      expect(await WalletLineOrder.find(line('nope'), 'me'), isNull);
      expect(await WalletLineOrder.find(line('o2'), ''), isNull);
      expect(await WalletLineOrder.find(line('o2'), null), isNull);
    });
  });

  testWidgets('tapping a referral line written with the friend\'s order opens nothing', (tester) async {
    final CurrencyModel? currencyBefore = Constant.currencyModel;
    Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
    addTearDown(() => Constant.currencyModel = currencyBefore);
    addTearDown(Get.reset);
    final _Pushes pushes = _Pushes();
    final WalletController controller = WalletController();
    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      navigatorObservers: [pushes],
      home: Scaffold(body: Builder(builder: (context) => const WalletScreen().transactionCard(context, controller, line('o1')))),
    ));
    await tester.pump();
    pushes.routes.clear();

    await tester.tap(find.text('You referral user has complete his this order #o1'));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(pushes.routes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  // The check must not stop a customer's own lines: the driver's cashback
  // line carries the customer's own order and still opens it.
  testWidgets('a line for the customer\'s own order still opens it; the friend\'s ride does not', (tester) async {
    final CurrencyModel? currencyBefore = Constant.currencyModel;
    Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
    addTearDown(() => Constant.currencyModel = currencyBefore);
    final GlobalKey<NavigatorState> keyBefore = Get.key;
    addTearDown(() => Get.addKey(keyBefore));
    addTearDown(Get.reset);
    // Get.to pushes on this navigator, which records the route and builds no
    // details screen.
    final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
    Get.addKey(nav);
    final WalletController controller = WalletController();
    final WalletTransactionModel cashback = WalletTransactionModel(
        id: 'cashback_o2', userId: 'me', amount: 50, isTopup: true, orderId: 'o2', paymentMethod: 'Cashback Amount', paymentStatus: 'success', note: 'Cashback Amount');
    await tester.pumpWidget(MaterialApp(
      theme: DsTheme.light(),
      home: _RecordingNavigator(
        key: nav,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (context) => Scaffold(
            body: Column(children: [
              const WalletScreen().transactionCard(context, controller, line('r1')),
              const WalletScreen().transactionCard(context, controller, cashback),
            ]),
          ),
        ),
      ),
    ));
    final List<Route<dynamic>> pushed = (nav.currentState! as _RecordingNavigatorState).pushed;
    Future<void> tapLine(String text) async {
      await tester.tap(find.text(text));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tapLine('You referral user has complete his this order #r1');
    expect(pushed, isEmpty);

    await tapLine('Cashback Amount');
    expect(pushed.map((r) => r.settings.name), ['/OrderDetailsScreen']);
    expect(((pushed.single.settings.arguments as Map)['orderModel'] as OrderModel).id, 'o2');
  });
}

class _Pushes extends NavigatorObserver {
  final List<Route<dynamic>> routes = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => routes.add(route);
}

/// A navigator that records what is pushed on it and opens nothing.
class _RecordingNavigator extends Navigator {
  const _RecordingNavigator({super.key, super.onGenerateRoute});

  @override
  NavigatorState createState() => _RecordingNavigatorState();
}

class _RecordingNavigatorState extends NavigatorState {
  final List<Route<dynamic>> pushed = [];

  @override
  Future<T?> push<T extends Object?>(Route<T> route) {
    pushed.add(route);
    return Future<T?>.value();
  }
}
