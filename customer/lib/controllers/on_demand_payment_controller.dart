import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/booking_attempt.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'dart:async';
import 'package:customer/utils/region_service.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../models/onprovider_order_model.dart';
import '../models/wallet_transaction_model.dart';
import '../payment/xendit_model.dart';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';
import '../constant/collection_name.dart';
import '../constant/constant.dart';
import '../models/payment_model/cod_setting_model.dart';
import '../models/payment_model/flutter_wave_model.dart';
import '../models/payment_model/mercado_pago_model.dart';
import '../models/payment_model/mid_trans.dart';
import '../models/payment_model/orange_money.dart';
import '../models/payment_model/pay_fast_model.dart';
import '../models/payment_model/pay_stack_model.dart';
import '../models/payment_model/paypal_model.dart';
import '../models/payment_model/paytm_model.dart';
import '../models/payment_model/razorpay_model.dart';
import '../models/payment_model/stripe_model.dart';
import '../models/payment_model/wallet_setting_model.dart';
import '../models/payment_model/xendit.dart';
import '../payment/mercado_pago_screen.dart';
import '../payment/pay_fast_screen.dart';
import '../payment/get_paytm_txt_token.dart';
import '../payment/midtrans_screen.dart';
import '../payment/orange_pay_screen.dart';
import '../payment/paystack/pay_stack_screen.dart';
import '../payment/paystack/pay_stack_url_model.dart';
import '../payment/paystack/paystack_url_genrater.dart';
import '../payment/stripe_failed_model.dart';
import '../payment/xendit_screen.dart';
import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../screen_ui/on_demand_service/on_demand_dashboard_screen.dart';
import '../service/fire_store_utils.dart';
import '../service/on_demand_notifier.dart';
import '../service/task_job_service.dart';
import '../themes/app_them_data.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/preferences.dart';
import '../utils/task_job_rules.dart';
import '../utils/wallet_checkout.dart';
import 'on_demand_dashboard_controller.dart';
import '../utils/external_wallet.dart';

class OnDemandPaymentController extends GetxController {
  Rx<OnProviderOrderModel?> onDemandOrderModel = Rx<OnProviderOrderModel?>(null);
  RxDouble totalAmount = 0.0.obs;
  late bool isExtra;

  /// A task job: the tasks being paid.
  List<String> payingTaskIds = const [];

  RxBool isLoading = false.obs;

  RxString selectedPaymentMethod = ''.obs;
  RxBool isOrderPlaced = false.obs;

  @override
  void onInit() {
    super.onInit();
    isLoading.value = true;
    final args = Get.arguments as Map<String, dynamic>;
    onDemandOrderModel = args['onDemandOrderModel'];
    totalAmount = (args['totalAmount'] as double).obs;
    print("payment totalAmount ::::::::: $totalAmount");
    isExtra = args['isExtra'];
    payingTaskIds = (args['payingTaskIds'] as List<String>?) ?? const [];

    _loadPaymentSettings();
  }

  /// Payment methods offered in the provider's region (spec 18.7).
  Future<void> _loadPaymentSettings() async {
    final order = onDemandOrderModel.value;
    final String? region = (order?.regionId?.isNotEmpty == true) ? order!.regionId : await RegionService.providerRegionId(order?.provider);
    await getPaymentSettings(regionId: region);
  }

  /// The booking is new (a fixed-price one): it has no id on the server yet.
  /// A booking paid later (hourly, its extra charges, its tasks) exists.
  late final bool isNewBooking = (onDemandOrderModel.value?.id ?? '').isEmpty;

  /// What every way to pay this has in common ([BookingPayment]).
  String get _paymentScope {
    final OnProviderOrderModel order = onDemandOrderModel.value!;
    if (payingTaskIds.isNotEmpty) return 'ondemand:${order.id}:tasks:${([...payingTaskIds]..sort()).join(',')}';
    if (isExtra) return 'ondemand:${order.id}:extra';
    return isNewBooking ? 'ondemand:new:${order.provider.id ?? ''}' : 'ondemand:${order.id}:pay';
  }

  CollectionReference<Map<String, dynamic>> get _bookings => FireStoreUtils.fireStore.collection(CollectionName.providerOrders);

  /// This attempt's id, the same until its result is known: the new booking's,
  /// else the payment's own. Throws when an earlier, different booking may
  /// still go through or just did.
  Future<String> _attemptId() async {
    if (!isNewBooking) return AttemptIds.of(_paymentScope, Constant.getUuid);
    final String what = BookingAttempt.signService(onDemandOrderModel.value!, method: selectedPaymentMethod.value, total: totalAmount.value);
    return BookingAttempt.begin(_paymentScope, what, () => _bookings.doc().id);
  }

  /// What the gateway being paid pays for, worked out before it opened.
  _OnDemandPlan? _prepared;

  /// Before a gateway opens: its attempt is named, what needs the connection is
  /// read and what it pays for is worked out, so that it only has to be saved.
  Future<void> prepareForGateway() async {
    _prepared = null;
    _prepared = await _plan(await _attemptId());
  }

  /// provider_orders.regionId = the provider's region (spec 18.12).
  Future<void> _readRegion() async {
    final OnProviderOrderModel order = onDemandOrderModel.value!;
    if (order.regionId != null) return;
    try {
      order.regionId = await RegionService.providerRegionId(order.provider).timeout(const Duration(seconds: 8));
    } catch (e) {
      // Left out, as when the provider has none.
      log('provider region not read: $e');
    }
  }

  /// The write of the booking: new, or with what is paid now.
  /// [paying]: the extra charges in the amount paid, marked paid on the booking
  /// as stored (`FireStoreUtils.onDemandOrderWrite`).
  WalletOrderWrite _bookingWrite(OnProviderOrderModel order, List<ExtraCharge> paying) => isNewBooking
      ? WalletOrderWrite.create(_bookings.doc(order.id), order.toJson())
      : WalletOrderWrite.setKnownFields(_bookings.doc(order.id), order.toJsonWithoutCharges(), fromStored: (stored) => ExtraCharge.paidFields(stored, paying));

