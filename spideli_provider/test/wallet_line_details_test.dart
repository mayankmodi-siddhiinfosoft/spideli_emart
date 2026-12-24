import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';
import 'package:spideliprovider/model/topupTranHistory.dart';
import 'package:spideliprovider/ui/wallet/wallet_screen.dart';
import 'package:spideliprovider/utils/booking_settlement.dart';
import 'package:spideliprovider/utils/plan_purchase.dart';
import 'package:spideliprovider/utils/product_service_commission.dart';

/// The wallet line's details sheet (17 Dec 2026): a plan bought from the
/// wallet read "Admin commission Deducted" and offered "View Booking" on a
/// plan purchase id; a booking's extra charges read "Order Amount".
void main() {
  TopupTranHistoryModel line(String note, {bool topUp = false, String orderId = 'order1'}) => TopupTranHistoryModel.fromJson({
        'user_id': 'p1',
        'amount': 5000,
        'isTopUp': topUp,
        'note': note,
        'payment_method': 'wallet',
        'transactionUser': 'provider',
        'serviceType': 'ondemand-service',
        'order_id': orderId,
        'payment_status': 'success',
        'date': Timestamp.fromDate(DateTime(2026, 12, 17, 9)),
      }, docId: 'w1');

  setUp(() {
    Get.addTranslations({'en': enUS, 'fr': frFR, 'ar': lnAr});
    Get.locale = const Locale('en', 'US');
  });
  tearDown(() => Get.locale = const Locale('en', 'US'));

  test('the notes the app writes keep the names the code uses', () {
    expect(PlanPurchase.walletNote, 'Subscription amount debit');
    expect(BookingSettlement.amountNote, 'Booking Amount');
    expect(BookingSettlement.extraChargesNote, 'Booking Extra charges');
  });

  test('a plan bought from the wallet: its own name, and no booking to open', () {
    final TopupTranHistoryModel plan = line(PlanPurchase.walletNote, orderId: 'plan_purchase_1');
    expect(WalletScreen.detailTitle(plan), 'Subscription amount debit');
    expect(WalletScreen.detailTitle(plan), isNot('Admin commission Deducted'));
    expect(WalletScreen.opensBooking(plan), isFalse);
  });

  test('a booking\'s amount and its extra charges: their own names, with the booking to open', () {
    final TopupTranHistoryModel amount = line(BookingSettlement.amountNote, topUp: true);
    final TopupTranHistoryModel extra = line(BookingSettlement.extraChargesNote, topUp: true);
    expect(WalletScreen.detailTitle(amount), 'Booking Amount');
    expect(WalletScreen.detailTitle(extra), 'Booking Extra charges');
    expect(WalletScreen.opensBooking(amount), isTrue);
    expect(WalletScreen.opensBooking(extra), isTrue);
  });

  test('the commission and other lines as before', () {
    expect(WalletScreen.detailTitle(line(ProductServiceCommission.deductedNote)), ProductServiceCommission.deductedNote);
    expect(WalletScreen.detailTitle(line('Something the website wrote', topUp: true)), 'Order Amount');
    expect(WalletScreen.detailTitle(line('Something the website wrote')), 'Admin commission Deducted');
    // A client's subscription (client point 114): no booking either.
    final TopupTranHistoryModel subscription = line('Subscription payment', topUp: true, orderId: 'ps_abc');
    expect(WalletScreen.detailTitle(subscription), 'Subscription payment');
    expect(WalletScreen.opensBooking(subscription), isFalse);
    // No order id: nothing to open.
    expect(WalletScreen.opensBooking(line(ProductServiceCommission.deductedNote, orderId: ' ')), isFalse);
  });

  test('the names are translated', () {
    Get.locale = const Locale('fr');
    expect(WalletScreen.detailTitle(line(PlanPurchase.walletNote)), frFR['Subscription amount debit']);
    expect(WalletScreen.detailTitle(line(BookingSettlement.extraChargesNote, topUp: true)), frFR['Booking Extra charges']);
    Get.locale = const Locale('ar');
    expect(WalletScreen.detailTitle(line(PlanPurchase.walletNote)), lnAr['Subscription amount debit']);
    expect(lnAr['Subscription amount debit'], isNot('Subscription amount debit'));
  });
}
