import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:get/get.dart';
import 'package:vendor/app/add_advertisement_screen/advert_pay_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/advert_service.dart';
import 'package:vendor/themes/app_them_data.dart';
import 'package:vendor/themes/custom_dialog_box.dart';
import 'package:vendor/themes/text_field_widget.dart';
import 'package:vendor/utils/advert_payment_rules.dart';
import 'package:vendor/utils/fire_store_utils.dart';

class AdvertisementListController extends GetxController {
  @override
  void onInit() {
    initCall();
    super.onInit();
  }

  Future<void> initCall() async {
    await getVendor();
    await getAdvertisement();
  }

  RxBool isLoading = true.obs;
  RxList<AdvertisementModel> advertisementList = <AdvertisementModel>[].obs;
  RxList<AdvertisementModel> allAdvertisementList = <AdvertisementModel>[].obs;
  RxList<AdvertisementModel> pendingAdvertisementList = <AdvertisementModel>[].obs;
  RxList<AdvertisementModel> runningAdvertisementList = <AdvertisementModel>[].obs;
  RxList<AdvertisementModel> appovedAdvertisementList = <AdvertisementModel>[].obs;
  RxList<AdvertisementModel> pausedAdvertisementList = <AdvertisementModel>[].obs;
  RxList<AdvertisementModel> expiredAdvertisementList = <AdvertisementModel>[].obs;
  RxList<AdvertisementModel> cancelAdvertisementList = <AdvertisementModel>[].obs;
  RxInt selectedTabIndex = 0.obs;

  RxInt contr = 0.obs;

  // Client point #113 (spec 4 items 0b and 1): every advert of the owner's
  // stores (an employee: their store), whatever its status; the store on
  // each row when there are several; the price and Pay of an approved,
  // unpaid one.
  RxList<VendorModel> stores = <VendorModel>[].obs;

  /// The price of each payable advert, by advert id; null: no price is set
  /// for its store's zone and region.
  RxMap<String, AdvertQuote?> quotes = <String, AdvertQuote?>{}.obs;

  bool get multiStore => stores.length > 1;

  VendorModel? storeOf(AdvertisementModel ad) => stores.firstWhereOrNull((s) => s.id == ad.vendorId);

  /// How [ad] shows now (spec 3.5).
  static AdvertShown shownOf(AdvertisementModel ad, {DateTime? now}) => AdvertRules.shown(
        status: ad.status,
        isPaused: ad.isPaused,
        paid: ad.paymentStatus,
        start: ad.startDate?.toDate(),
        end: ad.endDate?.toDate(),
        now: now ?? DateTime.now(),
      );

  static bool canPay(AdvertisementModel ad, {DateTime? now}) =>
      AdvertRules.canPay(status: ad.status, paid: ad.paymentStatus, end: ad.endDate?.toDate(), now: now ?? DateTime.now());

  Future<void> getAdvertisement() async {
    try {
      stores.value = await AdvertService.stores(Constant.userModel);
      final List<AdvertisementModel> value = await AdvertService.advertsOf(stores.map((s) => s.id ?? ''));
      final DateTime now = DateTime.now();
      List<AdvertisementModel> of(AdvertShown s) => value.where((a) => shownOf(a, now: now) == s).toList();
      advertisementList.value = value;
      allAdvertisementList.value = value.toList();
      pendingAdvertisementList.value = of(AdvertShown.pending);
      runningAdvertisementList.value = of(AdvertShown.running);
      appovedAdvertisementList.value = of(AdvertShown.approved);
      pausedAdvertisementList.value = of(AdvertShown.paused);
      expiredAdvertisementList.value = of(AdvertShown.expired);
      cancelAdvertisementList.value = of(AdvertShown.canceled);
      await _loadQuotes(value.where((a) => canPay(a, now: now)));
    } catch (e) {
      log('adverts not read: $e');
    }
    isLoading.value = false;
  }

  Future<void> _loadQuotes(Iterable<AdvertisementModel> payable) async {
    final Map<String, Map<String, dynamic>?> cache = {};
    final Map<String, AdvertQuote?> out = {};
    for (final AdvertisementModel ad in payable) {
      final VendorModel? store = storeOf(ad);
      if (ad.id == null || store == null) continue;
      try {
        out[ad.id!] = await AdvertService.quote(ad, store, cache: cache);
      } catch (e) {
        log('advert price not read: $e');
      }
    }
    quotes.assignAll(out);
  }

