import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/gateway_request.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/service/send_notification.dart';
import 'package:customer/service/push_message.dart';
import 'package:customer/utils/carrier_owner_link.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/tax_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';
import '../models/parcel_order_model.dart';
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
import '../models/user_model.dart';
import '../payment/mercado_pago_screen.dart';
import '../payment/pay_fast_screen.dart';
import '../payment/get_paytm_txt_token.dart';
import '../payment/midtrans_screen.dart';
import '../payment/orange_pay_screen.dart';
import '../payment/paystack/pay_stack_screen.dart';
import '../payment/paystack/pay_stack_url_model.dart';
import '../payment/paystack/paystack_url_genrater.dart';
import '../payment/stripe_failed_model.dart';
import '../payment/xendit_model.dart';
import '../payment/xendit_screen.dart';
import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../screen_ui/parcel_service/order_successfully_placed.dart';
import '../screen_ui/parcel_service/parcel_dashboard_screen.dart';
import '../service/fire_store_utils.dart';
import '../service/parcel_shipping_service.dart';
import '../service/parcel_receiver_sms.dart';
import '../utils/parcel_pricing.dart';
import '../utils/parcel_bill.dart';
import '../utils/platform_fee_charge.dart';
import '../utils/wallet_checkout.dart';
import '../themes/app_them_data.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/preferences.dart';
import '../utils/external_wallet.dart';

class ParcelOrderConfirmationController extends GetxController {
  RxBool isLoading = true.obs;
  final Rx<ParcelOrderModel> parcelOrder = ParcelOrderModel().obs;

  /// The parcel's region: its own `regionId`, else the region the sender's
  /// location resolves to. Decides currency and payment methods.
  String? get parcelRegionId {
    final String? own = parcelOrder.value.regionId;
    if (own != null && own.isNotEmpty) return own;
    return RegionService.regionAt(parcelOrder.value.senderLatLong?.latitude, parcelOrder.value.senderLatLong?.longitude);
  }

  /// The region whose `parcelSmsFee` applies (point 54: the sender's region,
  /// [parcelRegionId] - the same one the order, its currency and its payment
  /// methods use). When the pickup point resolves to no single region it is
  /// null and [ParcelReceiverSms.offer] charges the default fee (50), never
  /// another region's fee in this order's currency.
  String? get smsFeeRegionId => parcelRegionId;

  CurrencyModel? get parcelCurrency => RegionService.currencyForRecord(parcelRegionId);

  /// Unpriced quote request (route not served): nothing to pay yet.
  bool get isQuoteRequest => parcelOrder.value.quoteRequested == true && parcelOrder.value.manualPrice == null;

  /// Paying a quote priced by the admin (the order already exists).
  bool get isQuotePayment => parcelOrder.value.quoteReadyToPay;

  /// Receiver-pays (cash) is only offered for same-city parcels: elsewhere
  /// the receiver is in another region / currency. A pickup-point leg has no
  /// driver meeting the payer at a door either.
  bool get senderMustPay => (parcelOrder.value.scope ?? ParcelScope.city) != ParcelScope.city || isQuotePayment || parcelOrder.value.usesPickupPoint;

  /// Cash (cod) is not offered when either leg goes through a pickup point.
  bool get cashAllowed => !parcelOrder.value.usesPickupPoint;

  /// The platform fee charged at this checkout: the section's fee while the
  /// admin has it enabled, else 0 (it used to be added to the total even when
  /// disabled, with no "Platform fee" line shown). What is written on the
  /// order (`platformFee`, `platformTax`) is exactly what was charged, so the
  /// receipt, the refund and the Driver app's cash total read the same.
  double get platformFee => PlatformFeeCharge.current().fee;

  /// Fixed scope tax, added to the payable total after taxes / coupon.
  double get scopeTax => parcelOrder.value.scopeTaxAmount;

  /// Door / pickup-point charges (priceBreakdown.options = pickupCharge +
  /// deliveryCharge), added to the payable total on top of subTotal.
  double get optionsCharge => isQuotePayment ? 0 : parcelOrder.value.optionsAmount;
  double get pickupCharge => isQuotePayment ? 0 : parcelOrder.value.pickupChargeAmount;
  double get deliveryCharge => isQuotePayment ? 0 : parcelOrder.value.deliveryChargeAmount;

  // ---- Point 54: "Notify the receiver by SMS" (BUG-REPORT-01-APP.md §4) ----

  /// The sender ticked the opt-in.
  final RxBool notifyReceiverBySms = false.obs;

  /// `regions/{smsFeeRegionId}.parcelSmsFee` of the sender's region (50 when
  /// unset, 0 = free), read at checkout.
  final RxDouble parcelSmsFee = ParcelReceiverSms.defaultParcelSmsFee.obs;

  /// The gateway is switched on (`settings/SMSGateway.isEnabled`): nothing is
  /// offered - or charged - for a message that could never be sent.
  final RxBool receiverSmsAvailable = false.obs;

