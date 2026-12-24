import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;

import 'package:driver/utils/maintenance_mode.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/app/wallet_screen/payment_list_screen.dart';
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/cab_order_model.dart';
import 'package:driver/models/order_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/payment_model/flutter_wave_model.dart';
import 'package:driver/models/payment_model/hosted_gateway_settings.dart';
import 'package:driver/models/payment_model/mercado_pago_model.dart';
import 'package:driver/models/payment_model/mid_trans.dart';
import 'package:driver/models/payment_model/orange_money.dart';
import 'package:driver/models/payment_model/pay_fast_model.dart';
import 'package:driver/models/payment_model/pay_stack_model.dart';
import 'package:driver/models/payment_model/paypal_model.dart';
import 'package:driver/models/payment_model/razorpay_model.dart';
import 'package:driver/models/payment_model/stripe_model.dart';
import 'package:driver/models/payment_model/xendit.dart';
import 'package:driver/models/rental_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/models/wallet_transaction_model.dart';
import 'package:driver/models/withdraw_method_model.dart';
import 'package:driver/models/withdrawal_model.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_charge.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateways.dart';
import 'package:driver/payment/hosted_gateway/mycoolpay_withdraw.dart';
import 'package:driver/payment/mercado_pago_screen.dart';
import 'package:driver/payment/pay_fast_screen.dart';
import 'package:driver/payment/midtrans_screen.dart';
import 'package:driver/payment/orange_pay_screen.dart';
import 'package:driver/payment/paystack/pay_stack_screen.dart';
import 'package:driver/payment/paystack/pay_stack_url_model.dart';
import 'package:driver/payment/paystack/paystack_url_genrater.dart';
import 'package:driver/payment/create_razor_pay_order_model.dart';
import 'package:driver/payment/rozorpay_conroller.dart';
import 'package:driver/payment/stripe_failed_model.dart';
import 'package:driver/payment/xendit_model.dart';
import 'package:driver/payment/xendit_screen.dart';
import 'package:driver/themes/app_them_data.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/preferences.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart' as flutterStipe;
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:driver/utils/external_wallet.dart';

/// A top-up being paid: its identifier is made before the gateway opens.
typedef _TopUp = ({String scope, String id, double amount, String method, String route});

class WalletController extends GetxController {
  RxBool isLoading = true.obs;

  Rx<TextEditingController> topUpAmountController = TextEditingController().obs;
  RxString selectedPaymentMethod = "".obs;

  Rx<TextEditingController> amountTextFieldController = TextEditingController().obs;
  Rx<TextEditingController> noteTextFieldController = TextEditingController().obs;

  Rx<UserModel> userModel = UserModel().obs;
  RxList<WalletTransactionModel> walletTopTransactionList = <WalletTransactionModel>[].obs;
  RxList<WithdrawalModel> withdrawalList = <WithdrawalModel>[].obs;

  RxList<OrderModel> dailyEarningList = <OrderModel>[].obs;
  RxList<OrderModel> monthlyEarningList = <OrderModel>[].obs;
  RxList<OrderModel> yearlyEarningList = <OrderModel>[].obs;

  RxList<ParcelOrderModel> dailyParcelEarningList = <ParcelOrderModel>[].obs;
  RxList<ParcelOrderModel> monthlyParcelEarningList = <ParcelOrderModel>[].obs;
  RxList<ParcelOrderModel> yearlyParcelEarningList = <ParcelOrderModel>[].obs;

  RxList<RentalOrderModel> dailyRentalEarningList = <RentalOrderModel>[].obs;
  RxList<RentalOrderModel> monthlyRentalEarningList = <RentalOrderModel>[].obs;
  RxList<RentalOrderModel> yearlyRentalEarningList = <RentalOrderModel>[].obs;

  RxList<CabOrderModel> dailyCabEarningList = <CabOrderModel>[].obs;
  RxList<CabOrderModel> monthlyCabEarningList = <CabOrderModel>[].obs;
  RxList<CabOrderModel> yearlyCabEarningList = <CabOrderModel>[].obs;

  RxList<String> dropdownValue = ["Daily", "Monthly", "Yearly"].obs;
  RxString selectedDropDownValue = "Daily".obs;

  RxInt selectedTabIndex = 0.obs;
  RxInt selectedValue = 0.obs;

