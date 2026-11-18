import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/models/payment_model/flutter_wave_model.dart';
import 'package:vendor/models/payment_model/paypal_model.dart';
import 'package:vendor/models/payment_model/razorpay_model.dart';
import 'package:vendor/models/payment_model/stripe_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/withdraw_method_model.dart';
import 'package:vendor/payment/hosted_gateway/mycoolpay_withdrawal.dart';
import 'package:vendor/utils/fire_store_utils.dart';

class WithdrawMethodSetupController extends GetxController {
  Rx<TextEditingController> accountNumberFlutterWave = TextEditingController().obs;
  Rx<TextEditingController> bankCodeFlutterWave = TextEditingController().obs;
  Rx<TextEditingController> emailPaypal = TextEditingController().obs;
  Rx<TextEditingController> accountIdRazorPay = TextEditingController().obs;
  Rx<TextEditingController> accountIdStripe = TextEditingController().obs;
  Rx<TextEditingController> phoneMyCoolPay = TextEditingController().obs;
  RxString operatorMyCoolPay = 'CM_MOMO'.obs;

  Rx<UserBankDetails> userBankDetails = UserBankDetails().obs;
  Rx<WithdrawMethodModel> withdrawMethodModel = WithdrawMethodModel().obs;

  RxBool isBankDetailsAdded = false.obs;

  RxBool isLoading = true.obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;
  Rx<PayPalModel> paypalDataModel = PayPalModel().obs;
  Rx<StripeModel> stripeSettingData = StripeModel().obs;
  Rx<FlutterWaveModel> flutterWaveSettingData = FlutterWaveModel().obs;

  /// MyCoolPay withdrawals switched on and offered in the store's region (#92).
  RxBool myCoolPayWithdrawOffered = false.obs;

  Rx<UserModel> userModel = UserModel().obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getPaymentMethod();
    getPaymentSettings();
    super.onInit();
  }

  Future<void> getPaymentMethod() async {
    isLoading.value = true;
    accountNumberFlutterWave.value.clear();
    bankCodeFlutterWave.value.clear();
    emailPaypal.value.clear();
    accountIdRazorPay.value.clear();
    accountIdStripe.value.clear();
    phoneMyCoolPay.value.clear();
    operatorMyCoolPay.value = 'CM_MOMO';

    await FireStoreUtils.getWithdrawMethod().then((value) {
      if (value != null) {
        withdrawMethodModel.value = value;

        if (withdrawMethodModel.value.flutterWave != null) {
          accountNumberFlutterWave.value.text = withdrawMethodModel.value.flutterWave!.accountNumber.toString();
          bankCodeFlutterWave.value.text = withdrawMethodModel.value.flutterWave!.bankCode.toString();
        }

        if (withdrawMethodModel.value.paypal != null) {
          emailPaypal.value.text = withdrawMethodModel.value.paypal!.email.toString();
        }

        if (withdrawMethodModel.value.razorpay != null) {
          accountIdRazorPay.value.text = withdrawMethodModel.value.razorpay!.accountId.toString();
        }
        if (withdrawMethodModel.value.stripe != null) {
          accountIdStripe.value.text = withdrawMethodModel.value.stripe!.accountId.toString();
        }
        if (withdrawMethodModel.value.myCoolPay != null) {
          phoneMyCoolPay.value.text = withdrawMethodModel.value.myCoolPay!.phoneNumber ?? '';
          final String? op = withdrawMethodModel.value.myCoolPay!.operator;
          operatorMyCoolPay.value = MyCoolPayWithdraw.operators.contains(op) ? op! : 'CM_MOMO';
        }
      }
    });
    isLoading.value = false;
  }

  Future<void> getPaymentSettings() async {
    await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then((value) {
      if (value != null) {
        userModel.value = value;
        if (userModel.value.userBankDetails != null) {
          userBankDetails.value = userModel.value.userBankDetails!;
          isBankDetailsAdded.value = userBankDetails.value.accountNumber.isNotEmpty;
        }
      }
    });

    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("razorpaySettings").get().then((user) {
      try {
        razorPayModel.value = RazorPayModel.fromJson(user.data() ?? {});
      } catch (e) {
        debugPrint('FireStoreUtils.getUserByID failed to parse user object ${user.id}');
      }
    });

    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("paypalSettings").get().then((paypalData) {
      try {
        paypalDataModel.value = PayPalModel.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });

    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("stripeSettings").get().then((paypalData) {
      try {
        stripeSettingData.value = StripeModel.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });

    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("flutterWave").get().then((paypalData) {
      try {
        flutterWaveSettingData.value = FlutterWaveModel.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });
    myCoolPayWithdrawOffered.value = await MyCoolPayWithdrawal.load();
    isLoading.value = false;
  }
}