  /// The option is shown whenever the sender pays now: a new order, or a
  /// quote the admin priced being paid (a quote REQUEST pays nothing yet, so
  /// it is offered when that quote is paid). It also needs the gateway on and
  /// the receiver's number with its country code (the flat fields booking
  /// writes; a quote created before they existed has none and is not
  /// offered). The wording is the admin's, never the app's.
  bool get canOfferReceiverSms =>
      receiverSmsAvailable.value &&
      !isQuoteRequest &&
      (parcelOrder.value.receiverPhone ?? '').trim().isNotEmpty &&
      (parcelOrder.value.receiverCountryCode ?? '').trim().isNotEmpty;

  /// The fee added to the total right now (0 when the box is not ticked).
  double get smsCharge => canOfferReceiverSms && notifyReceiverBySms.value ? parcelSmsFee.value : 0;

  void setNotifyReceiverBySms(bool value) {
    notifyReceiverBySms.value = value;
    calculatePrice();
  }

  Future<void> _loadReceiverSmsOffer() async {
    try {
      final offer = await ParcelReceiverSms.offer(regionId: smsFeeRegionId);
      receiverSmsAvailable.value = offer.enabled;
      parcelSmsFee.value = offer.fee;
    } catch (e) {
      receiverSmsAvailable.value = false;
    }
    calculatePrice();
  }
  final RxList<XFile> images = <XFile>[].obs;
  final RxString paymentBy = "Receiver".obs;

  RxString selectedPaymentMethod = ''.obs;
  RxBool isOrderPlaced = false.obs;

  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;
  RxDouble subTotal = 0.0.obs;
  RxDouble discount = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;

  Rx<TextEditingController> couponController = TextEditingController().obs;
  Rx<UserModel> userModel = UserModel().obs;

  @override
  void onInit() {
    super.onInit();
    getArgument();
  }

  Rx<CouponModel> selectedCouponModel = CouponModel().obs;

  Future<void> getArgument() async {
    final dynamic args = Get.arguments;
    if (args != null) {
      parcelOrder.value = args['parcelOrder'];
      images.value = List<XFile>.from(args['images'] ?? []);
      // Paying a quote the admin priced: the manual price wins.
      if (parcelOrder.value.quoteReadyToPay) {
        parcelOrder.value.subTotal = parcelOrder.value.manualPrice.toString();
        parcelOrder.value.parcelScopeTax = null;
      }
      // Other city / country: the sender pays, in the origin currency.
      if (senderMustPay) paymentBy.value = "Sender";
      calculatePrice();
    }

    userModel.value = Constant.userModel!;
    await _loadReceiverSmsOffer();
    await fetchCoupons();
    await getPaymentSettings(regionId: parcelRegionId);
    isLoading.value = false;
    update();
  }

  /// The order taxes charged: the section's, only while the global setting
  /// applies taxes per order ([OrderTaxCharge]).
  List<TaxModel> get orderTaxes => OrderTaxCharge.current();

  /// The bill as the website lists it ([ParcelBill]), from [calculatePrice]'s amounts.
  List<ParcelBillLine> get billLines {
    final double fee = platformFee;
    return ParcelBill.lines(
      subTotal: subTotal.value,
      trafficCharge: TrafficBillSplit.of(subTotal.value, parcelOrder.value.trafficChargeAmount, decimals: parcelCurrency?.decimal ?? 2).charge,
      discount: discount.value,
      platformFee: fee,
      options: optionsCharge,
      scopeTax: scopeTax,
      receiverSms: smsCharge > 0,
      smsCharge: smsCharge,
      orderTaxed: orderTaxes.isNotEmpty,
      orderTax: orderTaxAmount.value,
      platformTaxes: [
        if (fee > 0)
          for (final TaxModel tax in Constant.platformTaxList ?? const <TaxModel>[])
            if (tax.enable == true) (tax.title ?? '', Constant.calculateTax(amount: fee.toString(), taxModel: tax)),
      ],
      total: totalAmount.value,
    );
  }

  void calculatePrice() {
    subTotal.value = 0;
    discount.value = 0;
    taxAmount.value = 0;
    orderTaxAmount.value = 0;
    platformTaxAmount.value = 0;

    subTotal.value = double.tryParse(parcelOrder.value.subTotal ?? '0') ?? 0.0;

    if (selectedCouponModel.value.id != null) {
      discount.value = Constant.calculateDiscount(amount: subTotal.value.toString(), offerModel: selectedCouponModel.value);
    }

    /// ---------------- ORDER TAX ----------------
    // Not on the commission added as an extra (commissionAsExtra): a quote
    // being paid has none (its breakdown is rewritten with commission 0).
    final double taxable = ParcelPricing.taxableAmount(
      subTotal: subTotal.value,
      discount: discount.value,
      commission: isQuotePayment ? 0 : parcelOrder.value.extraCommission,
    );
    for (final taxElement in orderTaxes) {
      orderTaxAmount.value += Constant.calculateTax(amount: taxable.toString(), taxModel: taxElement);
    }

    /// ---------------- PLATFORM TAX ----------------
    // Only on a platform fee that is actually charged (enabled and > 0).
    final double fee = platformFee;
    if (fee > 0) {
      for (var taxElement in Constant.platformTaxList ?? []) {
        platformTaxAmount.value += Constant.calculateTax(amount: fee.toString(), taxModel: taxElement);
      }
    }

    taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;

    // total = subTotal (the base price) - coupon + platform fee + taxes
    //       + fixedTax + options (pickup + delivery charge) + receiver SMS:
    // app-spec-parcel-pricing step 7. The last three stay outside subTotal,
    // so VAT, coupons and the driver's credit never apply to them.
    totalAmount.value = (subTotal.value - discount.value) +
        fee +
        taxAmount.value +
        scopeTax +
        optionsCharge +
        smsCharge;
  }