  /// None of [paying] is left to pay on the booking as [stored].
  static bool _chargesPaid(Map<String, dynamic> stored, List<ExtraCharge> paying) {
    final List<ExtraCharge> current = ExtraCharge.ofBooking(
      list: ExtraCharge.tryParseList(stored['extraChargesList']),
      legacyAmount: stored['extraCharges'],
      legacyDescription: stored['extraChargesDescription'],
      extraPaymentStatus: stored['extraPaymentStatus'] == true,
    );
    return !current.any((c) => !c.paid && paying.any((p) => !p.paid && p.sameAs(c)));
  }

  WalletTransactionModel _walletRow({required String id, required String orderId, required String note}) => WalletTransactionModel(
    id: id,
    amount: double.parse(totalAmount.value.toString()),
    date: Timestamp.now(),
    paymentMethod: PaymentGateway.wallet.name,
    transactionUser: "customer",
    userId: FireStoreUtils.getCurrentUid(),
    isTopup: false,
    orderId: orderId,
    regionId: onDemandOrderModel.value?.regionId,
    note: note,
    paymentStatus: "success",
  );

  bool get _byWallet => selectedPaymentMethod.value == PaymentGateway.wallet.name;

  bool get _byCash => selectedPaymentMethod.value == PaymentGateway.cod.name;

  /// Works out what the payment writes, the model left as it was.
  Future<_OnDemandPlan> _plan(String attemptId) async {
    final OnProviderOrderModel order = onDemandOrderModel.value!;
    if (payingTaskIds.isNotEmpty) return _tasksPlan(order, attemptId);
    await _readRegion();
    return isExtra ? _extrasPlan(order, attemptId) : _bookingPlan(order, attemptId);
  }

  /// The tasks of a task job: the tasks and the booking.
  _OnDemandPlan _tasksPlan(OnProviderOrderModel order, String attemptId) {
    final Timestamp at = Timestamp.now();
    final String method = selectedPaymentMethod.value;
    final List<WalletOrderWrite> writes = TaskJobService.paymentWrites(bookingId: order.id, taskIds: payingTaskIds, method: method, refuseIfPaid: _byWallet, at: at);
    final GuardCheck check = TaskJobService.paidCheck(bookingId: order.id, taskIds: payingTaskIds, at: at);
    final PaidOnce once = PaidOnce();
    return _OnDemandPlan(
      id: attemptId,
      label: 'Payment',
      note: TaskJob.debitedNote,
      check: check,
      writes: writes,
      // Already paid is told as such, not as a failure.
      walletWrites: [
        for (final WalletOrderWrite w in writes) w.ref.parent.id == TaskJob.tasks ? once.refuse(w, paid: (stored) => stored['paid'] == true) : w,
      ],
      once: once,
      later: TaskJobService.guardWrites(bookingId: order.id, taskIds: payingTaskIds, method: method, amount: totalAmount.value, at: at),
      send: () => FireStoreUtils.commitOrderWrites(writes),
      afterPaid: () => unawaited(OnDemandNotifier.bookingPaid(order)),
    );
  }

  /// A new booking, or the hourly one paid with "Pay Now".
  _OnDemandPlan _bookingPlan(OnProviderOrderModel order, String attemptId) {
    final String idBefore = order.id;
    final String methodBefore = order.payment_method;
    final bool? statusBefore = order.paymentStatus;
    final bool? extraStatusBefore = order.extraPaymentStatus;
    final List<ExtraCharge>? chargesBefore = order.extraChargesList;
    // The booking before it is marked paid: its charges as loaded.
    final Map<String, dynamic> loaded = order.toJson();
    final String method = selectedPaymentMethod.value;
    final String bookingId = isNewBooking ? attemptId : order.id;
    // The amount includes the extra charges not paid yet: they are paid now
    // - those, on the booking as stored (a charge added since stays to pay).
    final List<ExtraCharge> paying = order.extraChargeItems;

    void apply() {
      order.id = bookingId;
      order.payment_method = method;
      order.paymentStatus = order.provider.priceUnit == "Fixed" && method == "cod" ? false : true;
      order.extraPaymentStatus = true;
      order.extraChargesList = chargesBefore?.map((e) => e.markPaid()).toList();
    }

    // Nothing is known to be written: a retry books (or pays) the same.
    void undo() {
      order.id = idBefore;
      order.payment_method = methodBefore;
      order.paymentStatus = statusBefore;
      order.extraPaymentStatus = extraStatusBefore;
      order.extraChargesList = chargesBefore;
    }

    apply();
    final WalletOrderWrite write;
    try {
      write = _bookingWrite(order, paying);
    } finally {
      undo();
    }
    final GuardCheck check = isNewBooking ? GuardCheck(write.ref.path) : BookingPayment.paid(CollectionName.providerOrders, bookingId);
    final PaidOnce once = PaidOnce();
    return _OnDemandPlan(
      id: attemptId,
      // A new booking's id names the attempt; its wallet row has its own.
      walletRowId: isNewBooking ? AttemptIds.of('$_paymentScope#wallet', Constant.getUuid) : attemptId,
      label: 'Booking',
      note: "Booking Amount debited".tr,
      check: check,
      writes: [write],
      walletWrites: [once.refuse(write)],
      once: once,
      later: [
        GuardWrite.set(write.ref.path, {
          ...write.data,
          // Saved later, the booking is not read: its charges as loaded.
          if (!isNewBooking) ...ExtraCharge.paidFields(loaded, paying),
        }),
      ],
      send: isNewBooking ? null : () => BookingPayment.commitOnce(check, [write]),
      apply: apply,
      // Only once the booking is saved (and, by wallet, paid), whenever that
      // is known: event 1 once per new booking, else the payment (event 14) -
      // not awaited, a failed push never holds up the booking - the
      // customer's region and the booking email.
      afterPaid: () {
        apply();
        unawaited(isNewBooking ? OnDemandNotifier.bookingPlaced(order) : OnDemandNotifier.bookingPaid(order));
        if (order.status == Constant.orderPlaced) {
          unawaited(TransactionGuard.after(() => FireStoreUtils.sendOrderOnDemandServiceEmail(orderModel: order)));
        }
        unawaited(TransactionGuard.after(() => FireStoreUtils.addCustomerRegion(order.regionId)));
      },
    );
  }