  Rx<WithdrawMethodModel> withdrawMethodModel = WithdrawMethodModel().obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getWalletTransaction();
    getPaymentSettings();
    super.onInit();
  }

  Rx<PayFastModel> payFastModel = PayFastModel().obs;
  Rx<MercadoPagoModel> mercadoPagoModel = MercadoPagoModel().obs;
  Rx<PayPalModel> payPalModel = PayPalModel().obs;
  Rx<StripeModel> stripeModel = StripeModel().obs;
  Rx<FlutterWaveModel> flutterWaveModel = FlutterWaveModel().obs;
  Rx<PayStackModel> payStackModel = PayStackModel().obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;

  Rx<MidTrans> midTransModel = MidTrans().obs;
  Rx<OrangeMoney> orangeMoneyModel = OrangeMoney().obs;
  Rx<Xendit> xenditModel = Xendit().obs;

  /// The hosted gateways' public settings (HostedGateways), by method name:
  /// enabled only in the driver's region's country.
  final RxMap<String, HostedGatewaySettings> hostedSettings = <String, HostedGatewaySettings>{}.obs;

  /// MyCoolPay withdrawals (APP-SPEC-92 §7): `isWithdrawEnabled` and the driver's region.
  RxBool myCoolPayWithdrawOffered = false.obs;

  /// The withdraw sheet's options shown to the driver, in the sheet's order
  /// (0 bank, 1 flutterwave, 2 paypal, 3 razorpay, 4 stripe, 5 mycoolpay).
  /// An old method's null `isWithdrawEnabled` counts as on, as before.
  List<int> visibleWithdrawOptions() {
    final m = withdrawMethodModel.value;
    final bank = Constant.userModel?.userBankDetails;
    return [
      if (bank != null && bank.accountNumber.isNotEmpty) 0,
      if (m.flutterWave != null && flutterWaveModel.value.isWithdrawEnabled != false) 1,
      if (m.paypal != null && payPalModel.value.isWithdrawEnabled != false) 2,
      if (m.razorpay != null && razorPayModel.value.isWithdrawEnabled != false) 3,
      if (m.stripe != null && stripeModel.value.isWithdrawEnabled != false) 4,
      if (m.myCoolPay != null && myCoolPayWithdrawOffered.value) 5,
    ];
  }

  /// The option the withdraw sheet opens on: [current] when it is shown, else
  /// the first one shown (null when none is).
  static int? withdrawChoice(int current, List<int> visible) => visible.contains(current) ? current : (visible.isEmpty ? null : visible.first);

  Future<void> getPaymentSettings() async {
    await FireStoreUtils.getPaymentSettingsData().then(
      (value) {
        payFastModel.value = PayFastModel.fromJson(jsonDecode(Preferences.getString(Preferences.payFastSettings)));
        mercadoPagoModel.value = MercadoPagoModel.fromJson(jsonDecode(Preferences.getString(Preferences.mercadoPago)));
        payPalModel.value = PayPalModel.fromJson(jsonDecode(Preferences.getString(Preferences.paypalSettings)));
        stripeModel.value = StripeModel.fromJson(jsonDecode(Preferences.getString(Preferences.stripeSettings)));
        flutterWaveModel.value = FlutterWaveModel.fromJson(jsonDecode(Preferences.getString(Preferences.flutterWave)));
        payStackModel.value = PayStackModel.fromJson(jsonDecode(Preferences.getString(Preferences.payStack)));
        razorPayModel.value = RazorPayModel.fromJson(jsonDecode(Preferences.getString(Preferences.razorpaySettings)));

        midTransModel.value = MidTrans.fromJson(jsonDecode(Preferences.getString(Preferences.midTransSettings)));
        orangeMoneyModel.value = OrangeMoney.fromJson(jsonDecode(Preferences.getString(Preferences.orangeMoneySettings)));
        xenditModel.value = Xendit.fromJson(jsonDecode(Preferences.getString(Preferences.xenditSettings)));
        hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(RegionService.gatewaySettings(g.prefsKey, RegionService.driverRegionId))});

        flutterStipe.Stripe.publishableKey = stripeModel.value.clientpublishableKey.toString();
        flutterStipe.Stripe.merchantIdentifier = 'spideli Driver';
        flutterStipe.Stripe.instance.applySettings();
        setRef();

        razorPay.on(Razorpay.EVENT_PAYMENT_SUCCESS, handlePaymentSuccess);
        razorPay.on(Razorpay.EVENT_EXTERNAL_WALLET, handleExternalWaller);
        razorPay.on(Razorpay.EVENT_PAYMENT_ERROR, handlePaymentError);
      },
    );
  }

  Future<void> getWalletTransaction() async {
    await FireStoreUtils.getWalletTransaction().then(
      (value) {
        if (value != null) {
          walletTopTransactionList.value = value;
        }
      },
    );

    await FireStoreUtils.getWithdrawHistory().then(
      (value) {
        if (value != null) {
          withdrawalList.value = value;
        }
      },
    );

    // DateTime nowDate = DateTime.now();

    await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then(
      (value) {
        if (value != null) {
          userModel.value = value;
        }
      },
    );

    // if(userModel.value.serviceType == "delivery-service"){
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.vendorOrders)
    //       .where('driverID', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month, nowDate.day)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       OrderModel dailyEarningModel = OrderModel.fromJson(element.data());
    //       dailyEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.vendorOrders)
    //       .where('driverID', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       OrderModel dailyEarningModel = OrderModel.fromJson(element.data());
    //       monthlyEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.vendorOrders)
    //       .where('driverID', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       OrderModel dailyEarningModel = OrderModel.fromJson(element.data());
    //       yearlyEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    // }
    // else if(userModel.value.serviceType == "parcel_delivery"){
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.parcelOrders)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month, nowDate.day)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       ParcelOrderModel dailyEarningModel = ParcelOrderModel.fromJson(element.data());
    //       dailyParcelEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.parcelOrders)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       ParcelOrderModel dailyEarningModel = ParcelOrderModel.fromJson(element.data());
    //       monthlyParcelEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.parcelOrders)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       ParcelOrderModel dailyEarningModel = ParcelOrderModel.fromJson(element.data());
    //       yearlyParcelEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    // }
    // else if(userModel.value.serviceType == "rental-service"){
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.rentalOrders)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month, nowDate.day)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       RentalOrderModel dailyEarningModel = RentalOrderModel.fromJson(element.data());
    //       dailyRentalEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.rentalOrders)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       RentalOrderModel dailyEarningModel = RentalOrderModel.fromJson(element.data());
    //       monthlyRentalEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.rentalOrders)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       RentalOrderModel dailyEarningModel = RentalOrderModel.fromJson(element.data());
    //       yearlyRentalEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    // }
    // else if(userModel.value.serviceType == "cab-service"){
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.ridesBooking)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month, nowDate.day)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       CabOrderModel dailyEarningModel = CabOrderModel.fromJson(element.data());
    //       dailyCabEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.ridesBooking)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year, nowDate.month)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       CabOrderModel dailyEarningModel = CabOrderModel.fromJson(element.data());
    //       monthlyCabEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    //
    //   await FireStoreUtils.fireStore
    //       .collection(CollectionName.ridesBooking)
    //       .where('driverId', isEqualTo: Constant.userModel!.id.toString())
    //       .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime(nowDate.year)))
    //       .orderBy('createdAt', descending: true)
    //       .get()
    //       .then((value) {
    //     for (var element in value.docs) {
    //       CabOrderModel dailyEarningModel = CabOrderModel.fromJson(element.data());
    //       yearlyCabEarningList.add(dailyEarningModel);
    //     }
    //   }).catchError((error) {
    //     log(error.toString());
    //   });
    // }
    await getPaymentMethod();
    isLoading.value = false;
  }

  Future<void> getPaymentMethod() async {
    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("razorpaySettings").get().then((user) {
      try {
        razorPayModel.value = RazorPayModel.fromJson(user.data() ?? {});
      } catch (e) {
        debugPrint('FireStoreUtils.getUserByID failed to parse user object ${user.id}');
      }
    });

    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("paypalSettings").get().then((paypalData) {
      try {
        payPalModel.value = PayPalModel.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });

    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("stripeSettings").get().then((paypalData) {
      try {
        stripeModel.value = StripeModel.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });

    await FireStoreUtils.fireStore.collection(CollectionName.settings).doc("flutterWave").get().then((paypalData) {
      try {
        flutterWaveModel.value = FlutterWaveModel.fromJson(paypalData.data() ?? {});
      } catch (error) {
        debugPrint(error.toString());
      }
    });
    myCoolPayWithdrawOffered.value = await MyCoolPayWithdrawal.load(RegionService.driverRegionId);

    await FireStoreUtils.getWithdrawMethod().then(
      (value) {
        if (value != null) {
          withdrawMethodModel.value = value;
        }
      },
    );
  }

  /// True while a top-up is paid or saved: one tap, one payment (spec F27).
  final RxBool payingTopUp = false.obs;

  _TopUp? _topUp;

  /// The top-up [amount] with the selected method, under the same id until it
  /// is saved ([AttemptIds]). Called before a gateway opens.
  void _startTopUp(String amount) {
    final String method = selectedPaymentMethod.value;
    final String scope = 'topup:$amount:$method';
    _topUp = (
      scope: scope,
      id: AttemptIds.of(scope, Constant.getUuid),
      amount: double.parse(amount),
      method: method,
      route: Get.currentRoute,
    );
  }

  /// Pays a top-up of [amount] with the selected method.
  Future<void> payTopUp(BuildContext context, String amount) async {
    if (payingTopUp.value) return;
    payingTopUp.value = true;
    try {
      final String method = selectedPaymentMethod.value;
      if (method == PaymentGateway.stripe.name) {
        await stripeMakePayment(amount: amount);
      } else if (method == PaymentGateway.paypal.name) {
        paypalPaymentSheet(amount, context);
      } else if (method == PaymentGateway.payStack.name) {
        await payStackPayment(amount);
      } else if (method == PaymentGateway.mercadoPago.name) {
        await mercadoPagoMakePayment(context: context, amount: amount);
      } else if (method == PaymentGateway.flutterWave.name) {
        await flutterWaveInitiatePayment(context: context, amount: amount);
      } else if (method == PaymentGateway.payFast.name) {
        await payFastPayment(context: context, amount: amount);
      } else if (method == PaymentGateway.midTrans.name) {
        await midtransMakePayment(context: context, amount: amount);
      } else if (method == PaymentGateway.orangeMoney.name) {
        await orangeMakePayment(context: context, amount: amount);
      } else if (method == PaymentGateway.xendit.name) {
        await xenditPayment(context, amount);
      } else if (method == PaymentGateway.razorpay.name) {
        await razorPayPayment(amount);
      } else if (HostedGateways.isHosted(method)) {
        await hostedGatewayPayment(amount: amount);
      } else {
        ShowToastDialog.showToast("Please select payment method".tr);
      }
    } finally {
      payingTopUp.value = false;
    }
  }

  /// A gateway request that takes no money (a checkout, a payment link): never
  /// sent offline, never waited for endlessly, the loader always closed. Null
  /// when there is nothing to open: the driver was told ([refused]) or left.
  Future<T?> _prepare<T>(Future<T?> Function() request, {String refused = "Something went wrong, please contact admin."}) async {
    final String route = Get.currentRoute;
    Object? failure;
    T? result;
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      result = await TransactionGuard.gateway<T?>(request);
    } catch (e) {
      log('top-up gateway: $e');
      failure = e;
    } finally {
      ShowToastDialog.closeLoader();
    }
    if (Get.currentRoute != route) return null;
    if (failure != null) {
      TransactionGuard.show(failure, refused: refused);
    } else if (result == null || result == '') {
      ShowToastDialog.showToast(refused.tr);
    }
    return result == '' ? null : result;
  }

  /// Opens a gateway's payment page and saves the top-up when it says paid.
  /// No answer from it (null) is not a refusal: it may have been paid.
  Future<void> _payOn(Widget page, {String? unsuccessful = "Payment UnSuccessful!!", VoidCallback? onRefused}) async {
    final dynamic paid = await Get.to(() => page);
    if (paid == true) {
      await walletTopUp();
    } else if (paid == null) {
      TransactionGuard.show(const UnconfirmedException());
    } else {
      onRefused?.call();
      if (unsuccessful != null) ShowToastDialog.showToast(unsuccessful.tr);
    }
  }

  /// Saves the top-up the gateway has just taken: its row and the balance,
  /// together and once. Kept on the phone until the server has it.
  Future<void> walletTopUp() async {
    final _TopUp? topUp = _topUp;
    _topUp = null;
    if (topUp == null) return;
    final String uid = TransactionGuard.uid();
    final WalletTransactionModel transactionModel = WalletTransactionModel(
        id: topUp.id,
        amount: topUp.amount,
        date: Timestamp.now(),
        paymentMethod: topUp.method,
        transactionUser: "user",
        userId: uid,
        isTopup: true,
        note: "Wallet Top-up",
        paymentStatus: "success");

    final int mark = TransactionGuard.mark();
    payingTopUp.value = true;
    bool saved = false;
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      await TransactionGuard.record(
        scope: topUp.scope,
        id: topUp.id,
        label: 'Wallet top-up',
        guard: '${CollectionName.wallet}/${topUp.id}',
        writes: [
          GuardWrite.set('${CollectionName.wallet}/${topUp.id}', transactionModel.toJson()),
          GuardWrite.update('${CollectionName.users}/$uid', const {}, increments: {'wallet_amount': topUp.amount}),
        ],
      );
      saved = true;
    } catch (e) {
      log('walletTopUp: $e');
    } finally {
      // Kept with its own id when it is not saved yet: another payment is
      // another top-up.
      AttemptIds.done(topUp.scope);
      payingTopUp.value = false;
      ShowToastDialog.closeLoader();
    }
    // Paid either way: the page where it could be paid again is closed.
    if (Get.currentRoute == topUp.route && !TransactionGuard.leftSince(mark)) Get.back();
    if (saved) {
      ShowToastDialog.showToast("Amount Top-up successfully".tr);
    } else {
      TransactionGuard.show(const UnconfirmedException(paid: true));
    }
    unawaited(TransactionGuard.after(_reloadBalance, limit: const Duration(seconds: 30)));
  }

  /// The history and the balance as the server has them. The balance is never
  /// added to here: a listener may have brought the new one already.
  Future<void> _reloadBalance() async {
    await getWalletTransaction();
    if (Constant.userModel?.id != null && Constant.userModel?.id == userModel.value.id) {
      Constant.userModel!.walletAmount = userModel.value.walletAmount;
    }
  }

  /// True while a withdrawal is sent.
  final RxBool withdrawing = false.obs;

  /// Asks for a payout of [withdrawal] (its debit and its request together,
  /// once): true when it is made. [withdrawal.id] is its attempt's.
  Future<bool> requestWithdrawal(WithdrawalModel withdrawal) async {
    if (withdrawing.value) return false;
    withdrawing.value = true;
    final String scope = 'withdraw:${withdrawal.amount}:${withdrawal.withdrawMethod}';
    final String uid = TransactionGuard.uid();
    withdrawal.id = AttemptIds.of(scope, Constant.getUuid);
    Future<void> finish() async {
      unawaited(TransactionGuard.after(() => FireStoreUtils.sendPayoutMail(amount: withdrawal.amount.toString(), payoutrequestid: withdrawal.id.toString())));
      await TransactionGuard.after(getWalletTransaction, limit: const Duration(seconds: 30));
    }

    try {
      await TransactionGuard.run<void>(
        () => FireStoreUtils.requestWithdrawal(withdrawal, userId: uid),
        scope: scope,
        id: withdrawal.id!,
        label: 'Withdrawal',
        checks: [GuardCheck('${CollectionName.driverPayouts}/${withdrawal.id}')],
        readBack: () {},
        onLate: finish,
      );
    } catch (e) {
      log('requestWithdrawal: $e');
      TransactionGuard.show(e, refused: e is InsufficientFundsException ? "You don't have sufficient balance in your wallet." : null);
      return false;
    } finally {
      withdrawing.value = false;
    }
    unawaited(finish());
    return true;
  }

  // final _flutterPaypalNativePlugin = FlutterPaypalNative.instance;

  // void initPayPal() async {
  //   //set debugMode for error logging
  //   FlutterPaypalNative.isDebugMode = paytmModel.value.isSandboxEnabled == true ? true : false;

  //   //initiate payPal plugin
  //   await _flutterPaypalNativePlugin.init(
  //     //your app id !!! No Underscore!!! see readme.md for help
  //     returnUrl: "com.parkme://paypalpay",
  //     //client id from developer dashboard
  //     clientID: payPalModel.value.paypalClient.toString(),
  //     //sandbox, staging, live etc
  //     payPalEnvironment: payPalModel.value.isLive == false ? FPayPalEnvironment.sandbox : FPayPalEnvironment.live,
  //     //what currency do you plan to use? default is US dollars
  //     currencyCode: FPayPalCurrencyCode.usd,
  //     //action paynow?
  //     action: FPayPalUserAction.payNow,
  //   );

  //   //call backs for payment
  //   _flutterPaypalNativePlugin.setPayPalOrderCallback(
  //     callback: FPayPalOrderCallback(
  //       onCancel: () {
  //         //user canceled the payment
  //         ShowToastDialog.showToast("Payment canceled");
  //       },
  //       onSuccess: (data) {
  //         //successfully paid
  //         //remove all items from queue
  //         // _flutterPaypalNativePlugin.removeAllPurchaseItems();
  //         ShowToastDialog.showToast("Payment Successful!!");
  //         walletTopUp();
  //       },
  //       onError: (data) {
  //         //an error occured
  //         ShowToastDialog.showToast("error: ${data.reason}");
  //       },
  //       onShippingChange: (data) {
  //         //the user updated the shipping address
  //         ShowToastDialog.showToast("shipping change: ${data.shippingChangeAddress?.adminArea1 ?? ""}");
  //       },
  //     ),
  //   );
  // }