  /// The templated `carrier_parcel_order` push to the company owner of a
  /// carrier parcel (live `users/{ownerId}.fcmToken`), on the driver app's
  /// job channel; a tap opens the owner's Orders list. Text only from the
  /// `dynamic_notification` template. Never throws.
  Future<void> _notifyCarrierOwner(ParcelOrderModel order) async {
    final String ownerId = (order.carrierOwnerId ?? '').trim();
    if (ownerId.isEmpty || (order.id ?? '').isEmpty) return;
    try {
      final UserModel? owner = await FireStoreUtils.getUserProfile(ownerId);
      final String tracking = (order.trackingNumber ?? '').trim().isNotEmpty ? order.trackingNumber!.trim() : (order.id ?? '');
      final String customerName = (order.author?.fullName() ?? '').trim().isNotEmpty ? order.author!.fullName().trim() : (order.sender?.name ?? '').trim();
      await SendNotification.sendFcmMessage(
        CarrierOwnerLink.orderTemplate,
        (owner?.fcmToken ?? '').trim(),
        {'type': CarrierOwnerLink.ownerPushType, 'orderId': order.id, 'trackingNumber': tracking},
        recipient: PushRecipient.driver,
        // Template carrier_parcel_order: {customerName}, {trackingNumber}.
        placeholders: {'customerName': customerName, 'trackingNumber': tracking},
      );
    } catch (e) {
      log("Carrier owner push failed: $e");
    }
  }

  RxList<CouponModel> couponList = <CouponModel>[].obs;

  Future<void> fetchCoupons() async {
    try {
      await FireStoreUtils.getParcelCoupon().then((value) {
        couponList.value = value;
      });
    } catch (e) {
      print("Error fetching coupons: $e");
    }
  }

  String formatDate(Timestamp timestamp) {
    final dateTime = timestamp.toDate();
    return DateFormat("dd MMM yyyy, hh:mm a").format(dateTime);
  }

  /// What every way to pay or place this parcel has in common
  /// ([BookingPayment]).
  String get _paymentScope => ParcelShippingService.payScope(parcelOrder.value.id);

