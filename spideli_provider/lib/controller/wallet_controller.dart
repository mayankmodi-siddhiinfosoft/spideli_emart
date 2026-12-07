import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/FlutterWaveSettingDataModel.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/model/paypalSettingData.dart';
import 'package:spideliprovider/model/provider_subscription_model.dart';
import 'package:spideliprovider/model/stripeSettingData.dart';
import 'package:spideliprovider/model/topupTranHistory.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/model/withdrawHistoryModel.dart';
import 'package:spideliprovider/model/withdraw_method_model.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/provider_subscription_service.dart';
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

  /// `provider_subscriptions.regionId` of the client subscriptions the wallet
  /// rows refer to (client point 114: their `order_id` is a subscription).
  RxMap<String, String> subscriptionRegionIds = <String, String>{}.obs;

  /// Currency of a wallet row: its booking's region, else the provider's. A
  /// client's subscription: its own region's, else the provider's.
  CurrencyModel? currencyForRow(TopupTranHistoryModel row) => row.isSubscriptionPayment
      ? (RegionService.currencyForRegion(subscriptionRegionIds[row.orderId]) ?? RegionService.liveCurrency)
      : RegionService.currencyForBooking(bookingRegionIds[row.orderId]);

  UserBankDetails? userBankDetail = MyAppState.currentUser!.userBankDetails;
  Rx<TextEditingController> amountController = TextEditingController(text: 50.toString()).obs;
  Rx<TextEditingController> noteController = TextEditingController(text: '').obs;

  Rx<WithdrawMethodModel> withdrawMethodModel = WithdrawMethodModel().obs;
  RxInt selectedValue = 0.obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;
  Rx<PaypalSettingData> paypalDataModel = PaypalSettingData().obs;
  Rx<StripeSettingData> stripeSettingData = StripeSettingData().obs;
  Rx<FlutterWaveSettingData> flutterWaveSettingData = FlutterWaveSettingData().obs;

  /// A withdrawal is being sent: no other one is.
  final RxBool withdrawing = false.obs;

  /// MyCoolPay can be chosen for a withdrawal here (APP-SPEC-92 §7).
  RxBool myCoolPayWithdrawOffered = false.obs;

  /// The withdraw sheet's options, in its order: 0 bank, 1 Flutterwave,
  /// 2 PayPal, 3 Razorpay, 4 Stripe, 5 MyCoolPay. A method shows when it is
  /// saved and its settings do not switch withdrawals off.
  static List<int> withdrawOptions({
    required bool hasBankAccount,
    required WithdrawMethodModel method,
    bool? flutterWaveWithdraw,
    bool? paypalWithdraw,
    bool? razorpayWithdraw,
    bool? stripeWithdraw,
    required bool myCoolPayOffered,
  }) {
    final bool saved = method.id != null;
    return [
      if (hasBankAccount) 0,
      if (saved && method.flutterWave != null && flutterWaveWithdraw != false) 1,
      if (saved && method.paypal != null && paypalWithdraw != false) 2,
      if (saved && method.razorpay != null && razorpayWithdraw != false) 3,
      if (saved && method.stripe != null && stripeWithdraw != false) 4,
      if (saved && method.myCoolPay != null && myCoolPayOffered) 5,
    ];
  }

  /// [selected] when the sheet shows it, else the sheet's first option (null: none).
  static int? withdrawSelection(int selected, List<int> options) => options.contains(selected) ? selected : options.firstOrNull;

  /// [withdrawOptions] of this provider, as the sheet shows them now.
  List<int> get withdrawOptionsShown => withdrawOptions(
        hasBankAccount: MyAppState.currentUser!.userBankDetails.accountNumber.isNotEmpty,
        method: withdrawMethodModel.value,
        flutterWaveWithdraw: flutterWaveSettingData.value.isWithdrawEnabled,
        paypalWithdraw: paypalDataModel.value.isWithdrawEnabled,
        razorpayWithdraw: razorPayModel.value.isWithdrawEnabled,
        stripeWithdraw: stripeSettingData.value.isWithdrawEnabled,
        myCoolPayOffered: myCoolPayWithdrawOffered.value,
      );

  @override
  void onInit() {
    getData();
    super.onInit();
  }

  getData() async {
    userId.value = MyAppState.currentUser!.id;
    await getPaymentSettings();

    await RegionService.apply(MyAppState.currentUser);
    try {
      final HostedGateway g = HostedGateways.of(HostedGateways.myCoolPay)!;
      final Map<String, HostedGatewaySettings> hosted = await FireStoreUtils.getHostedGatewaySettings();
      myCoolPayWithdrawOffered.value = RegionService.isHostedWithdrawOffered(g, hosted[g.method], RegionService.providerRegionId);
    } catch (e) {
      debugPrint(e.toString());
    }
    // Before the rows are read, so the balance and its history agree.
    await FireStoreUtils.reverseCancelledCredits(userId.value);
    await FireStoreUtils.getTopUpTransaction(userId.value).then((value) {
      topupHistoryQuery.clear();
      topupHistoryQuery.addAll(value);
    });
    // Rows tied to a booking are shown in that booking's currency (history);
    // a client's subscription is not a booking.
    bookingRegionIds.value = await RegionService.bookingRegionIds(topupHistoryQuery.where((e) => !e.isSubscriptionPayment).map((e) => e.orderId));
    subscriptionRegionIds.value = await _subscriptionRegionIds();

    await FireStoreUtils.getWithdrawTransaction(userId.value).then((value) {
      withdrawHistoryQuery.clear();
      withdrawHistoryQuery.addAll(value);
    });

    update();
  }

  /// `regionId` of the client subscriptions the rows were credited for, read
  /// with the provider's own subscriptions: one query, and only when such a
  /// row is there.
  Future<Map<String, String>> _subscriptionRegionIds() async {
    if (!topupHistoryQuery.any((e) => e.isSubscriptionPayment)) return {};
    try {
      final List<ProviderSubscriptionModel> subscriptions = await ProviderSubscriptionService.subscriptionsOf(userId.value);
      return {for (final ProviderSubscriptionModel s in subscriptions) if (s.regionId.isNotEmpty) s.id: s.regionId};
    } catch (e) {
      debugPrint('Subscription regions not read: $e');
      return {};
    }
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
