import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/FlutterWaveSettingDataModel.dart';
import 'package:spideliprovider/model/paypalSettingData.dart';
import 'package:spideliprovider/model/stripeSettingData.dart';
import 'package:spideliprovider/model/topupTranHistory.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/model/withdrawHistoryModel.dart';
import 'package:spideliprovider/model/withdraw_method_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../model/razorpayKeyModel.dart';

class WalletController extends GetxController {
  RxBool isLoading = true.obs;
  RxString walletAmount = "0.0".obs;

  static FirebaseFirestore fireStore = FireStoreUtils.firestore;

  RxList<WithdrawHistoryModel> withdrawHistoryQuery = <WithdrawHistoryModel>[].obs;
  RxList<TopupTranHistoryModel> topupHistoryQuery = <TopupTranHistoryModel>[].obs;
  RxString userId = "".obs;

  /// A new listener on the provider's document. The balance holds its own: a
  /// stream shared across rebuilds does not replay its last value, so the
  /// balance stayed on its placeholder until the document next changed.
  Stream<DocumentSnapshot<Map<String, dynamic>>> userSnapshots() => fireStore.collection(USERS).doc(MyAppState.currentUser!.id).snapshots();

  /// `provider_orders.regionId` of the bookings the wallet rows refer to.
  RxMap<String, String> bookingRegionIds = <String, String>{}.obs;

  /// Currency of a wallet row: its booking's region, else the provider's.
  CurrencyModel? currencyForRow(TopupTranHistoryModel row) => RegionService.currencyForBooking(bookingRegionIds[row.orderId]);

  UserBankDetails? userBankDetail = MyAppState.currentUser!.userBankDetails;
  Rx<TextEditingController> amountController = TextEditingController(text: 50.toString()).obs;
  Rx<TextEditingController> noteController = TextEditingController(text: '').obs;

  Rx<WithdrawMethodModel> withdrawMethodModel = WithdrawMethodModel().obs;
  RxInt selectedValue = 0.obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;
  Rx<PaypalSettingData> paypalDataModel = PaypalSettingData().obs;
  Rx<StripeSettingData> stripeSettingData = StripeSettingData().obs;
  Rx<FlutterWaveSettingData> flutterWaveSettingData = FlutterWaveSettingData().obs;

  @override
  void onInit() {
    getData();
    super.onInit();
  }

  getData() async {
    userId.value = MyAppState.currentUser!.id;
    await getPaymentSettings();

    await RegionService.apply(MyAppState.currentUser);
    // Before the rows are read, so the balance and its history agree.
    await FireStoreUtils.reverseCancelledCredits(userId.value);
    await FireStoreUtils.getTopUpTransaction(userId.value).then((value) {
      topupHistoryQuery.clear();
      topupHistoryQuery.addAll(value);
    });
    // Rows tied to a booking are shown in that booking's currency (history).
    bookingRegionIds.value = await RegionService.bookingRegionIds(topupHistoryQuery.map((e) => e.orderId));

    await FireStoreUtils.getWithdrawTransaction(userId.value).then((value) {
      withdrawHistoryQuery.clear();
      withdrawHistoryQuery.addAll(value);
    });

    update();
  }

  getPaymentSettings() async {
    await FireStoreUtils.firestore.collection(Setting).doc("razorpaySettings").get().then((user) {
      try {
        razorPayModel.value = RazorPayModel.fromJson(user.data() ?? {});
      } catch (e) {
        debugPrint('FireStoreUtils.getUserByID failed to parse user object ${user.id}');
      }
    });

    await FireStoreUtils.firestore.collection(Setting).doc("paypalSettings").get().then((paypalData) {
      try {
        paypalDataModel.value = PaypalSettingData.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });

    await FireStoreUtils.firestore.collection(Setting).doc("stripeSettings").get().then((paypalData) {
      try {
        stripeSettingData.value = StripeSettingData.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });

    await FireStoreUtils.firestore.collection(Setting).doc("flutterWave").get().then((paypalData) {
      try {
        flutterWaveSettingData.value = FlutterWaveSettingData.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });

    await FireStoreUtils.getWithdrawMethod().then(
      (value) {
        if (value != null) {
          withdrawMethodModel.value = value;
        }
      },
    );
    update();
  }
}