  /// Bounds a read or an upload made before anything is sent: no answer is
  /// "offline", never "it may have gone through".
  Future<T> _before<T>(Future<T> Function() step, Duration limit) async {
    try {
      return await step().timeout(limit);
    } catch (e) {
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) throw const OfflineException();
      rethrow;
    }
  }

  /// The photos already uploaded: a retry does not send them again.
  final Map<String, String> _uploaded = {};

  Future<List<String>> _uploadPhotos() async {
    final List<String> paths = [for (final image in images) image.path];
    for (final String path in paths) {
      if (_uploaded.containsKey(path)) continue;
      await TransactionGuard.requireOnline();
      final BuildContext? context = Get.context;
      if (context == null || !context.mounted) throw StateError('no screen');
      _uploaded[path] = (await _before(() => FireStoreUtils.uploadChatImageToFireStorage(File(path), context), const Duration(seconds: 60))).url;
      // The upload closes the loader.
      ShowToastDialog.showLoader("Please wait...".tr);
    }
    return [for (final String path in paths) _uploaded[path]!];
  }

  /// What the order needs from the server before it is saved.
  Future<void> _lookUps() async {
    final ParcelOrderModel order = parcelOrder.value;
    order.trackingNumber ??= await _before(ParcelShippingService.newTrackingNumber, const Duration(seconds: 15));
    if (CarrierOwnerLink.isCarrierOrder(carrierId: order.carrierId, carrierOwnerId: order.carrierOwnerId)) {
      // The owner is the company account linked to the carrier
      // (users.carrierId), resolved on every path (new, scheduled, quote
      // request, quote payment).
      final String owner = await _before(() => ParcelShippingService.carrierOwnerId(order.carrierId, carrierDocOwnerId: order.carrierOwnerId), const Duration(seconds: 15));
      if (owner.isNotEmpty) order.carrierOwnerId = owner;
    }
  }

  /// What the gateway being paid pays for, worked out before it opened.
  _ParcelPlan? _prepared;

  /// Before a gateway opens: what needs the connection is done and the order is
  /// worked out, so that once it has taken the money it only has to be saved.
  Future<void> prepareForGateway() async {
    _prepared = null;
    AttemptIds.of(_paymentScope, Constant.getUuid);
    final String? statusBefore = parcelOrder.value.status;
    final List<String> photos = await _uploadPhotos();
    await _lookUps();
    try {
      _prepared = _plan(photos, quotePayment: isQuotePayment, quoteRequest: false);
    } finally {
      // Not an order yet.
      parcelOrder.value.status = statusBefore;
    }
  }

  /// The order as it is saved now: the model filled in, its first tracking
  /// events, and what saving it writes.
  _ParcelPlan _plan(List<String> parcelImages, {required bool quotePayment, required bool quoteRequest}) {
    if (parcelImages.isNotEmpty || !quotePayment) parcelOrder.value.parcelImages = parcelImages;
    parcelOrder.value.discount = discount.value.toString();
    // The platform fee and its taxes as charged (none when the fee is off).
    parcelOrder.value.platformFee = platformFee.toString();
    parcelOrder.value.platformTax = PlatformFeeCharge.current().taxes;
    // The order taxes as charged above, and the global setting they follow.
    parcelOrder.value.taxSetting = orderTaxes;
    parcelOrder.value.taxScope = Constant.taxScope;
    parcelOrder.value.discountType = selectedCouponModel.value.discountType.toString();
    parcelOrder.value.discountLabel = selectedCouponModel.value.code.toString();
    // Commission already added to the price (commissionAsExtra): record that
    // exact amount as a fixed commission, so the driver is debited it once
    // and it is not charged again as a % of the larger subTotal.
    final double extraCommission = quotePayment ? 0 : parcelOrder.value.extraCommission;
    if (extraCommission > 0) {
      parcelOrder.value.adminCommission = extraCommission.toString();
      parcelOrder.value.adminCommissionType = 'Fixed';
    } else {
      parcelOrder.value.adminCommission = Constant.sectionConstantModel?.adminCommision?.amount?.toString();
      parcelOrder.value.adminCommissionType = Constant.sectionConstantModel?.adminCommision?.commissionType;
    }
    parcelOrder.value.status = quoteRequest ? ParcelShipping.quoteRequestedStatus : Constant.orderPlaced;
    final bool isCarrierOrder = CarrierOwnerLink.isCarrierOrder(carrierId: parcelOrder.value.carrierId, carrierOwnerId: parcelOrder.value.carrierOwnerId);
    if (isCarrierOrder) {
      // A carrier parcel goes to its company owner ([_lookUps]), who assigns
      // one of the company's drivers: no driver, never sent to the dispatch
      // (.claude/COMPANY-CARRIER-LINK.md section 5).
      parcelOrder.value.sendToDriver = false;
      parcelOrder.value.driverId = null;
      parcelOrder.value.driver = null;
    } else if (quotePayment) {
      parcelOrder.value.sendToDriver = parcelOrder.value.isSchedule != true;
    }
    parcelOrder.value.createdAt ??= Timestamp.now();
    parcelOrder.value.author = userModel.value;
    parcelOrder.value.authorID = FireStoreUtils.getCurrentUid();
    if (senderMustPay || quotePayment) paymentBy.value = "Sender";
    parcelOrder.value.paymentMethod = quoteRequest ? '' : (paymentBy.value == "Receiver" ? "cod" : selectedPaymentMethod.value);
    parcelOrder.value.paymentCollectByReceiver = paymentBy.value == "Receiver";
    parcelOrder.value.senderZoneId = Constant.getZoneId(parcelOrder.value.senderLatLong!.latitude ?? 0.0, parcelOrder.value.senderLatLong!.longitude ?? 0.0);
    parcelOrder.value.regionId ??= parcelRegionId;
    parcelOrder.value.receiverZoneId = Constant.getZoneId(parcelOrder.value.receiverLatLong!.latitude ?? 0.0, parcelOrder.value.receiverLatLong!.longitude ?? 0.0);
    // Point 54: written on every new order and on a quote payment,
    // `smsCharge` 0 when not ticked (a quote request: false / 0 until it is
    // priced and paid). The SMS itself is sent by the server-side trigger.
    final bool sms = canOfferReceiverSms && notifyReceiverBySms.value;
    parcelOrder.value.sendReceiverSms = sms;
    parcelOrder.value.smsCharge = sms ? parcelSmsFee.value : 0;

    // ---- Shipping contract: codes, price breakdown, first tracking events.
    final ParcelOrderModel order = parcelOrder.value;
    final bool isNew = !quotePayment;
    order.qrValue ??= ParcelShippingService.qrValueFor(order.id!);
    order.pickupCode ??= ParcelShippingService.newPickupCode();
    order.shipmentType ??= ParcelShipping.parcel;
    order.scope ??= ParcelScope.city;
    order.pickupMethod ??= ParcelShipping.home;
    order.deliveryMethod ??= ParcelShipping.home;
    if (quotePayment) {
      order.priceBreakdown = {
        'carrierPrice': (order.manualPrice ?? 0).toDouble(),
        'extraKgCharge': 0,
        'fixedTax': 0,
        'commission': 0,
        'options': 0,
        'pickupCharge': 0,
        'deliveryCharge': 0,
        'total': totalAmount.value,
        // Point 54: the receiver-SMS fee inside `total`.
        'smsCharge': smsCharge,
        'currency': parcelCurrency?.code ?? '',
        'source': ParcelPriceSource.manual,
      };
    } else if (!quoteRequest) {
      order.priceBreakdown ??= ParcelQuote(carrierPrice: subTotal.value, fixedTax: scopeTax, source: ParcelPriceSource.defaultSetting).breakdown(currency: parcelCurrency?.code ?? '');
      // total = what the customer pays (after coupon, platform fee and taxes).
      order.priceBreakdown!['total'] = totalAmount.value;
      // Point 54: the receiver-SMS fee inside `total`, so readers can account for it.
      order.priceBreakdown!['smsCharge'] = smsCharge;
      order.priceBreakdown!['currency'] = parcelCurrency?.code ?? '';
    }
    final bool paidNow = !quoteRequest && paymentBy.value != "Receiver" && selectedPaymentMethod.value != PaymentGateway.cod.name;
    final List<ParcelTrackingEvent> events = [
      if (isNew) ParcelShippingService.event(ParcelShipping.created, note: quoteRequest ? 'Quote requested' : null),
      if (!quoteRequest && order.pickupMethod == ParcelShipping.pickupPoint)
        ParcelShippingService.event(ParcelShipping.waitingDropOff, pickupPointId: order.originPickupPointId, note: paidNow ? 'Paid' : null)
      else if (paidNow)
        ParcelShippingService.event(ParcelShipping.paid),
    ];
    return _ParcelPlan(status: order.status, isNew: isNew, isCarrierOrder: isCarrierOrder, events: events, toSave: ParcelShippingService.toSave(order, events, isNew: isNew));
  }

  Future<void> placeOrder() async {
    // Captured once: `status` changes below and quoteReadyToPay reads it.
    final bool quotePayment = isQuotePayment;
    final bool quoteRequest = isQuoteRequest;
    final String? statusBefore = parcelOrder.value.status;
    // One order at a time.
    if (isOrderPlaced.value) return;
    if (!quoteRequest && !cashAllowed && (paymentBy.value == "Receiver" || selectedPaymentMethod.value == PaymentGateway.cod.name)) {
      ShowToastDialog.showToast("Cash is not available for pickup-point parcels. Please choose another payment method.".tr);
      return;
    }
    // A gateway already took the money: what cannot be reached is left out.
    final bool gatewayPaid =
        !quoteRequest && paymentBy.value != "Receiver" && selectedPaymentMethod.value != PaymentGateway.cod.name && selectedPaymentMethod.value != PaymentGateway.wallet.name;
    if (!gatewayPaid && BookingPayment.blocked(_paymentScope)) return;
    isOrderPlaced.value = true;
    bool saved = false;
    final int mark = TransactionGuard.mark();
    ShowToastDialog.showLoader("Please wait...".tr);

    try {
      // The same attempt, whatever its method, until its result is known.
      final String attemptId = AttemptIds.of(_paymentScope, Constant.getUuid);
      List<String> parcelImages = [];
      if (gatewayPaid) {
        parcelImages = [for (final image in images) ?_uploaded[image.path]];
        if (_prepared == null) await TransactionGuard.after(_lookUps);
      } else {
        // Nothing is sent, the photos neither, offline.
        await TransactionGuard.requireOnline();
        parcelImages = await _uploadPhotos();
        await _lookUps();
      }

      final _ParcelPlan plan = gatewayPaid ? (_prepared ?? _plan(parcelImages, quotePayment: quotePayment, quoteRequest: false)) : _plan(parcelImages, quotePayment: quotePayment, quoteRequest: quoteRequest);
      _prepared = null;
      final ParcelOrderModel order = parcelOrder.value;
      order.status = plan.status;
      final bool isNew = plan.isNew;
      final bool isCarrierOrder = plan.isCarrierOrder;
      final List<ParcelTrackingEvent> events = plan.events;

      // After the order is saved (and, paid by wallet, paid), whenever that is
      // known: the company owner of a carrier parcel, the booking email and the
      // customer's region. Never before the money and the order are in.
      Future<void> afterSaved() async {
        // A carrier parcel that is now an order (not a quote request): its
        // company owner is told to assign a driver.
        if (isCarrierOrder && !quoteRequest) unawaited(_notifyCarrierOwner(order));
        if (isNew) unawaited(TransactionGuard.after(() => FireStoreUtils.sendParcelBookEmail(orderModel: order)));
        unawaited(TransactionGuard.after(() => FireStoreUtils.addCustomerRegion(order.regionId)));
      }

      // Known only later: it is not paid (or placed) again from this page.
      Future<void> savedLate() async {
        isOrderPlaced.value = true;
        await afterSaved();
        if (!isClosed) Get.offAll(() => OrderSuccessfullyPlaced(), arguments: {'parcelOrder': order});
      }

      if (!quoteRequest && paymentBy.value != "Receiver" && selectedPaymentMethod.value == PaymentGateway.wallet.name) {
        // Wallet: the debit, its wallet row and the order (with its "Paid"
        // event) in ONE transaction (WalletCheckout) - the money is never
        // taken without the saved order, and nothing (dispatch, owner push,
        // email) starts before both are in.
        WalletTransactionModel transactionModel = WalletTransactionModel(
          id: attemptId,
          amount: double.parse(totalAmount.value.toString()),
          date: Timestamp.now(),
          paymentMethod: PaymentGateway.wallet.name,
          transactionUser: "customer",
          userId: FireStoreUtils.getCurrentUid(),
          isTopup: false,
          orderId: order.id,
          regionId: order.regionId,
          note: "Parcel Amount debited",
          paymentStatus: "success",
          serviceType: Constant.parcelServiceType,
        );
        final PaidOnce once = PaidOnce();
        final List<WalletOrderWrite> writes = [...plan.toSave.writes];
        // A quote that is an order already was paid already.
        if (quotePayment) writes[0] = once.refuse(writes[0], paid: (stored) => stored['status'] != ParcelShipping.quoteRequestedStatus);
        final WalletPayOutcome outcome = await WalletCheckout.pay(
          commit: () => FireStoreUtils.payFromWallet(
            amount: totalAmount.value,
            userId: FireStoreUtils.getCurrentUid(),
            walletTransaction: transactionModel,
            orderWrites: writes,
            scope: _paymentScope,
            label: 'Order',
            checks: totalAmount.value > 0 ? const [] : [plan.toSave.check],
            onLate: () async {
              ParcelShippingService.applySaved(order, events, isNew: isNew);
              await savedLate();
            },
          ),
        );
        if (once.alreadyPaid || outcome != WalletPayOutcome.paid) {
          // Nothing was written: the screen stays as it was for a retry.
          order.status = statusBefore;
          ShowToastDialog.closeLoader();
          if (once.alreadyPaid) {
            TransactionGuard.show(AlreadyDoneException(_paymentScope));
          } else {
            WalletCheckout.showFailure(outcome);
          }
          return;
        }
        ParcelShippingService.applySaved(order, events, isNew: isNew);
      } else if (gatewayPaid) {
        saved = true;
        try {
          await ParcelShippingService.saveGatewayPaid(
            plan.toSave,
            isNew: isNew,
            onLate: () async {
              ParcelShippingService.applySaved(order, events, isNew: isNew);
              await afterSaved();
            },
          );
          ParcelShippingService.applySaved(order, events, isNew: isNew);
        } catch (e) {
          // The gateway has the money: the app saves the order by itself, and
          // this checkout is over.
          ShowToastDialog.closeLoader();
          if (!TransactionGuard.leftSince(mark)) Get.offAll(const ParcelDashboardScreen());
          TransactionGuard.show(e);
          return;
        }
      } else {
        await ParcelShippingService.save(order, events, isNew: isNew, onLate: savedLate);
      }

      saved = true;
      await afterSaved();
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(quoteRequest ? "Quote requested".tr : "Order placed successfully".tr);
      if (!TransactionGuard.leftSince(mark)) Get.offAll(() => OrderSuccessfullyPlaced(), arguments: {'parcelOrder': order});
    } catch (e) {
      log('parcel not saved: $e');
      // The gateway has the money: never pay again from this page.
      if (gatewayPaid) saved = true;
      if (!saved) parcelOrder.value.status = statusBefore;
      if (gatewayPaid && e is! TransactionBusyException) {
        BookingPayment.tell(const UnconfirmedException(paid: true));
      } else {
        BookingPayment.tell(e);
      }
    } finally {
      if (!saved) isOrderPlaced.value = false;
    }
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

  /// Re-filters the payment methods for [regionId] (the sender's region) when it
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
      final HostedGateway? firstHosted = HostedGateways.all.firstWhereOrNull((g) => hostedSettings[g.method]?.enable == true && GatewayCharge.canChargeIn(g.method, regionId));

      if (walletSettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.wallet.name;
      } else if (cashOnDeliverySettingModel.value.isEnabled == true && cashAllowed) {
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
      } else if (firstHosted != null) {
        selectedPaymentMethod.value = firstHosted.method;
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
    });
  }

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the parcel's (GatewayCharge).
  String? get chargeCurrency => parcelCurrency?.code;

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
  Future<void> paypalPaymentSheet(String amount, BuildContext context) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.paypal.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      ShowToastDialog.closeLoader();
      if (!context.mounted) return;
      // The amount as PayPal takes it in the charge's currency (e.g. 10.00).
      final String formattedAmount = charge.amount;

      MaintenanceMode.holdBriefly();
      Navigator.of(context).push(
        MaterialPageRoute(
          builder:
              (BuildContext context) => UsePaypal(
                sandboxMode: payPalModel.value.isLive == true ? false : true,
                clientId: payPalModel.value.paypalClient ?? '',
                secretKey: payPalModel.value.paypalSecret ?? '',
                returnURL: "com.app.spideli.customer.services://paypalpay",
                cancelURL: "com.app.spideli.customer.services://paypalcancel",

                transactions: [
                  {
                    "amount": {
                      "total": formattedAmount,
                      "currency": charge.currency,
                      "details": {"subtotal": formattedAmount},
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
                  debugPrint("❌ PayPal Payment Error: $error");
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

  // void paypalPaymentSheet(String amount, context) {
  //   Navigator.of(context).push(
  //     MaterialPageRoute(
  //       builder:
  //           (BuildContext context) => UsePaypal(
  //             sandboxMode: payPalModel.value.isLive == true ? false : true,
  //             clientId: payPalModel.value.paypalClient ?? '',
  //             secretKey: payPalModel.value.paypalSecret ?? '',
  //             returnURL: "https://success.spideli.com/return",
  //             cancelURL: "https://cancel.spideli.com/cancel",
  //             // returnURL: "com.app.spideli.customer.services://paypalpay",
  //             // cancelURL: "com.app.spideli.customer.services://paypalpay",
  //             transactions: [
  //               {
  //                 "amount": {
  //                   "total": amount,
  //                   "currency": "USD",
  //                   "details": {"subtotal": amount},
  //                 },
  //               },
  //             ],
  //             note: "Contact us for any questions on your order.",
  //             onSuccess: (Map params) async {
  //               placeOrder();
  //               ShowToastDialog.showToast("Payment Successful!!".tr);
  //             },
  //             onError: (error) {
  //               Get.back();
  //               ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
  //             },
  //             onCancel: (params) {
  //               Get.back();
  //               ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
  //             },
  //           ),
  //     ),
  //   );
  // }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payStack.name, totalAmount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      // In the gateway's smallest unit (kobo / cents) of the charge's currency.
      final int amountInCents = charge.units;

      ShowToastDialog.showLoader("Please wait".tr);
      await PayStackURLGen.payStackURLGen(
        amount: amountInCents.toString(), //integer string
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

  ///flutter wave Payment Method
  Future<void> flutterWaveInitiatePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.flutterWave.name, amount);
    if (charge == null) return;
    await BookingPayment.openGateway(_paymentScope, () async {
      setRef(); // make sure you generate reference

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
        Get.to(MercadoPagoScreen(initialURl: data['data']['link']))!.then((value) async {
          final bool? isVerified = await verifyFlutterWavePayment(_ref!);

          if (isVerified == null) {
            // No answer: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (isVerified) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            placeOrder();
          } else {
            ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
            Get.back();
          }
        });
      } else {
        ShowToastDialog.closeLoader();
        debugPrint('Payment initialization failed: ${response.body}');
      }
    }, prepare: prepareForGateway);
  }

  /// Null when there is no answer.
  Future<bool?> verifyFlutterWavePayment(String txRef) async {
    try {
      final url = Uri.parse("https://api.flutterwave.com/v3/transactions/verify_by_reference?tx_ref=$txRef");
      final headers = {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'};

      final response = await http.get(url, headers: headers).timeout(TransactionGuard.gatewayLimit);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == 'success' && data['data']['status'] == 'successful') {
          return true; // ✅ Payment confirmed
        }
      }
      return false; // ❌ Payment not verified
    } catch (e) {
      debugPrint("Error verifying payment: $e");
      return null;
    }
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

  Future<GetPaymentTxtTokenModel> initiatePayment({required double amount, required String orderId}) async {
    String initiateURL = "${Constant.globalUrl}payments/initiatepaytmpayment";

    String callback =
        (paytmModel.value.isSandboxEnabled ?? false) ? "https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId" : "https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";

    print("INITIATE PAYMENT CALL:");
    print("MID: ${paytmModel.value.paytmMID}");
    print("OrderId: $orderId");
    print("Amount: $amount");
    print("Env: ${(paytmModel.value.isSandboxEnabled ?? false) ? "STAGING" : "LIVE"}");

    final response = await http.post(
      Uri.parse(initiateURL),
      body: {
        "mid": paytmModel.value.paytmMID ?? "",
        "order_id": orderId,
        "key_secret": paytmModel.value.pAYTMMERCHANTKEY ?? "",
        "amount": amount.toStringAsFixed(0), // Paytm requires integer
        "currency": "INR",
        "callback_url": callback,
        "custId": FireStoreUtils.getCurrentUid(),
        "issandbox": (paytmModel.value.isSandboxEnabled ?? false) ? "1" : "0",
      },
    ).timeout(TransactionGuard.gatewayLimit);

    final data = jsonDecode(response.body);
    if (data["body"]["txnToken"] == null || data["body"]["txnToken"].toString().isEmpty) {
      Get.back();
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
    }

    return GetPaymentTxtTokenModel.fromJson(data);
  }

  // Future<GetPaymentTxtTokenModel> initiatePayment({required double amount, required orderId}) async {
  //   String initiateURL = "${Constant.globalUrl}payments/initiatepaytmpayment";
  //   String callback = "";
  //   if (paytmModel.value.isSandboxEnabled == true) {
  //     callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
  //   } else {
  //     callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
  //   }
  //   final response = await http.post(
  //     Uri.parse(initiateURL),
  //     headers: {},
  //     body: {
  //       "mid": paytmModel.value.paytmMID,
  //       "order_id": orderId,
  //       "key_secret": paytmModel.value.pAYTMMERCHANTKEY,
  //       "amount": amount.toString(),
  //       "currency": "INR",
  //       "callback_url": callback,
  //       "custId": FireStoreUtils.getCurrentUid(),
  //       "issandbox": paytmModel.value.isSandboxEnabled == true ? "1" : "2",
  //     },
  //   );
  //   log(response.body);
  //   final data = jsonDecode(response.body);
  //   if (data["body"]["txnToken"] == null || data["body"]["txnToken"].toString().isEmpty) {
  //     Get.back();
  //     ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
  //   }
  //   return GetPaymentTxtTokenModel.fromJson(data);
  // }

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

  // 🟠 ORANGE MONEY PAYMENT INTEGRATION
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
      debugPrint('🟩 Starting OrangePay Payment...');
      debugPrint('💰 Amount: $amount | 🆔 Order ID: $id');

      ShowToastDialog.showLoader("Initializing payment...".tr);

      var paymentURL = await fetchToken(context: context, orderId: id, amount: charge.amount, currency: charge.currency);

      ShowToastDialog.closeLoader();

      if (paymentURL.toString().isNotEmpty) {
        Get.to(() => OrangeMoneyScreen(initialURl: paymentURL, accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken))?.then((value) async {
          if (value == null) {
            // Not known: it may be paid.
            TransactionGuard.show(const UnconfirmedException());
          } else if (value == true) {
            ShowToastDialog.showToast("Payment Successful!!".tr);
            debugPrint('🎉 Payment Successful for Order ID: $orderId');

            if (Get.isBottomSheetOpen ?? false) Get.back();
            await placeOrder();
          } else {
            ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
            debugPrint('⚠️ Payment flow closed without success.');

            if (Get.isBottomSheetOpen ?? false) Get.back();
          }
        });
      } else {
        ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
        if (Get.isBottomSheetOpen ?? false) Get.back();
      }
    }, prepare: prepareForGateway);
  }

  Future fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
    const String apiUrl = 'https://api.orange.com/oauth/v3/token';
    final Map<String, String> requestBody = {'grant_type': 'client_credentials'};

    debugPrint('🔐 Fetching access token from Orange API...');
    debugPrint('📡 POST $apiUrl');

    final response = await http.post(
      Uri.parse(apiUrl),
      headers: {'Authorization': "Basic ${orangeMoneyModel.value.auth!}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
      body: requestBody,
    ).timeout(TransactionGuard.gatewayLimit);

    debugPrint('🔍 Response Code: ${response.statusCode}');

    if (response.statusCode == 200) {
      final Map<String, dynamic> responseData = jsonDecode(response.body);
      accessToken = responseData['access_token'];

      return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
    } else {
      debugPrint('❌ Failed to fetch access token.');
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  Future webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
    orderId = orderIdData;
    amount = amountData;

    String apiUrl = orangeMoneyModel.value.isSandbox == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';

    // ✅ Ensure amount formatted correctly
    String formattedAmount = double.parse(amountData).toStringAsFixed(2);

    Map<String, String> requestBody = {
      "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
      "currency": orangeMoneyModel.value.isSandbox == true ? "OUV" : currency,
      "order_id": orderId,
      "amount": formattedAmount,
      "reference": 'Y-Note Test',
      "lang": "en",
      "return_url": orangeMoneyModel.value.returnUrl!.toString(),
      "cancel_url": orangeMoneyModel.value.cancelUrl!.toString(),
      "notif_url": orangeMoneyModel.value.notifyUrl ?? '',
    };

    debugPrint('💳 Creating Web Payment...');
    debugPrint('📡 POST $apiUrl');

    final response = await http.post(
      Uri.parse(apiUrl),
      headers: {'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: json.encode(requestBody),
    ).timeout(TransactionGuard.gatewayLimit);

    debugPrint('🔍 Response Code: ${response.statusCode}');

    if (response.statusCode == 201) {
      final Map<String, dynamic> responseData = jsonDecode(response.body);
      if (responseData['message'] == 'OK') {
        payToken = responseData['pay_token'];
        return responseData['payment_url'];
      } else {
        debugPrint('⚠️ Unexpected message: ${responseData['message']}');
        return '';
      }
    } else {
      debugPrint('❌ Payment request failed.');
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  static void reset() {
    accessToken = '';
    payToken = '';
    orderId = '';
    amount = '';
    debugPrint('🌀 OrangePay reset completed.');
  }

  //XenditPayment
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

  /// MyCoolPay, MyPVIT, Sebpay: opened and confirmed by the server (the app
  /// holds no key). Every outcome but paid is already told to the customer.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    if (!await BookingPayment.ready(_paymentScope, prepare: prepareForGateway)) return;
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: parcelRegionId,
      purpose: 'parcel',
      // A quote the admin priced: the order exists already.
      refId: isQuotePayment ? parcelOrder.value.id : null,
      name: userModel.value.fullName(),
      phone: userModel.value.phoneNumber,
      email: userModel.value.email,
    );
    if (outcome.paid) await placeOrder();
  }
}

/// A parcel worked out to be saved ([ParcelOrderConfirmationController._plan]).
class _ParcelPlan {
  const _ParcelPlan({required this.status, required this.isNew, required this.isCarrierOrder, required this.events, required this.toSave});

  final String? status;
  final bool isNew;
  final bool isCarrierOrder;
  final List<ParcelTrackingEvent> events;
  final ParcelToSave toSave;
}