  /// Pay [ad] (spec 4 items 2-4), then read the adverts again.
  Future<void> pay(BuildContext context, AdvertisementModel ad) async {
    final VendorModel? store = storeOf(ad);
    final AdvertQuote? quote = quotes[ad.id];
    if (store == null || quote == null) return;
    await showAdvertPaySheet(context, ad: ad, store: store, quote: quote);
    await getAdvertisement();
  }

  Rx<VendorModel> venderModel = VendorModel().obs;

  Future<void> getVendor() async {
    await FireStoreUtils.getVendorById(Constant.userModel?.vendorID ?? '').then((value) {
      if (value?.id?.isNotEmpty == true) {
        venderModel.value = value!;
      }
    });
  }

  void removeAdvertisement(AdvertisementModel model) async {
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      await AdvertService.delete(model.id ?? '');
    } catch (e) {
      log('advert not deleted: $e');
    }
    await getAdvertisement();
    update();
    ShowToastDialog.closeLoader();
  }

  Rx<TextEditingController> pauseNote = TextEditingController().obs;

  void pauseAdvertisement(AdvertisementModel model, int index, BuildContext context, bool isDarkModel) async {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return CustomDialogBox(
          title: "Are you sure you want to Pause the request?".tr,
          descriptions: "This ad will be pause and not show in the app or web".tr,
          positiveString: "Yes".tr,
          negativeString: "Not Now".tr,
          widget: Column(
            children: [TextFieldWidget(controller: pauseNote.value, hintText: 'Pause Note..'.tr, maxLine: 3)],
          ),
          positiveClick: () async {
            if (pauseNote.value.text.isEmpty) {
              ShowToastDialog.showLoader("Please enter pause note".tr);
            } else {
              Get.back();
              ShowToastDialog.showLoader("Please wait".tr);
              await AdvertService.setPaused(model.id ?? '', paused: true, note: pauseNote.value.text);
              await getAdvertisement();
              update();
              ShowToastDialog.closeLoader();
            }
          },
          negativeClick: () {
            Get.back();
          },
          img: SvgPicture.asset('assets/icons/ic_alert.svg', width: 40, height: 40, color: isDarkModel ? AppThemeData.grey100 : AppThemeData.grey800),
        );
      },
    );
  }

  void resumeAdvertisement(AdvertisementModel model, int index, BuildContext context, bool isDarkModel) async {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return CustomDialogBox(
          title: "Are you sure you want to resume the request?".tr,
          descriptions: "This ad will be run again and will show in the app or web".tr,
          positiveString: "Yes".tr,
          negativeString: "Not Now".tr,
          positiveClick: () async {
            Get.back();
            ShowToastDialog.showLoader("Please wait".tr);
            await AdvertService.setPaused(model.id ?? '', paused: false, note: '');
            await getAdvertisement();
            update();
            ShowToastDialog.closeLoader();
          },
          negativeClick: () {
            Get.back();
          },
          img: SvgPicture.asset('assets/icons/ic_alert.svg', width: 40, height: 40, color: isDarkModel ? AppThemeData.grey100 : AppThemeData.grey800),
        );
      },
    );
  }

  void deleteAdvertisement(AdvertisementModel model, int index, BuildContext context, bool isDarkModel) async {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return CustomDialogBox(
          title: "Confirm ad deletion".tr,
          descriptions: "Deleting this ad will remove it permanently. Are you sure you want to proceed?".tr,
          positiveString: "Yes".tr,
          negativeString: "Not Now".tr,
          positiveClick: () async {
            Get.back();
            ShowToastDialog.showLoader("Please wait".tr);
            ShowToastDialog.closeLoader();
            removeAdvertisement(model);
          },
          negativeClick: () {
            Get.back();
          },
          img: SvgPicture.asset('assets/icons/ic_delete.svg', width: 40, height: 40, color: isDarkModel ? AppThemeData.grey100 : AppThemeData.grey800),
        );
      },
    );
  }
}
