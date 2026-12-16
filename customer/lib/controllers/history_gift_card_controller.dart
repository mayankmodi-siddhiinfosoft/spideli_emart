import 'package:customer/utils/region_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/gift_cards_order_model.dart';
import 'package:share_plus/share_plus.dart';
import '../service/fire_store_utils.dart';
import 'package:get/get.dart';
import 'package:customer/utils/receipt_signature.dart';

class HistoryGiftCardController extends GetxController {
  RxList<GiftCardsOrderModel> giftCardsOrderList = <GiftCardsOrderModel>[].obs;
  RxBool isLoading = true.obs;

  @override
  void onInit() {
    getData();
    super.onInit();
  }

  /// A card's price is in the currency of the region it was bought in (spec
  /// F45); a card bought before regions, in the customer's.
  static CurrencyModel? currencyOf(GiftCardsOrderModel card) => RegionService.currencyForRegion(card.regionId) ?? RegionService.customerCurrency;

  Future<void> getData() async {
    await RegionService.ensureLoaded();
    await FireStoreUtils.getGiftHistory().then((value) {
      giftCardsOrderList.value = value;
    });
    isLoading.value = false;
  }

  void updateList(int index) {
    GiftCardsOrderModel giftCardsOrderModel = giftCardsOrderList[index];
    giftCardsOrderModel.isPasswordShow = giftCardsOrderModel.isPasswordShow == true ? false : true;

    giftCardsOrderList.removeAt(index);
    giftCardsOrderList.insert(index, giftCardsOrderModel);
  }

  Future<void> share(String giftCode, String giftPin, String msg, String amount, Timestamp date, {CurrencyModel? currency}) async {
    // The admin's signature (F65) under the voucher.
    final String signature = (await ReceiptSignature.fetch()).textLines;
    await Share.share(
      "${'Gift Code :'.tr} $giftCode\n${'Gift Pin :'.tr} $giftPin\n${'Price :'.tr} ${Constant.amountShow(amount: amount, currency: currency ?? RegionService.customerCurrency)}\n${'Expire Date :'.tr} ${date.toDate()}\n\n${'Message'.tr} : $msg${signature.isEmpty ? '' : '\n\n$signature'}",
    );
  }
}