//Paypal
  void paypalPaymentSheet(String amount, context) {
    MaintenanceMode.holdBriefly();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (BuildContext context) => UsePaypal(
            sandboxMode: payPalModel.value.isLive == true ? false : true,
            clientId: payPalModel.value.paypalClient ?? '',
            secretKey: payPalModel.value.paypalSecret ?? '',
            returnURL: "com.parkme://paypalpay",
            cancelURL: "com.parkme://paypalpay",
            transactions: [
              {
                "amount": {
                  "total": amount,
                  "currency": "USD",
                  "details": {"subtotal": amount}
                },
              }
            ],
            note: "Contact us for any questions on your order.",
            onSuccess: (Map params) async {
              log("onSuccess: $params");
              getWalletTransaction();
              ShowToastDialog.showToast("Payment Successful!!".tr);
            },
            onError: (error) {
              log("onError: $error");
              Get.back();
              ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
            },
            onCancel: (params) {
              log("onError: $params");
              Get.back();
              ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
            }),
      ),
    );
  }

  /// The currency [createStripeIntent] asks Stripe for (the amount in its cents).
  static const String stripeCurrency = 'USD';

  /// Null when Stripe can charge a top-up in [currency] (the driver's live
  /// currency), else why not. The intent is in [stripeCurrency]: since the
  /// sheet charges (21 Dec 2026), a 5000 XAF top-up would be charged 5000 USD.
  /// Until this app charges its own currency, as the customer app does
  /// (GatewayCharge), Stripe takes top-ups in [stripeCurrency] only.
  static String? stripeRefusal(String? currency) => (currency ?? '').trim().toUpperCase() == stripeCurrency
      ? null
      : '@method cannot take payments in this currency. Choose another payment method.'.trParams({'method': 'Stripe'});

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final String? refusal = stripeRefusal(Constant.currencyModel?.code);
    if (refusal != null) {
      ShowToastDialog.showToast(refusal);
      return;
    }
    log(double.parse(amount).toStringAsFixed(0));
    _startTopUp(amount);
    try {
      final Map<String, dynamic>? paymentIntentData = await _prepare<Map<String, dynamic>>(() async => (await createStripeIntent(amount: amount)) as Map<String, dynamic>?);
      log("stripe Responce====>$paymentIntentData");
      if (paymentIntentData == null) return;
      if (paymentIntentData.containsKey("error")) {
        Get.back();
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      } else {
        await flutterStipe.Stripe.instance.initPaymentSheet(
            paymentSheetParameters: flutterStipe.SetupPaymentSheetParameters(
                paymentIntentClientSecret: paymentIntentData['client_secret'],
                allowsDelayedPaymentMethods: false,
                googlePay: const flutterStipe.PaymentSheetGooglePay(
                  merchantCountryCode: 'US',
                  testEnv: true,
                  currencyCode: "USD",
                ),
                // Not custom flow: presentPaymentSheet() itself confirms (charges).
                customFlow: false,
                style: ThemeMode.system,
                appearance: flutterStipe.PaymentSheetAppearance(
                  colors: flutterStipe.PaymentSheetAppearanceColors(
                    primary: AppThemeData.primary300,
                  ),
                ),
                merchantDisplayName: 'GoRide'));
        await displayStripePaymentSheet(amount: amount);
      }
    } catch (e, s) {
      log("$e \n$s");
      // Never the raw exception and stack trace (17 Dec 2026).
      TransactionGuard.show(e);
    }
  }

  Future<void> displayStripePaymentSheet({required String amount}) async {
    try {
      MaintenanceMode.holdBriefly();
      await flutterStipe.Stripe.instance.presentPaymentSheet();
    } on flutterStipe.StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
      return;
    } catch (e) {
      log("stripe sheet: $e");
      TransactionGuard.show(e);
      return;
    }
    await walletTopUp();
  }

  Future createStripeIntent({required String amount}) async {
    Map<String, dynamic> body = {
      'amount': ((double.parse(amount) * 100).round()).toString(),
      'currency': stripeCurrency,
      'payment_method_types[]': 'card',
      "description": "Strip Payment",
      "shipping[name]": userModel.value.fullName(),
      "shipping[address][line1]": "510 Townsend St",
      "shipping[address][postal_code]": "98140",
      "shipping[address][city]": "San Francisco",
      "shipping[address][state]": "CA",
      "shipping[address][country]": "US",
    };
    var stripeSecret = stripeModel.value.stripeSecret;
    var response =
        await http.post(Uri.parse('https://api.stripe.com/v1/payment_intents'), body: body, headers: {'Authorization': 'Bearer $stripeSecret', 'Content-Type': 'application/x-www-form-urlencoded'});

    return jsonDecode(response.body);
  }

  //mercadoo
  Future<void> mercadoPagoMakePayment({required BuildContext context, required String amount}) async {
    _startTopUp(amount);
    final headers = {
      'Authorization': 'Bearer ${mercadoPagoModel.value.accessToken}',
      'Content-Type': 'application/json',
    };

    final body = jsonEncode({
      "items": [
        {
          "title": "Test",
          "description": "Test Payment",
          "quantity": 1,
          "currency_id": "BRL", // or your preferred currency
          "unit_price": double.parse(amount),
        }
      ],
      "payer": {"email": userModel.value.email},
      "back_urls": {
        "failure": "${Constant.globalUrl}payment/failure",
        "pending": "${Constant.globalUrl}payment/pending",
        "success": "${Constant.globalUrl}payment/success",
      },
      "auto_return": "approved" // Automatically return after payment is approved
    });

    final String? url = await _prepare<String>(() async {
      final response = await http.post(
        Uri.parse("https://api.mercadopago.com/checkout/preferences"),
        headers: headers,
        body: body,
      );
      if (response.statusCode == 200 || response.statusCode == 201) return jsonDecode(response.body)['init_point'] as String?;
      print('Error creating preference: ${response.body}');
      return null;
    }, refused: "Something want wrong please contact administrator");
    if (url != null) await _payOn(MercadoPagoScreen(initialURl: url));
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    _startTopUp(totalAmount);
    final PayStackUrlModel? link = await _prepare<PayStackUrlModel>(() async => (await PayStackURLGen.payStackURLGen(
        amount: (double.parse(totalAmount) * 100).toString(), currency: "ZAR", secretKey: payStackModel.value.secretKey.toString(), userModel: userModel.value)) as PayStackUrlModel?);
    if (link == null) return;
    await _payOn(PayStackScreen(
      secretKey: payStackModel.value.secretKey.toString(),
      callBackUrl: payStackModel.value.callbackURL.toString(),
      initialURl: link.data.authorizationUrl,
      amount: totalAmount,
      reference: link.data.reference,
    ));
  }

  //flutter wave Payment Method
  Future<void> flutterWaveInitiatePayment({required BuildContext context, required String amount}) async {
    _startTopUp(amount);
    // One reference per payment.
    setRef();
    final url = Uri.parse('https://api.flutterwave.com/v3/payments');
    final headers = {
      'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}',
      'Content-Type': 'application/json',
    };

    final body = jsonEncode({
      "tx_ref": _ref,
      "amount": amount,
      "currency": "NGN",
      "redirect_url": "${Constant.globalUrl}payment/success",
      "payment_options": "ussd, card, barter, payattitude",
      "customer": {
        "email": userModel.value.email.toString(),
        "phonenumber": userModel.value.phoneNumber, // Add a real phone number
        "name": userModel.value.fullName(), // Add a real customer name
      },
      "customizations": {
        "title": "Payment for Services",
        "description": "Payment for XYZ services",
      }
    });

    final String? link = await _prepare<String>(() async {
      final response = await http.post(url, headers: headers, body: body);
      if (response.statusCode == 200) return jsonDecode(response.body)['data']['link'] as String?;
      print('Payment initialization failed: ${response.body}');
      return null;
    });
    if (link != null) await _payOn(MercadoPagoScreen(initialURl: link));
  }

  String? _ref;

  void setRef() {
    maths.Random numRef = maths.Random();
    int year = DateTime.now().year;
    int refNumber = numRef.nextInt(1 << 32);
    if (Platform.isAndroid) {
      _ref = "AndroidRef$year$refNumber";
    } else if (Platform.isIOS) {
      _ref = "IOSRef$year$refNumber";
    }
  }

  // payFast
  Future<void> payFastPayment({required BuildContext context, required String amount}) async {
    _startTopUp(amount);
    final String? html = await _prepare<String>(() => PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: amount.toString(), userModel: userModel.value));
    if (html == null) return;
    await _payOn(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value), unsuccessful: "Payment Failed", onRefused: () => Get.back());
  }

  ///RazorPay payment function
  final Razorpay razorPay = Razorpay();

  void openCheckout({required amount, required orderId}) async {
    var options = {
      'key': razorPayModel.value.razorpayKey,
      'amount': amount * 100,
      'name': 'spideli',
      'order_id': orderId,
      "currency": "INR",
      'description': 'wallet Topup',
      'retry': {'enabled': true, 'max_count': 1},
      'send_sms_hash': true,
      'prefill': {
        'contact': userModel.value.phoneNumber,
        'email': userModel.value.email,
      },
      'external': {
        'wallets': ['paytm']
      }
    };

    try {
      MaintenanceMode.holdBriefly();
      razorPay.open(options);
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  Future<void> razorPayPayment(String amount) async {
    _startTopUp(amount);
    final CreateRazorPayOrderModel? order =
        await _prepare(() => RazorPayController().createOrderRazorPay(amount: double.parse(amount), razorpayModel: razorPayModel.value));
    if (order != null) openCheckout(amount: amount, orderId: order.id);
  }

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    walletTopUp();
  }

  void handleExternalWaller(ExternalWalletResponse response) {
    Get.back();
    ShowToastDialog.showToast(ExternalWallet.processingMessage(response.walletName));
  }

  void handlePaymentError(PaymentFailureResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Failed!!".tr);
  }

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount, required BuildContext context}) async {
    _startTopUp(amount);
    final String? url = await _prepare<String>(() => createPaymentLink(amount: amount));
    if (url != null) await _payOn(MidtransScreen(initialURl: url), unsuccessful: "Payment Unsuccessful!!");
  }

  Future<String> createPaymentLink({required dynamic amount}) async {
    var ordersId = const Uuid().v1();
    final url = Uri.parse(midTransModel.value.isSandbox! ? 'https://api.sandbox.midtrans.com/v1/payment-links' : 'https://api.midtrans.com/v1/payment-links');

    final response = await http.post(
      url,
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': generateBasicAuthHeader(midTransModel.value.serverKey!),
      },
      body: jsonEncode({
        'transaction_details': {
          'order_id': ordersId,
          'gross_amount': double.parse(amount.toString()).toInt(),
        },
        'usage_limit': 2,
        "callbacks": {"finish": "https://www.google.com?merchant_order_id=$ordersId"},
      }),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      final responseData = jsonDecode(response.body);
      return responseData['payment_url'];
    } else {
      return '';
    }
  }

  String generateBasicAuthHeader(String apiKey) {
    String credentials = '$apiKey:';
    String base64Encoded = base64Encode(utf8.encode(credentials));
    return 'Basic $base64Encoded';
  }

  //Orangepay payment
  static String accessToken = '';
  static String payToken = '';
  static String orderId = '';
  static String amount = '';

  Future<void> orangeMakePayment({required String amount, required BuildContext context}) async {
    _startTopUp(amount);
    reset();
    var id = const Uuid().v4();
    final String? paymentURL = await _prepare<String>(() async => (await fetchToken(context: context, orderId: id, amount: amount, currency: 'USD')) as String?,
        refused: "Payment Unsuccessful!!");
    if (paymentURL == null) return;
    await _payOn(
      OrangeMoneyScreen(
        initialURl: paymentURL,
        accessToken: accessToken,
        amount: amount,
        orangePay: orangeMoneyModel.value,
        orderId: orderId,
        payToken: payToken,
      ),
      unsuccessful: null,
    );
  }

  Future fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
    String apiUrl = 'https://api.orange.com/oauth/v3/token';
    Map<String, String> requestBody = {
      'grant_type': 'client_credentials',
    };

    var response = await http.post(Uri.parse(apiUrl),
        headers: <String, String>{
          'Authorization': "Basic ${orangeMoneyModel.value.auth!}",
          'Content-Type': 'application/x-www-form-urlencoded',
          'Accept': 'application/json',
        },
        body: requestBody);

    // Handle the response

    if (response.statusCode == 200) {
      Map<String, dynamic> responseData = jsonDecode(response.body);

      accessToken = responseData['access_token'];
      // ignore: use_build_context_synchronously
      return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
    } else {
      return '';
    }
  }

  Future webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
    orderId = orderIdData;
    amount = amountData;
    String apiUrl = orangeMoneyModel.value.isSandbox! == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';
    Map<String, String> requestBody = {
      "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
      "currency": orangeMoneyModel.value.isSandbox == true ? "OUV" : currency,
      "order_id": orderId,
      "amount": amount,
      "reference": 'Y-Note Test',
      "lang": "en",
      "return_url": orangeMoneyModel.value.returnUrl!.toString(),
      "cancel_url": orangeMoneyModel.value.cancelUrl!.toString(),
      "notif_url": orangeMoneyModel.value.notifUrl!.toString(),
    };

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: json.encode(requestBody),
    );

    // Handle the response
    if (response.statusCode == 201) {
      Map<String, dynamic> responseData = jsonDecode(response.body);
      if (responseData['message'] == 'OK') {
        payToken = responseData['pay_token'];
        return responseData['payment_url'];
      } else {
        return '';
      }
    } else {
      return '';
    }
  }

  static void reset() {
    accessToken = '';
    payToken = '';
    orderId = '';
    amount = '';
  }

  /// MyCoolPay, MyPVIT, Sebpay: opened and confirmed with the provider
  /// (HostedGatewayCheckout), in the driver's region's currency. The wallet
  /// is credited only when the provider says paid; every other outcome has
  /// already been explained to the driver.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final HostedGatewayCharge? charge = HostedGatewayCharge.start(method, amount, Constant.currencyModel?.code);
    if (charge == null) return;
    _startTopUp(amount);
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: RegionService.driverRegionId,
      purpose: 'driver_wallet_topup',
      name: userModel.value.fullName(),
      phone: hostedPayerPhone,
      email: userModel.value.email,
    );
    if (outcome.paid) await walletTopUp();
  }

  /// The driver's number with its dial code ("+237" and "699..."), as Sebpay
  /// wants it; null when the profile has none.
  String? get hostedPayerPhone {
    final String phone = (userModel.value.phoneNumber ?? '').trim();
    final String dial = (userModel.value.countryCode ?? '').trim();
    if (phone.isEmpty) return null;
    if (dial.isEmpty || phone.startsWith('+') || phone.startsWith('00')) return phone;
    return '$dial$phone';
  }

  //XenditPayment
  Future<void> xenditPayment(context, amount) async {
    _startTopUp(amount.toString());
    final XenditModel? model = await _prepare<XenditModel>(() async {
      final XenditModel invoice = await createXenditInvoice(amount: amount);
      return invoice.id == null ? null : invoice;
    });
    if (model == null) return;
    await _payOn(
      XenditScreen(
        initialURl: model.invoiceUrl ?? '',
        transId: model.id ?? '',
        apiKey: xenditModel.value.apiKey!.toString(),
      ),
      unsuccessful: "Payment Unsuccessful!!",
    );
  }

  Future<XenditModel> createXenditInvoice({required dynamic amount}) async {
    const url = 'https://api.xendit.co/v2/invoices';
    var headers = {
      'Content-Type': 'application/json',
      'Authorization': generateBasicAuthHeader(xenditModel.value.apiKey!.toString()),
      // 'Cookie': '__cf_bm=yERkrx3xDITyFGiou0bbKY1bi7xEwovHNwxV1vCNbVc-1724155511-1.0.1.1-jekyYQmPCwY6vIJ524K0V6_CEw6O.dAwOmQnHtwmaXO_MfTrdnmZMka0KZvjukQgXu5B.K_6FJm47SGOPeWviQ',
    };

    final body = jsonEncode({
      'external_id': const Uuid().v1(),
      'amount': amount,
      'payer_email': 'customer@domain.com',
      'description': 'Test - VA Successful invoice payment',
      'currency': 'IDR', //IDR, PHP, THB, VND, MYR
    });

    final response = await http.post(Uri.parse(url), headers: headers, body: body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      return XenditModel.fromJson(jsonDecode(response.body));
    }
    return XenditModel();
  }
}
