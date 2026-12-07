import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/dash_board_controller.dart';
import 'package:customer/models/gift_cards_order_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/dash_board_screens/dash_board_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The gift card was redeemed by someone else meanwhile.
class GiftCardRedeemedException implements Exception {
  const GiftCardRedeemedException();
}

class RedeemGiftCardController extends GetxController {
  Rx<TextEditingController> giftCodeController = TextEditingController().obs;
  Rx<TextEditingController> giftPinController = TextEditingController().obs;

  /// A redemption is running: the button waits.
  RxBool isRedeeming = false.obs;

  Future<void> redeem() async {
    if (isRedeeming.value) return;
    if (giftCodeController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please Enter Gift Code".tr);
      return;
    }
    if (giftPinController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please Enter Gift Pin".tr);
      return;
    }
    isRedeeming.value = true;
    ShowToastDialog.showLoader("Please wait...".tr);
    final int mark = TransactionGuard.mark();
    String? refusal;
    Object? error;
    try {
      await TransactionGuard.requireOnline();
      final GiftCardsOrderModel? card = await FireStoreUtils.checkRedeemCode(giftCodeController.value.text.replaceAll(" ", "")).timeout(const Duration(seconds: 15));
      if (card == null) {
        refusal = "Invalid Gift Code";
      } else if (card.redeem == true && TransactionGuard.pendingOf(scopeOf(card)) == null) {
        refusal = "Gift voucher already redeemed";
      } else if (card.giftPin != giftPinController.value.text) {
        refusal = "Gift Pin Invalid";
      } else if (card.expireDate!.toDate().isBefore(DateTime.now())) {
        refusal = "Gift Voucher expire";
      } else {
        await credit(card, FireStoreUtils.getCurrentUid());
      }
    } on GiftCardRedeemedException {
      refusal = "Gift voucher already redeemed";
    } catch (e) {
      log('gift card not redeemed: $e');
      error = e;
    } finally {
      isRedeeming.value = false;
      ShowToastDialog.closeLoader();
    }
    if (error != null) {
      TransactionGuard.show(error);
      return;
    }
    if (refusal != null) {
      ShowToastDialog.showToast(refusal.tr);
      return;
    }
    if (Constant.walletSetting == true && !TransactionGuard.leftSince(mark)) {
      Get.offAll(const DashBoardScreen());
      DashBoardController controller = Get.put(DashBoardController());
      controller.selectedIndex.value = 2;
    }
    ShowToastDialog.showToast("Voucher redeem successfully".tr);
  }

  static String scopeOf(GiftCardsOrderModel card) => 'redeem:${card.id}';

  /// The credit, its wallet row and the card's `redeem` flag in ONE
  /// transaction, which refuses a card already redeemed.
  static Future<void> credit(GiftCardsOrderModel card, String userId) async {
    final String scope = scopeOf(card);
    final num amount = num.tryParse('${card.price}') ?? 0;
    if (amount <= 0) throw StateError('gift card ${card.id} has no price');
    final WalletTransactionModel transactionModel = WalletTransactionModel(
      id: AttemptIds.of(scope, Constant.getUuid),
      amount: amount.toDouble(),
      date: Timestamp.now(),
      paymentMethod: "Wallet",
      transactionUser: "user",
      userId: userId,
      isTopup: true,
      note: "Gift Voucher",
      paymentStatus: "success",
    );
    Future<void> mail() => FireStoreUtils.sendTopUpMail(paymentMethod: "Gift Voucher", amount: card.price.toString(), tractionId: transactionModel.id.toString());
    await FireStoreUtils.cancelAndRefund(
      orderWrites: [
        WalletOrderWrite.update(
          FireStoreUtils.fireStore.collection(CollectionName.giftPurchases).doc(card.id),
          {'redeem': true},
          fromStored: (stored) => stored['redeem'] == true ? throw const GiftCardRedeemedException() : const {},
        ),
      ],
      refundRow: transactionModel,
      amount: amount,
      userId: userId,
      scope: scope,
      label: 'Gift card',
      onLate: mail,
    );
    await TransactionGuard.after(mail);
  }
}
