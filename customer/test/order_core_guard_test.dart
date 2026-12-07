import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/gift_card_controller.dart';
import 'package:customer/controllers/redeem_gift_card_controller.dart';
import 'package:customer/controllers/wallet_controller.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/gift_cards_model.dart';
import 'package:customer/models/gift_cards_order_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/cart_attempt.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/store_subscription_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/wallet_checkout.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Loses the answer of a transaction: committed ([lost] 'after') or not.
class _LossyFirestore extends FakeFirebaseFirestore {
  String? lost;
  int sent = 0;

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    sent++;
    if (lost == 'before') throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    final T result = await super.runTransaction<T>(transactionHandler, timeout: timeout, maxAttempts: maxAttempts);
    if (lost == 'after') throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    return result;
  }
}

/// Spec F27 in the order core: one attempt, one debit, one order; an unanswered
/// request is not a failed one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _LossyFirestore db;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = _LossyFirestore();
    FireStoreUtils.fireStore = db;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    TransactionGuard.uid = () => 'u1';
    now = DateTime(2026, 12, 2);
    TransactionGuard.now = () => now;
    NetworkMonitor.probe = () async => true;
    await db.doc('users/u1').set({'id': 'u1', 'wallet_amount': 100});
  });

  WalletTransactionModel row(String id, {double amount = 40}) => WalletTransactionModel(id: id, amount: amount, userId: 'u1', isTopup: false, orderId: 'o1', paymentStatus: 'success');

  Future<WalletPayOutcome> pay({num amount = 40, FutureOr<void> Function()? onLate}) => FireStoreUtils.payFromWallet(
        amount: amount,
        userId: 'u1',
        walletTransaction: row(AttemptIds.of('cart#wallet', () => 'w${db.sent}')),
        orderWrites: [WalletOrderWrite.setKnownFields(db.collection('vendor_orders').doc('o1'), {'id': 'o1', 'status': 'Order Placed'})],
        scope: 'cart',
        onLate: onLate,
      );

  Future<num> balance() async => (await db.doc('users/u1').get()).data()!['wallet_amount'] as num;
  Future<int> rows() async => (await db.collection('wallet').get()).docs.length;

  group('payFromWallet', () {
    test('offline: nothing is sent', () async {
      NetworkMonitor.probe = () async => false;
      expect(await pay(), WalletPayOutcome.offline);
      expect(db.sent, 0);
      expect(await balance(), 100);
    });

    test('insufficient: nothing is written and another attempt is allowed', () async {
      expect(await pay(amount: 400), WalletPayOutcome.insufficient);
      expect(await rows(), 0);
      expect((await db.doc('vendor_orders/o1').get()).exists, isFalse);
      expect(TransactionGuard.pending, isEmpty);
      expect(await pay(), WalletPayOutcome.paid);
    });

    test('the answer is lost after the commit: paid, not failed', () async {
      db.lost = 'after';
      expect(await pay(), WalletPayOutcome.paid);
      expect(await balance(), 60);
      expect(TransactionGuard.pending, isEmpty);
      expect(AttemptIds.open('cart#wallet'), isNull);
    });

    test('no answer: unconfirmed, then the same row id, debited once', () async {
      db.lost = 'before';
      expect(await pay(), WalletPayOutcome.unconfirmed);
      final String? id = AttemptIds.open('cart#wallet');
      expect(TransactionGuard.pendingOf('cart')?.checks.single.path, 'wallet/$id');
      db.lost = null;
      // At once: it may still arrive.
      expect(await pay(), WalletPayOutcome.unconfirmed);
      expect(await balance(), 100);
      now = now.add(const Duration(minutes: 2));
      expect(await pay(), WalletPayOutcome.paid);
      expect((await db.doc('wallet/$id').get()).exists, isTrue);
      expect(await balance(), 60);
      expect(await rows(), 1);
    });

    test('a transaction run again after its commit debits nothing', () async {
      expect(await pay(), WalletPayOutcome.paid);
      expect(
        await FireStoreUtils.payFromWallet(amount: 40, userId: 'u1', walletTransaction: row('w0'), scope: 'again'),
        WalletPayOutcome.paid,
      );
      expect(await balance(), 60);
      expect(await rows(), 1);
    });

    test('a payment confirmed later runs what follows it', () async {
      int followed = 0;
      db.lost = 'before';
      expect(await pay(onLate: () => followed++), WalletPayOutcome.unconfirmed);
      db.lost = null;
      await db.doc('wallet/${AttemptIds.open('cart#wallet')}').set({'id': 'x'});
      await TransactionGuard.settlePending();
      expect(followed, 1);
    });

    test("the order's own refusal writes nothing", () async {
      final outcome = await FireStoreUtils.payFromWallet(
        amount: 40,
        userId: 'u1',
        walletTransaction: row('w9'),
        orderWrites: [WalletOrderWrite.setKnownFields(db.collection('vendor_orders').doc('o1'), {'id': 'o1'}, fromStored: (_) => throw StateError('already paid'))],
      );
      expect(outcome, WalletPayOutcome.failed);
      expect(await balance(), 100);
      expect(await rows(), 0);
    });
  });

  group('an order made already (WalletOrderWrite.create)', () {
    WalletOrderWrite create() => WalletOrderWrite.create(db.collection('vendor_orders').doc('o1'), {'id': 'o1', 'status': 'Order Placed'});
    Future<Object?> status() async => (await db.doc('vendor_orders/o1').get()).data()?['status'];

    test('is created when it is not there', () async {
      await FireStoreUtils.saveOnline([create()], scope: 'cart', id: 'o1', label: 'Order');
      expect(await status(), 'Order Placed');
    });

    test('keeps the status it has now when it is sent again', () async {
      await db.doc('vendor_orders/o1').set({'id': 'o1', 'status': 'Order Accepted'});
      await FireStoreUtils.saveOnline([create()], scope: 'cart', id: 'o1', label: 'Order');
      expect(await status(), 'Order Accepted');
    });

    test('is not paid for a second time', () async {
      await db.doc('vendor_orders/o1').set({'id': 'o1', 'status': 'Order Accepted'});
      expect(
        await FireStoreUtils.payFromWallet(amount: 40, userId: 'u1', walletTransaction: row('w1'), orderWrites: [create()], scope: 'cart'),
        WalletPayOutcome.paid,
      );
      expect(await status(), 'Order Accepted');
      expect(await balance(), 100);
      expect(await rows(), 0);
    });

    test('a new order is debited and created together', () async {
      expect(
        await FireStoreUtils.payFromWallet(amount: 40, userId: 'u1', walletTransaction: row('w1'), orderWrites: [create()], scope: 'cart'),
        WalletPayOutcome.paid,
      );
      expect(await status(), 'Order Placed');
      expect(await balance(), 60);
    });
  });

  group('cancelAndRefund', () {
    Future<void> cancel(String rowId) => FireStoreUtils.cancelAndRefund(
          orderWrites: [
            WalletOrderWrite.update(
              db.collection('rental_orders').doc('r1'),
              {'status': 'Cancelled'},
              fromStored: (stored) => stored['status'] == 'Cancelled' ? throw StateError('already cancelled') : const {},
            ),
          ],
          refundRow: row(rowId, amount: 25),
          amount: 25,
          userId: 'u1',
          scope: 'cancel:r1',
        );

    setUp(() => db.doc('rental_orders/r1').set({'status': 'Order Placed'}));

    test('the cancellation, the row and the credit go together, once', () async {
      db.lost = 'after';
      await cancel('ref1');
      db.lost = null;
      // The same attempt again: nothing more.
      await cancel('ref1');
      expect(await balance(), 125);
      expect((await db.doc('rental_orders/r1').get()).data()!['status'], 'Cancelled');
      expect(await rows(), 1);
    });

    test('a booking cancelled already is refused, without a refund', () async {
      await cancel('ref1');
      await expectLater(cancel('ref2'), throwsStateError);
      expect(await balance(), 125);
      expect(await rows(), 1);
    });
  });

  test('saveOnline creates in one transaction and reports no answer', () async {
    Future<void> save() => FireStoreUtils.saveOnline(
          [WalletOrderWrite.setKnownFields(db.collection('vendor_orders').doc('o2'), {'id': 'o2'})],
          scope: 'cart',
          id: 'o2',
          label: 'Order',
        );
    db.lost = 'before';
    await expectLater(save(), throwsA(isA<UnconfirmedException>()));
    expect(TransactionGuard.pendingOf('cart')?.checks.single.path, 'vendor_orders/o2');
    db.lost = null;
    now = now.add(const Duration(minutes: 2));
    await save();
    expect((await db.doc('vendor_orders/o2').get()).exists, isTrue);
  });

  group('gift card', () {
    GiftCardsOrderModel card() => GiftCardsOrderModel(id: 'g1', price: '30', giftCode: '1', giftPin: '2', redeem: false);

    setUp(() => db.doc('gift_purchases/g1').set({'id': 'g1', 'price': '30', 'redeem': false, 'message': 'hi'}));

    test('redeemed in one transaction: credited once, the card keeps its fields', () async {
      db.lost = 'after';
      await RedeemGiftCardController.credit(card(), 'u1');
      db.lost = null;
      expect(await balance(), 130);
      final data = (await db.doc('gift_purchases/g1').get()).data()!;
      expect([data['redeem'], data['message']], [true, 'hi']);
      await expectLater(RedeemGiftCardController.credit(card(), 'u1'), throwsA(isA<GiftCardRedeemedException>()));
      expect(await balance(), 130);
    });
  });

  test('a top-up the gateway took is credited once, however often it is saved', () async {
    final WalletTransactionModel topUp = WalletTransactionModel(id: 't1', amount: 500, userId: 'u1', isTopup: true, date: Timestamp.now());
    Future<void> record() => TransactionGuard.record(scope: 'wallet_topup:500', id: 't1', label: 'Wallet top-up', guard: 'wallet/t1', writes: WalletController.topUpWrites(topUp));
    db.lost = 'before';
    await expectLater(record(), throwsA(isA<UnconfirmedException>().having((e) => e.paid, 'paid', isTrue)));
    db.lost = null;
    Constant.userModel = UserModel(id: 'u1', walletAmount: 100);
    addTearDown(() => Constant.userModel = null);
    TransactionGuard.settled[FireStoreUtils.topUpScope] = FireStoreUtils.topUpSettled;
    await TransactionGuard.settlePending();
    expect(await balance(), 600);
    expect(Constant.userModel!.walletAmount, 600, reason: 'saved later: the checkouts see the new balance');
    await record();
    expect(await balance(), 600);
  });

  test('the balance of another account is not taken for this one', () async {
    Constant.userModel = UserModel(id: 'u1', walletAmount: 100);
    addTearDown(() => Constant.userModel = null);
    await db.doc('users/u2').set({'id': 'u2', 'wallet_amount': 900});
    await FireStoreUtils.refreshWalletAmount('u2');
    expect(Constant.userModel!.walletAmount, 100);
    await db.doc('users/u1').update({'wallet_amount': 250});
    await FireStoreUtils.refreshWalletAmount('u1');
    expect(Constant.userModel!.walletAmount, 250);
  });

  test('a gift card that cannot be built is refused before any gateway is opened', () {
    GiftCardController gift(String? validity) {
      final GiftCardController c = GiftCardController();
      c.selectedGiftCard.value = GiftCardsModel(id: 'g', title: 'Gift', expiryDay: validity);
      c.amountController.value.text = '1000';
      c.selectedPaymentMethod.value = 'stripe';
      return c;
    }

    expect(() => gift('').buildPurchase('u1'), throwsFormatException);
    final GiftCardController c = gift('10');
    final GiftCardPurchase purchase = c.buildPurchase('u1');
    expect(purchase.write.ref.path, 'gift_purchases/${purchase.card.id}');
    expect(purchase.write.create, isTrue);
    expect([purchase.price, purchase.write.data['giftId']], [1000.0, 'g']);
    expect(c.buildPurchase('u1').card.id, purchase.card.id, reason: 'one id however often it is tried');
  });

  test('a pause of a store subscription for other dates is another request', () async {
    await db.doc('vendor_subscriptions/s1').set({'id': 's1', 'status': 'active'});
    db.lost = 'before';
    await expectLater(StoreSubscriptionService.pause('s1', from: DateTime(2026, 12, 10), until: DateTime(2026, 12, 12)), throwsA(isA<UnconfirmedException>()));
    db.lost = null;
    await StoreSubscriptionService.pause('s1', from: DateTime(2026, 12, 20));
    final data = (await db.doc('vendor_subscriptions/s1').get()).data()!;
    expect(data['pausedFrom'], Timestamp.fromDate(DateTime(2026, 12, 20)));
    expect(data.containsKey('pausedUntil'), isFalse);
  });

  test('a pause already made is not made again', () async {
    await db.doc('vendor_subscriptions/s1').set({'id': 's1', 'status': 'active'});
    db.lost = 'after';
    await StoreSubscriptionService.pause('s1', from: DateTime(2026, 12, 10), until: DateTime(2026, 12, 12));
    expect(TransactionGuard.pending, isEmpty);
  });

  group('cart', () {
    late List<CartProductModel> saved;
    late int emptied;

    setUp(() {
      saved = [CartProductModel(id: 'p1', quantity: 2)];
      emptied = 0;
      CartAttempt.lines = () async => saved;
      CartAttempt.empty = () async => emptied++;
      CartAttempt.late.clear();
      CartAttempt.register();
    });

    Future<void> placedLater() async {
      await CartAttempt.remember(['o1', 'w1'], how: 'wallet|40');
      db.lost = 'before';
      await expectLater(
        TransactionGuard.run<void>(() => db.runTransaction<void>((t) async {}), scope: 'cart', id: 'w1', label: 'Order', checks: const [GuardCheck('wallet/w1')]),
        throwsA(isA<UnconfirmedException>()),
      );
      db.lost = null;
      await db.doc('wallet/w1').set({'id': 'w1'});
    }

    test('an order confirmed later empties the cart it came from', () async {
      await placedLater();
      await TransactionGuard.settlePending();
      expect(emptied, 1);
    });

    test('and no other cart', () async {
      await placedLater();
      saved = [CartProductModel(id: 'p9', quantity: 1)];
      await TransactionGuard.settlePending();
      expect(emptied, 0);
    });

    test('the same cart ordered another way is another attempt', () async {
      await CartAttempt.remember(['o1', 'w1'], how: 'wallet|40');
      expect(await CartAttempt.isFor('o1', how: 'wallet|40'), isTrue);
      expect(await CartAttempt.isFor('o1', how: 'cod|40'), isFalse);
    });

    test('no gateway is opened while a paid order is still to be saved', () async {
      AttemptIds.of('cart', () => 'o1');
      db.lost = 'before';
      await expectLater(
        TransactionGuard.record(scope: 'cart', id: 'o1', label: 'Order', guard: 'vendor_orders/o1', writes: const [GuardWrite.set('vendor_orders/o1', {'id': 'o1'})]),
        throwsA(isA<UnconfirmedException>()),
      );
      expect(await GatewayRequest.ready('cart'), isFalse);
      expect(await GatewayRequest.ready('cart', paidOnly: true), isFalse);
      // Another order (the cart of the paid one was emptied) may be paid.
      AttemptIds.done('cart');
      expect(await GatewayRequest.ready('cart'), isTrue);
      expect(await GatewayRequest.ready('cart', oneAtATime: true), isFalse);
    });

    test('offline: no gateway is opened', () async {
      NetworkMonitor.probe = () async => false;
      expect(await GatewayRequest.ready('cart'), isFalse);
      expect(await GatewayRequest.online(), isFalse);
    });
  });
}