  /// The extra charges of a booking.
  _OnDemandPlan _extrasPlan(OnProviderOrderModel order, String attemptId) {
    final Map<String, dynamic> loaded = order.toJson();
    final Timestamp createdBefore = order.createdAt;
    final bool? extraStatusBefore = order.extraPaymentStatus;
    final List<ExtraCharge>? chargesBefore = order.extraChargesList;
    // Every charge not paid yet is paid now (the amount is their total):
    // those, on the booking as stored - a charge added since stays to pay.
    final List<ExtraCharge> paying = order.extraChargeItems;
    final Timestamp at = Timestamp.now();

    void apply() {
      order.createdAt = at;
      order.extraPaymentStatus = true;
      order.extraChargesList = chargesBefore?.map((e) => e.markPaid()).toList();
    }

    void undo() {
      order.createdAt = createdBefore;
      order.extraPaymentStatus = extraStatusBefore;
      order.extraChargesList = chargesBefore;
    }

    apply();
    final WalletOrderWrite write;
    try {
      write = _bookingWrite(order, paying);
    } finally {
      undo();
    }
    // The moment this payment writes on the booking proves it: a flag of the
    // booking could be another payment's.
    final GuardCheck check = GuardCheck(write.ref.path, field: 'createdAt', values: ['$at']);
    final PaidOnce once = PaidOnce();
    // The provider is credited the extra charges with the booking when it
    // completes (provider app). The customer's wallet is never touched for a
    // cash / gateway payment (it used to be debited here a second time, under
    // a "provider credited" row).
    return _OnDemandPlan(
      id: attemptId,
      label: 'Extra charge',
      note: "Booking Extra charge debited",
      check: check,
      writes: [write],
      walletWrites: [once.refuse(write, paid: (stored) => _chargesPaid(stored, paying))],
      once: once,
      later: [GuardWrite.set(write.ref.path, {...write.data, ...ExtraCharge.paidFields(loaded, paying)})],
      send: () => BookingPayment.commitOnce(check, [write]),
      apply: apply,
      afterPaid: () => unawaited(OnDemandNotifier.extraChargesPaid(order)),
    );
  }

