import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/dash_board_controller.dart';
import 'package:customer/models/gift_cards_order_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/dash_board_screens/dash_board_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The gift card was redeemed by someone else meanwhile.
class GiftCardRedeemedException implements Exception {
  const GiftCardRedeemedException();
}

/// A translation key, and its parameters, saying why a card is refused.
class GiftCardRefusal {
  final String key;
  final Map<String, String>? params;
  const GiftCardRefusal(this.key, [this.params]);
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
    Map<String, String>? refusalParams;
    Object? error;
    try {
      await TransactionGuard.requireOnline();
      await RegionService.ensureLoaded();
      final GiftCardsOrderModel? card = await FireStoreUtils.checkRedeemCode(giftCodeController.value.text.replaceAll(" ", "")).timeout(const Duration(seconds: 15));
      final GiftCardRefusal? refused = refusalFor(card, giftPinController.value.text, RegionService.customerRegionId);
      if (refused != null) {
        refusal = refused.key;
        refusalParams = refused.params;
      } else {
        await credit(card!, FireStoreUtils.getCurrentUid());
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
      ShowToastDialog.showToast(refusalParams == null ? refusal.tr : refusal.trParams(refusalParams));
      return;
    }
    if (Constant.walletSetting == true && !TransactionGuard.leftSince(mark)) {
      if (Constant.sectionConstantModel != null) {
        // Inside a store section: its dashboard, on the Wallet tab.
        Get.offAll(const DashBoardScreen());
        DashBoardController controller = Get.put(DashBoardController());
        controller.selectedIndex.value = 2;
      } else {
        // Opened from the main Profile or Spideli Finance: no section is
        // open, and the section dashboard cannot be built without one (it
        // failed with a null check after the card was credited). The
        // wallet on its own, as the home's menu bar opens it.
        Get.off(() => const WalletScreen(showBack: true));
      }
    }
    ShowToastDialog.showToast("Voucher redeem successfully".tr);
  }

  static String scopeOf(GiftCardsOrderModel card) => 'redeem:${card.id}';

  /// Why [card] cannot be redeemed with [pin] by a customer in
  /// [customerRegionId], or null when it can. The region comes last (spec
  /// F45), and a refusal writes nothing.
  static GiftCardRefusal? refusalFor(GiftCardsOrderModel? card, String pin, String? customerRegionId, {DateTime? now}) {
    if (card == null) return const GiftCardRefusal("Invalid Gift Code");
    if (card.redeem == true && TransactionGuard.pendingOf(scopeOf(card)) == null) return const GiftCardRefusal("Gift voucher already redeemed");
    if (card.giftPin != pin) return const GiftCardRefusal("Gift Pin Invalid");
    if (card.expireDate!.toDate().isBefore(now ?? DateTime.now())) return const GiftCardRefusal("Gift Voucher expire");
    if (!card.usableIn(customerRegionId)) return GiftCardRefusal(wrongRegion, {'region': regionName(card.regionId)});
    return null;
  }

  /// Spec F45: a card bought in one region, redeemed in another.
  static const String wrongRegion = 'This gift card can only be used in @region.';

  /// A region's name for the customer, else its id.
  static String regionName(String? regionId) {
    final String? name = RegionService.regionById(regionId)?.name;
    return (name == null || name.trim().isEmpty) ? (regionId ?? '') : name.trim();
  }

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
