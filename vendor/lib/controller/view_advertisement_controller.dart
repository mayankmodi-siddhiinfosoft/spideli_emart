import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/app/add_advertisement_screen/advert_pay_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/advertisement_list_controller.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/advert_service.dart';
import 'package:vendor/utils/advert_payment_rules.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/region_service.dart';

class ViewAdvertisementController extends GetxController {
  @override
  void onInit() {
    getArgument();
    super.onInit();
  }

  Rx<AdvertisementModel> advertisementModel = AdvertisementModel().obs;

  /// The advert's own store (client point #113: an owner's adverts are of
  /// several stores).
  Rx<VendorModel?> vendorModel = VendorModel().obs;

  /// The price of an approved, unpaid advert (spec 4 item 1); null with
  /// [quoteRead]: no price is set for the store's zone and region.
  Rxn<AdvertQuote> quote = Rxn<AdvertQuote>();
  RxBool quoteRead = false.obs;

  StreamSubscription<Map<String, dynamic>?>? _live;

  Future<void> getArgument() async {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      advertisementModel.value = argumentData['advsModel'];
    }
    final String storeId = (advertisementModel.value.vendorId ?? Constant.userModel?.vendorID ?? '').trim();
    if (storeId.isNotEmpty) {
      vendorModel.value = await FireStoreUtils.getVendorById(storeId);
    }
    await _loadQuote();
    // Followed live: the website's server marks the advert paid.
    final String id = advertisementModel.value.id ?? '';
    if (id.isNotEmpty) {
      _live = AdvertService.watchAdvert(id).listen((d) {
        if (d == null) return;
        final bool wasPaid = advertisementModel.value.paymentStatus == true;
        advertisementModel.value = AdvertisementModel.fromJson(d);
        if (wasPaid != (advertisementModel.value.paymentStatus == true)) _loadQuote();
      }, onError: (Object e) => log('advert not followed: $e'));
    }
  }

  bool get canPay => AdvertisementListController.canPay(advertisementModel.value);

  Future<void> _loadQuote() async {
    final VendorModel? store = vendorModel.value;
    if (!canPay || store?.id == null) {
      quote.value = null;
      quoteRead.value = false;
      return;
    }
    try {
      await RegionService.ensureLoaded();
      quote.value = await AdvertService.quote(advertisementModel.value, store!);
      quoteRead.value = true;
    } catch (e) {
      log('advert price not read: $e');
    }
  }

  /// Pay the advert (spec 4 items 2-4).
  Future<void> pay(BuildContext context) async {
    final VendorModel? store = vendorModel.value;
    final AdvertQuote? q = quote.value;
    if (store == null || q == null) return;
    await showAdvertPaySheet(context, ad: advertisementModel.value, store: store, quote: q);
  }

  @override
  void onClose() {
    _live?.cancel();
    super.onClose();
  }
}