  /// Pays or books: the wallet debit (if any) and what it pays in ONE
  /// transaction; a gateway's payment is never lost (spec F27). One at a time.
  Future<void> placeOrder() async {
    if (isOrderPlaced.value) return;
    // A gateway already took the money.
    final bool gatewayPaid = !_byWallet && !_byCash;
    if (!gatewayPaid && BookingPayment.blocked(_paymentScope)) return;
    isOrderPlaced.value = true;
    bool left = false;
    final int mark = TransactionGuard.mark();
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      if (gatewayPaid) {
        left = true;
        await _recordGateway(mark);
      } else {
        left = await _pay(await _plan(await _attemptId()), mark);
      }
    } catch (e) {
      log('On Demand payment not recorded: $e');
      if (gatewayPaid && e is! TransactionBusyException) {
        BookingPayment.tell(const UnconfirmedException(paid: true));
      } else {
        BookingPayment.tell(e);
      }
    } finally {
      // The page is closing, or the money is taken: nothing more to pay on it.
      if (!left) isOrderPlaced.value = false;
    }
  }

  /// By wallet or cash. True when the page is left.
  Future<bool> _pay(_OnDemandPlan plan, int mark) async {
    // Known only later: it is not paid again from this page.
    void paidLate() {
      plan.afterPaid();
      if (payingTaskIds.isNotEmpty || isExtra) return;
      isOrderPlaced.value = true;
      if (!isClosed) _openBookings(mark);
    }

    final String scope = _paymentScope;
    if (_byWallet) {
      final WalletPayOutcome outcome = await WalletCheckout.pay(
        commit: () => FireStoreUtils.payFromWallet(
          amount: totalAmount.value,
          userId: FireStoreUtils.getCurrentUid(),
          walletTransaction: _walletRow(id: plan.walletRowId ?? plan.id, orderId: plan.orderId, note: plan.note),
          orderWrites: plan.walletWrites,
          scope: scope,
          label: plan.label,
          checks: totalAmount.value > 0 ? const [] : [plan.check],
          onLate: paidLate,
        ),
      );
      if (plan.once.alreadyPaid || outcome != WalletPayOutcome.paid) {
        ShowToastDialog.closeLoader();
        if (plan.once.alreadyPaid) {
          TransactionGuard.show(AlreadyDoneException(scope));
        } else {
          WalletCheckout.showFailure(outcome);
        }
        return false;
      }
    } else if (isNewBooking) {
      await FireStoreUtils.saveOnline(plan.writes, scope: scope, id: plan.id, label: plan.label, checks: [plan.check], onLate: paidLate);
    } else {
      await BookingPayment.saveOnce(plan.check, plan.writes, scope: scope, id: plan.id, label: plan.label, onLate: paidLate);
    }
    _done(plan, mark);
    return true;
  }

  /// Saves what the gateway was paid for, or keeps it to be saved later.
  Future<void> _recordGateway(int mark) async {
    final _OnDemandPlan plan = _prepared ?? await _plan(AttemptIds.of(_paymentScope, isNewBooking ? () => _bookings.doc().id : Constant.getUuid));
    _prepared = null;
    try {
      await BookingPayment.record(scope: _paymentScope, id: plan.id, label: plan.label, check: plan.check, writes: plan.later, send: plan.send, onLate: plan.afterPaid);
    } on UnconfirmedException catch (e) {
      // This payment keeps its id: another booking gets its own.
      if (isNewBooking) AttemptIds.done(_paymentScope);
      ShowToastDialog.closeLoader();
      _leave(mark);
      TransactionGuard.show(e);
      return;
    }
    _done(plan, mark);
  }

  void _done(_OnDemandPlan plan, int mark) {
    plan.apply?.call();
    plan.afterPaid();
    ShowToastDialog.closeLoader();
    if (payingTaskIds.isNotEmpty) {
      ShowToastDialog.showToast("Payment successfully".tr);
    } else if (!isExtra && onDemandOrderModel.value?.status == Constant.orderPlaced) {
      ShowToastDialog.showToast("OnDemand Service successfully booked".tr);
    }
    _leave(mark);
  }

  /// After the tasks of a job, back on its booking, where the job goes on;
  /// else on the bookings.
  void _leave(int mark) {
    if (payingTaskIds.isEmpty) return _openBookings(mark);
    if (!TransactionGuard.leftSince(mark)) Get.back();
  }

  void _openBookings(int mark) {
    if (TransactionGuard.leftSince(mark)) return;
    Get.offAll(const OnDemandDashboardScreen());
    OnDemandDashboardController controller = Get.put(OnDemandDashboardController());
    controller.selectedIndex.value = 2;
  }

  Rx<WalletSettingModel> walletSettingModel = WalletSettingModel().obs;
  Rx<CodSettingModel> cashOnDeliverySettingModel = CodSettingModel().obs;
  Rx<PayFastModel> payFastModel = PayFastModel().obs;
  Rx<MercadoPagoModel> mercadoPagoModel = MercadoPagoModel().obs;
  Rx<PayPalModel> payPalModel = PayPalModel().obs;
  Rx<StripeModel> stripeModel = StripeModel().obs;
  Rx<FlutterWaveModel> flutterWaveModel = FlutterWaveModel().obs;
  Rx<PayStackModel> payStackModel = PayStackModel().obs;
  Rx<PaytmModel> paytmModel = PaytmModel().obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;

  Rx<MidTrans> midTransModel = MidTrans().obs;
  Rx<OrangeMoney> orangeMoneyModel = OrangeMoney().obs;
  Rx<Xendit> xenditModel = Xendit().obs;

  /// The hosted gateways' public settings (HostedGateways), by method name.
  final RxMap<String, HostedGatewaySettings> hostedSettings = <String, HostedGatewaySettings>{}.obs;

  /// Region the loaded payment methods were filtered for (spec 18.7).
  String? _paymentRegionId;

  /// Re-filters the payment methods for [regionId] (the provider's region) when it
  /// differs from the loaded one, keeping the customer's current choice.
  Future<void> refreshPaymentRegion(String? regionId) async {
    if (regionId == _paymentRegionId) return;
    final String keep = selectedPaymentMethod.value;
    razorPay.clear();
    await getPaymentSettings(regionId: regionId);
    // Keep the customer's choice only if that method is still usable in the
    // new region; otherwise clear it so checkout asks again.
    if (keep.isNotEmpty && GatewayCharge.isUsable(keep, _paymentRegionId)) {
      selectedPaymentMethod.value = keep;
    } else if (!GatewayCharge.isUsable(selectedPaymentMethod.value, _paymentRegionId)) {
      selectedPaymentMethod.value = '';
    }
  }

  Future<void> getPaymentSettings({String? regionId}) async {
    _paymentRegionId = regionId;
    isLoading.value = true;
    await FireStoreUtils.getPaymentSettingsData().then((value) {
      stripeModel.value = StripeModel.fromJson(RegionService.gatewaySettings(Preferences.stripeSettings, regionId));
      payPalModel.value = PayPalModel.fromJson(RegionService.gatewaySettings(Preferences.paypalSettings, regionId));
      payStackModel.value = PayStackModel.fromJson(RegionService.gatewaySettings(Preferences.payStack, regionId));
      mercadoPagoModel.value = MercadoPagoModel.fromJson(RegionService.gatewaySettings(Preferences.mercadoPago, regionId));
      flutterWaveModel.value = FlutterWaveModel.fromJson(RegionService.gatewaySettings(Preferences.flutterWave, regionId));
      paytmModel.value = PaytmModel.fromJson(RegionService.gatewaySettings(Preferences.paytmSettings, regionId));
      payFastModel.value = PayFastModel.fromJson(RegionService.gatewaySettings(Preferences.payFastSettings, regionId));
      razorPayModel.value = RazorPayModel.fromJson(RegionService.gatewaySettings(Preferences.razorpaySettings, regionId));
      midTransModel.value = MidTrans.fromJson(RegionService.gatewaySettings(Preferences.midTransSettings, regionId));
      orangeMoneyModel.value = OrangeMoney.fromJson(RegionService.gatewaySettings(Preferences.orangeMoneySettings, regionId));
      xenditModel.value = Xendit.fromJson(RegionService.gatewaySettings(Preferences.xenditSettings, regionId));
      walletSettingModel.value = WalletSettingModel.fromJson(RegionService.gatewaySettings(Preferences.walletSettings, regionId));
      cashOnDeliverySettingModel.value = CodSettingModel.fromJson(RegionService.gatewaySettings(Preferences.codSettings, regionId));
      // Offered only in their own country (RegionService.gatewaySettings).
      hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(RegionService.gatewaySettings(g.prefsKey, regionId))});

      if (walletSettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.wallet.name;
      } else if (cashOnDeliverySettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.cod.name;
      } else if (stripeModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.stripe.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.stripe.name;
      } else if (payPalModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.paypal.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.paypal.name;
      } else if (payStackModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payStack.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.payStack.name;
      } else if (mercadoPagoModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.mercadoPago.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.mercadoPago.name;
      } else if (flutterWaveModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.flutterWave.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.flutterWave.name;
      } else if (payFastModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payFast.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.payFast.name;
      } else if (razorPayModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.razorpay.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.razorpay.name;
      } else if (midTransModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.midTrans.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.midTrans.name;
      } else if (orangeMoneyModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.orangeMoney.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.orangeMoney.name;
      } else if (xenditModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.xendit.name, regionId)) {
        selectedPaymentMethod.value = PaymentGateway.xendit.name;
      } else {
        // MyCoolPay, MyPVIT, Sebpay (HostedGateways), last.
        final HostedGateway? hosted = HostedGateways.all.where((g) => hostedSettings[g.method]?.enable == true && GatewayCharge.canChargeIn(g.method, regionId)).firstOrNull;
        if (hosted != null) selectedPaymentMethod.value = hosted.method;
      }
      Stripe.publishableKey = stripeModel.value.clientpublishableKey.toString();
      Stripe.merchantIdentifier = 'spideli Customer';
      // An invalid publishable key in the admin settings must not throw an
      // unhandled error when the checkout opens: Stripe stays unusable, the
      // other payment methods work.
      Stripe.instance.applySettings().catchError((Object e) => log('Stripe settings not applied: $e'));
      setRef();

      razorPay.on(Razorpay.EVENT_PAYMENT_SUCCESS, handlePaymentSuccess);
      razorPay.on(Razorpay.EVENT_EXTERNAL_WALLET, handleExternalWaller);
      razorPay.on(Razorpay.EVENT_PAYMENT_ERROR, handlePaymentError);
      isLoading.value = false;
    });
  }

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the booking's region's (else the provider's), whose methods are offered (GatewayCharge).
  String? get chargeCurrency => RegionService.currencyForRecord(_paymentRegionId)?.code;

  /// What [method] charges for [amount] here, or null after telling the
  /// customer why it cannot (the gateway is then not opened).
  GatewayCharge? gatewayCharge(String method, Object? amount) => GatewayCharge.start(method, amount, chargeCurrency);

  /// Razorpay: its order, in the charge's currency and smallest unit, then
  /// its checkout.
  Future<void> razorpayMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      final CreateRazorPayOrderModel? order = await RazorPayController().createOrderRazorPay(amount: charge.amountNum.toDouble(), razorpayModel: razorPayModel.value, currency: charge.currency).timeout(TransactionGuard.gatewayLimit);
      ShowToastDialog.closeLoader();
      if (order == null) {
        Get.back();
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        return;
      }
      openCheckout(amount: amount, orderId: order.id);
    }, prepare: prepareForGateway);
  }

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.stripe.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      try {
        Map<String, dynamic>? paymentIntentData = await createStripeIntent(charge: charge);
        ShowToastDialog.closeLoader();
        if (paymentIntentData!.containsKey("error")) {
          Get.back();
          ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        } else {
          await Stripe.instance.initPaymentSheet(
            paymentSheetParameters: SetupPaymentSheetParameters(
              paymentIntentClientSecret: paymentIntentData['client_secret'],
              allowsDelayedPaymentMethods: false,
              googlePay: PaymentSheetGooglePay(merchantCountryCode: 'US', testEnv: true, currencyCode: charge.currency),
              // Not custom flow: presentPaymentSheet() itself confirms (charges).
              customFlow: false,
              style: ThemeMode.system,
              appearance: PaymentSheetAppearance(colors: PaymentSheetAppearanceColors(primary: AppThemeData.primary300)),
              merchantDisplayName: 'GoRide',
            ),
          );
          displayStripePaymentSheet(amount: amount);
        }
      } catch (e, s) {
        log("$e \n$s");
        rethrow;
      }
    }, prepare: prepareForGateway);
  }

  Future<void> displayStripePaymentSheet({required String amount}) async {
    try {
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet().then((value) {
        ShowToastDialog.showToast("Payment successfully".tr);
        placeOrder();
      });
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      log("stripe sheet: $e");
      TransactionGuard.show(e);
    }
  }

  Future createStripeIntent({required GatewayCharge charge}) async {
    try {
      Map<String, dynamic> body = {
        'amount': charge.units.toString(),
        'currency': charge.currency,
        'payment_method_types[]': 'card',
        "description": "Strip Payment",
        "shipping[name]": Constant.userModel?.fullName(),
        "shipping[address][line1]": "510 Townsend St",
        "shipping[address][postal_code]": "98140",
        "shipping[address][city]": "San Francisco",
        "shipping[address][state]": "CA",
        "shipping[address][country]": "US",
      };
      var stripeSecret = stripeModel.value.stripeSecret;
      var response = await http.post(
        Uri.parse('https://api.stripe.com/v1/payment_intents'),
        body: body,
        headers: {'Authorization': 'Bearer $stripeSecret', 'Content-Type': 'application/x-www-form-urlencoded'},
      ).timeout(TransactionGuard.gatewayLimit);

      return jsonDecode(response.body);
    } catch (e) {
      log(e.toString());
      rethrow;
    }
  }

  //mercadoo
  Future<Null> mercadoPagoMakePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.mercadoPago.name, amount);
    if (charge == null) return null;
    await BookingPayment.openGateway(_paymentScope, () async {
      final headers = {'Authorization': 'Bearer ${mercadoPagoModel.value.accessToken}', 'Content-Type': 'application/json'};

      final body = jsonEncode({
        "items": [
          {
            "title": "Test",
            "description": "Test Payment",
            "quantity": 1,
            "currency_id": charge.currency,
            "unit_price": charge.amountNum,
          },
        ],
        "payer": {"email": Constant.userModel?.email},
        "back_urls": {"failure": "${Constant.globalUrl}payment/failure", "pending": "${Constant.globalUrl}payment/pending", "success": "${Constant.globalUrl}payment/success"},
        "auto_return": "approved",
        // Automatically return after payment is approved
      });

      final response = await http.post(Uri.parse("https://api.mercadopago.com/checkout/preferences"), headers: headers, body: body).timeout(TransactionGuard.gatewayLimit);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        ShowToastDialog.closeLoader();
        Get.to(MercadoPagoScreen(initialURl: data['init_point']))!.then((value) {
          if (value == null) {
            // Not known: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            placeOrder();
          } else {
            ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
          }
        });
      } else {
        ShowToastDialog.closeLoader();
        print('Error creating preference: ${response.body}');
        return;
      }
    }, prepare: prepareForGateway);
  }

  //Paypal
  Future<void> paypalPaymentSheet(String amount, context) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.paypal.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      ShowToastDialog.closeLoader();
      if (!context.mounted) return;
      MaintenanceMode.holdBriefly();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder:
              (BuildContext context) => UsePaypal(
                sandboxMode: payPalModel.value.isLive == true ? false : true,
                clientId: payPalModel.value.paypalClient ?? '',
                secretKey: payPalModel.value.paypalSecret ?? '',
                returnURL: "com.parkme://paypalpay",
                cancelURL: "com.parkme://paypalpay",
                transactions: [
                  {
                    "amount": {
                      "total": charge.amount,
                      "currency": charge.currency,
                      "details": {"subtotal": charge.amount},
                    },
                  },
                ],
                note: "Contact us for any questions on your order.",
                onSuccess: (Map params) async {
                  unawaited(GatewayRequest.afterPage(placeOrder));
                  ShowToastDialog.showToast("Payment Successful!!".tr);
                },
                onError: (error) {
                  if (GatewayRequest.payPalUnanswered(error)) return;
                  Get.back();
                  ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
                },
                onCancel: (params) {
                  Get.back();
                  ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
                },
              ),
        ),
      );
    }, prepare: prepareForGateway);
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payStack.name, totalAmount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      await PayStackURLGen.payStackURLGen(
        amount: charge.units.toString(),
        currency: charge.currency,
        secretKey: payStackModel.value.secretKey.toString(),
        userModel: Constant.userModel!,
      ).timeout(TransactionGuard.gatewayLimit).then((value) async {
        if (value != null) {
          PayStackUrlModel payStackModel0 = value;
          ShowToastDialog.closeLoader();
          Get.to(
            PayStackScreen(
              secretKey: payStackModel.value.secretKey.toString(),
              callBackUrl: payStackModel.value.callbackURL.toString(),
              initialURl: payStackModel0.data.authorizationUrl,
              amount: totalAmount,
              reference: payStackModel0.data.reference,
            ),
          )!.then((value) {
            if (value == null) {
              // Not known: it may be paid.
              TransactionGuard.show(const UnconfirmedException());
            } else if (value == true) {
              ShowToastDialog.showToast("Payment Successful!!".tr);
              placeOrder();
            } else {
              ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
            }
          });
        } else {
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
        }
      });
    }, prepare: prepareForGateway);
  }

  //flutter wave Payment Method
  Future<Null> flutterWaveInitiatePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.flutterWave.name, amount);
    if (charge == null) return null;
    await BookingPayment.openGateway(_paymentScope, () async {
      final url = Uri.parse('https://api.flutterwave.com/v3/payments');
      final headers = {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'};

      final body = jsonEncode({
        "tx_ref": _ref,
        "amount": charge.amount,
        "currency": charge.currency,
        "redirect_url": "${Constant.globalUrl}payment/success",
        "payment_options": "ussd, card, barter, payattitude",
        "customer": {"email": Constant.userModel?.email.toString(), "phonenumber": Constant.userModel?.phoneNumber, "name": Constant.userModel?.fullName()},
        "customizations": {"title": "Payment for Services", "description": "Payment for XYZ services"},
      });

      final response = await http.post(url, headers: headers, body: body).timeout(TransactionGuard.gatewayLimit);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        ShowToastDialog.closeLoader();
        Get.to(MercadoPagoScreen(initialURl: data['data']['link']))!.then((value) {
          if (value == null) {
            // Not known: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            placeOrder();
          } else {
            ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
          }
        });
      } else {
        ShowToastDialog.closeLoader();
        print('Payment initialization failed: ${response.body}');
        return;
      }
    }, prepare: prepareForGateway);
  }

  String? _ref;

  void setRef() {
    maths.Random numRef = maths.Random();
    int year = DateTime.now().year;
    int refNumber = numRef.nextInt(20000);
    if (Platform.isAndroid) {
      _ref = "AndroidRef$year$refNumber";
    } else if (Platform.isIOS) {
      _ref = "IOSRef$year$refNumber";
    }
  }

  // payFast
  Future<void> payFastPayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payFast.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      final String html = await PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: Constant.userModel!).timeout(TransactionGuard.gatewayLimit);
      ShowToastDialog.closeLoader();
      Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value))!.then((isDone) {
        if (isDone == null) {
          // Not known: it may be paid.
          TransactionGuard.show(const UnconfirmedException());
        } else if (isDone == true) {
          Get.back();
          ShowToastDialog.showToast("Payment successfully".tr);
          placeOrder();
        } else if (isDone == false) {
          Get.back();
          ShowToastDialog.showToast("Payment Failed".tr);
        }
      });
    }, prepare: prepareForGateway);
  }

  ///Paytm payment function
  Future<void> getPaytmCheckSum(context, {required double amount}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    String getChecksum = "${Constant.globalUrl}payments/getpaytmchecksum";

    final response = await http.post(
      Uri.parse(getChecksum),
      headers: {},
      body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString()},
    ).timeout(TransactionGuard.gatewayLimit);

    final data = jsonDecode(response.body);
    await verifyCheckSum(checkSum: data["code"], amount: amount, orderId: orderId).then((value) {
      initiatePayment(amount: amount, orderId: orderId).then((value) {
        String callback = "";
        if (paytmModel.value.isSandboxEnabled == true) {
          callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
        } else {
          callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
        }

        GetPaymentTxtTokenModel result = value;
        startTransaction(context, txnTokenBy: result.body.txnToken ?? '', orderId: orderId, amount: amount, callBackURL: callback, isStaging: paytmModel.value.isSandboxEnabled);
      });
    });
  }

  Future<void> startTransaction(context, {required String txnTokenBy, required orderId, required double amount, required callBackURL, required isStaging}) async {
    // try {
    //   var response = AllInOneSdk.startTransaction(
    //     paytmModel.value.paytmMID.toString(),
    //     orderId,
    //     amount.toString(),
    //     txnTokenBy,
    //     callBackURL,
    //     isStaging,
    //     true,
    //     true,
    //   );
    //
    //   response.then((value) {
    //     if (value!["RESPMSG"] == "Txn Success") {
    //       print("txt done!!");
    //       ShowToastDialog.showToast("Payment Successful!!");
    //       placeOrder();
    //     }
    //   }).catchError((onError) {
    //     if (onError is PlatformException) {
    //       Get.back();
    //
    //       ShowToastDialog.showToast(onError.message.toString());
    //     } else {
    //       log("======>>2");
    //       Get.back();
    //       ShowToastDialog.showToast(onError.message.toString());
    //     }
    //   });
    // } catch (err) {
    //   Get.back();
    //   ShowToastDialog.showToast(err.toString());
    // }
  }

  Future verifyCheckSum({required String checkSum, required double amount, required orderId}) async {
    String getChecksum = "${Constant.globalUrl}payments/validatechecksum";
    final response = await http.post(
      Uri.parse(getChecksum),
      headers: {},
      body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString(), "checksum_value": checkSum},
    ).timeout(TransactionGuard.gatewayLimit);
    final data = jsonDecode(response.body);
    return data['status'];
  }

  Future<GetPaymentTxtTokenModel> initiatePayment({required double amount, required orderId}) async {
    String initiateURL = "${Constant.globalUrl}payments/initiatepaytmpayment";
    String callback = "";
    if (paytmModel.value.isSandboxEnabled == true) {
      callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    } else {
      callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    }
    final response = await http.post(
      Uri.parse(initiateURL),
      headers: {},
      body: {
        "mid": paytmModel.value.paytmMID,
        "order_id": orderId,
        "key_secret": paytmModel.value.pAYTMMERCHANTKEY,
        "amount": amount.toString(),
        "currency": "INR",
        "callback_url": callback,
        "custId": FireStoreUtils.getCurrentUid(),
        "issandbox": paytmModel.value.isSandboxEnabled == true ? "1" : "2",
      },
    ).timeout(TransactionGuard.gatewayLimit);
    final data = jsonDecode(response.body);
    if (data["body"]["txnToken"] == null || data["body"]["txnToken"].toString().isEmpty) {
      Get.back();
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
    }
    return GetPaymentTxtTokenModel.fromJson(data);
  }

  ///RazorPay payment function
  final Razorpay razorPay = Razorpay();

  void openCheckout({required amount, required orderId}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    var options = {
      'key': razorPayModel.value.razorpayKey,
      'amount': charge.units,
      'name': 'spideli',
      'order_id': orderId,
      "currency": charge.currency,
      'description': 'wallet Topup',
      'retry': {'enabled': true, 'max_count': 1},
      'send_sms_hash': true,
      'prefill': {'contact': Constant.userModel?.phoneNumber, 'email': Constant.userModel?.email},
      'external': {
        'wallets': ['paytm'],
      },
    };

    try {
      MaintenanceMode.holdBriefly();
      razorPay.open(options);
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Successful!!".tr);
    placeOrder();
  }

  void handleExternalWaller(ExternalWalletResponse response) {
    Get.back();
    ShowToastDialog.showToast(ExternalWallet.processingMessage(response.walletName));
  }

  void handlePaymentError(PaymentFailureResponse response) {
    Get.back();
    ShowToastDialog.showToast("Payment Failed!!".tr);
  }

  bool isCurrentDateInRange(DateTime startDate, DateTime endDate) {
    final currentDate = DateTime.now();
    return currentDate.isAfter(startDate) && currentDate.isBefore(endDate);
  }

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.midTrans.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      await createPaymentLink(amount: charge.units).then((url) {
        ShowToastDialog.closeLoader();
        if (url != '') {
          Get.to(() => MidtransScreen(initialURl: url))!.then((value) {
            if (value == null) {
              // Not known: it may be paid.
              TransactionGuard.show(const UnconfirmedException());
            } else if (value == true) {
              ShowToastDialog.showToast("Payment Successful!!".tr);
              placeOrder();
            } else {
              ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
            }
          });
        }
      });
    }, prepare: prepareForGateway);
  }

  Future<String> createPaymentLink({required dynamic amount}) async {
    var ordersId = const Uuid().v1();
    final url = Uri.parse(midTransModel.value.isSandbox! ? 'https://api.sandbox.midtrans.com/v1/payment-links' : 'https://api.midtrans.com/v1/payment-links');

    final response = await http.post(
      url,
      headers: {'Accept': 'application/json', 'Content-Type': 'application/json', 'Authorization': generateBasicAuthHeader(midTransModel.value.serverKey!)},
      body: jsonEncode({
        'transaction_details': {'order_id': ordersId, 'gross_amount': double.parse(amount.toString()).toInt()},
        'usage_limit': 2,
        "callbacks": {"finish": "https://www.google.com?merchant_order_id=$ordersId"},
      }),
    ).timeout(TransactionGuard.gatewayLimit);

    if (response.statusCode == 200 || response.statusCode == 201) {
      final responseData = jsonDecode(response.body);
      return responseData['payment_url'];
    } else {
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
      return '';
    }
  }

  String generateBasicAuthHeader(String apiKey) {
    String credentials = '$apiKey:';
    String base64Encoded = base64Encode(utf8.encode(credentials));
    return 'Basic $base64Encoded';
  }

  ///Orangepay payment

  // static variables to store transaction session
  static String accessToken = '';
  static String payToken = '';
  static String orderId = '';
  static String amount = '';

  Future<void> orangeMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.orangeMoney.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      reset();

      var id = const Uuid().v4();
      var paymentURL = await fetchToken(context: context, orderId: id, amount: charge.amount, currency: charge.currency);

      ShowToastDialog.closeLoader();

      if (paymentURL.toString().isNotEmpty) {
        Get.to(() => OrangeMoneyScreen(initialURl: paymentURL, accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken))!.then((value) {
          if (value == null) {
            // Not known: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            placeOrder();
          }
        });
      } else {
        ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
      }
    }, prepare: prepareForGateway);
  }

  Future<String> fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
    String apiUrl = 'https://api.orange.com/oauth/v3/token';
    Map<String, String> requestBody = {'grant_type': 'client_credentials'};

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': "Basic ${orangeMoneyModel.value.auth ?? ''}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
      body: requestBody,
    ).timeout(TransactionGuard.gatewayLimit);

    if (response.statusCode == 200) {
      Map<String, dynamic> responseData = jsonDecode(response.body);

      accessToken = responseData['access_token'] ?? '';
      if (accessToken.isEmpty) {
        ShowToastDialog.showToast("Failed to get access token".tr);
        return '';
      }

      return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  Future<String> webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
    orderId = orderIdData;
    amount = amountData;

    // ✅ Null-safe handling
    bool isSandbox = orangeMoneyModel.value.isSandbox ?? false;

    String apiUrl = isSandbox ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';

    Map<String, String> requestBody = {
      "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
      "currency": isSandbox ? "OUV" : currency,
      "order_id": orderId,
      "amount": amount,
      "reference": 'Y-Note Test',
      "lang": "en",
      "return_url": orangeMoneyModel.value.returnUrl ?? "",
      "cancel_url": orangeMoneyModel.value.cancelUrl ?? "",
      "notif_url": orangeMoneyModel.value.notifUrl ?? "",
    };

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: json.encode(requestBody),
    ).timeout(TransactionGuard.gatewayLimit);

    if (response.statusCode == 201) {
      Map<String, dynamic> responseData = jsonDecode(response.body);
      if (responseData['message'] == 'OK') {
        payToken = responseData['pay_token'] ?? '';
        return responseData['payment_url'] ?? '';
      } else {
        return '';
      }
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  static void reset() {
    accessToken = '';
    payToken = '';
    orderId = '';
    amount = '';
  }

  // static String accessToken = '';
  // static String payToken = '';
  // static String orderId = '';
  // static String amount = '';
  //
  // Future<void> orangeMakePayment({required String amount, required BuildContext context}) async {
  //   reset();
  //   var id = const Uuid().v4();
  //   var paymentURL = await fetchToken(context: context, orderId: id, amount: amount, currency: 'USD');
  //   ShowToastDialog.closeLoader();
  //   if (paymentURL.toString() != '') {
  //     Get.to(
  //       () => OrangeMoneyScreen(initialURl: paymentURL, accessToken: accessToken, amount: amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken),
  //     )!.then((value) {
  //       if (value == true) {
  //         ShowToastDialog.showToast("Payment Successful!!".tr);
  //         placeOrder();
  //         ();
  //       }
  //     });
  //   } else {
  //     ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
  //   }
  // }
  //
  // Future fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
  //   String apiUrl = 'https://api.orange.com/oauth/v3/token';
  //   Map<String, String> requestBody = {'grant_type': 'client_credentials'};
  //
  //   var response = await http.post(
  //     Uri.parse(apiUrl),
  //     headers: <String, String>{'Authorization': "Basic ${orangeMoneyModel.value.auth!}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
  //     body: requestBody,
  //   );
  //
  //   // Handle the response
  //
  //   if (response.statusCode == 200) {
  //     Map<String, dynamic> responseData = jsonDecode(response.body);
  //
  //     accessToken = responseData['access_token'];
  //     // ignore: use_build_context_synchronously
  //     return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
  //   } else {
  //     ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
  //     return '';
  //   }
  // }
  //
  // Future webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
  //   orderId = orderIdData;
  //   amount = amountData;
  //   String apiUrl =
  //       orangeMoneyModel.value.isSandbox! == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';
  //   Map<String, String> requestBody = {
  //     "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
  //     "currency": orangeMoneyModel.value.isSandbox == true ? "OUV" : currency,
  //     "order_id": orderId,
  //     "amount": amount,
  //     "reference": 'Y-Note Test',
  //     "lang": "en",
  //     "return_url": orangeMoneyModel.value.returnUrl ?? "",
  //     "cancel_url": orangeMoneyModel.value.cancelUrl ?? "",
  //     "notif_url": orangeMoneyModel.value.notifUrl ?? "",
  //     // "return_url": orangeMoneyModel.value.returnUrl!.toString(),
  //     // "cancel_url": orangeMoneyModel.value.cancelUrl!.toString(),
  //     // "notif_url": orangeMoneyModel.value.notifUrl!.toString(),
  //   };
  //
  //   var response = await http.post(
  //     Uri.parse(apiUrl),
  //     headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
  //     body: json.encode(requestBody),
  //   );
  //
  //   // Handle the response
  //   if (response.statusCode == 201) {
  //     Map<String, dynamic> responseData = jsonDecode(response.body);
  //     if (responseData['message'] == 'OK') {
  //       payToken = responseData['pay_token'];
  //       return responseData['payment_url'];
  //     } else {
  //       return '';
  //     }
  //   } else {
  //     ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
  //     return '';
  //   }
  // }
  //
  // static void reset() {
  //   accessToken = '';
  //   payToken = '';
  //   orderId = '';
  //   amount = '';
  // }

  ///XenditPayment
  Future<void> xenditPayment(context, amount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.xendit.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      await createXenditInvoice(amount: charge.amountNum, currency: charge.currency).then((model) {
        ShowToastDialog.closeLoader();
        if (model.id != null) {
          Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey!.toString()))!.then((value) {
            if (value == null) {
              // Not known: it may be paid.
              TransactionGuard.show(const UnconfirmedException());
            } else if (value == true) {
              ShowToastDialog.showToast("Payment Successful!!".tr);
              placeOrder();
              ();
            } else {
              ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
            }
          });
        }
      });
    }, prepare: prepareForGateway);
  }

  Future<XenditModel> createXenditInvoice({required dynamic amount, required String currency}) async {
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
      'currency': currency,
    });

    try {
      final response = await http.post(Uri.parse(url), headers: headers, body: body).timeout(TransactionGuard.gatewayLimit);

      if (response.statusCode == 200 || response.statusCode == 201) {
        XenditModel model = XenditModel.fromJson(jsonDecode(response.body));
        return model;
      } else {
        return XenditModel();
      }
    } on FormatException {
      return XenditModel();
    }
  }

  /// MyCoolPay, MyPVIT, Sebpay (HostedGateways): opened and confirmed by the
  /// server. Every outcome but paid has already been told to the customer.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    // An hourly booking, its extra charges or its tasks: the booking exists.
    final String? bookingId = onDemandOrderModel.value?.id;
    if (!await BookingPayment.ready(_paymentScope, prepare: prepareForGateway)) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: _paymentRegionId,
      purpose: 'on_demand',
      refId: (bookingId != null && bookingId.isNotEmpty) ? bookingId : null,
      name: Constant.userModel?.fullName(),
      phone: Constant.userModel?.phoneNumber,
      email: Constant.userModel?.email,
    );
    if (outcome.paid) {
      ShowToastDialog.showToast("Payment Successful!!".tr);
      await placeOrder();
    }
  }
}

/// A payment worked out before any money moves
/// ([OnDemandPaymentController._plan]).
class _OnDemandPlan {
  const _OnDemandPlan({
    required this.id,
    required this.label,
    required this.note,
    required this.check,
    required this.writes,
    required this.walletWrites,
    required this.once,
    required this.later,
    required this.afterPaid,
    this.walletRowId,
    this.send,
    this.apply,
  });

  /// The attempt's id.
  final String id;
  final String? walletRowId;
  final String label;

  /// The wallet row's.
  final String note;

  /// Proves this payment.
  final GuardCheck check;
  final List<WalletOrderWrite> writes;

  /// [writes], refused ([once]) when it is paid already.
  final List<WalletOrderWrite> walletWrites;
  final PaidOnce once;

  /// What a gateway payment whose save failed writes later.
  final List<GuardWrite> later;

  /// How a gateway payment is saved first, when not with [later].
  final Future<void> Function()? send;

  /// Marks the model paid.
  final void Function()? apply;
  final void Function() afterPaid;

  /// The booking's id.
  String get orderId => writes.last.ref.id;
}
