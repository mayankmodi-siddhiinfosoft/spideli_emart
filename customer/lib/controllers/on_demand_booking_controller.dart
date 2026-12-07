import 'package:customer/utils/platform_fee_charge.dart';
import 'package:customer/utils/product_service_commission.dart';
import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/utils/booking_attempt.dart';
import 'package:customer/utils/booking_payment.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../models/onprovider_order_model.dart';
import '../models/provider_serivce_model.dart';
import '../screen_ui/on_demand_service/on_demand_dashboard_screen.dart';
import '../screen_ui/on_demand_service/on_demand_payment_screen.dart';
import '../service/fire_store_utils.dart';
import '../service/on_demand_notifier.dart';
import '../themes/show_toast_dialog.dart';
import 'on_demand_dashboard_controller.dart';

class OnDemandBookingController extends GetxController {
  Rxn<ProviderServiceModel> provider = Rxn<ProviderServiceModel>();
  RxString categoryTitle = ''.obs;

  RxInt quantity = 1.obs;
  Rx<TextEditingController> descriptionController = TextEditingController().obs;
  Rx<TextEditingController> dateTimeController = TextEditingController().obs;
  Rx<TextEditingController> couponTextController = TextEditingController().obs;

  Rx<DateTime> selectedDateTime = DateTime.now().obs;
  RxString dateTimeText = "".obs;

  RxList<CouponModel> couponList = <CouponModel>[].obs;

  RxDouble subTotal = 0.0.obs;
  RxDouble price = 0.0.obs;
  RxDouble discountAmount = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;

  /// The platform fee in [totalAmount] (0 when not charged).
  RxDouble platformFee = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;

  RxString discountType = "".obs;
  RxString discountLabel = "".obs;
  RxString offerCode = "".obs;

  Rx<ShippingAddress> selectedAddress = ShippingAddress().obs;

  @override
  void onInit() {
    super.onInit();
    final Map<String, dynamic>? args = Get.arguments;
    if (args != null) {
      provider.value = args['providerModel'];
      categoryTitle.value = args['categoryTitle'] ?? '';
    }
    selectedAddress.value = Constant.selectedLocation;
    fetchCoupons();
    calculatePrice();
  }

  void fetchCoupons() {
    if (provider.value?.author != null && provider.value!.author!.isNotEmpty) {
      FireStoreUtils.getProviderCoupon(provider.value!.author!).then((activeCoupons) => couponList.assignAll(activeCoupons));
      FireStoreUtils.getProviderCouponAfterExpire(provider.value!.author!).then((expiredCoupons) => couponList.addAll(expiredCoupons));
    }
  }

  void incrementQuantity() {
    quantity.value++;
    calculatePrice();
  }

  void decrementQuantity() {
    if (quantity.value > 1) {
      quantity.value--;
      calculatePrice();
    }
  }

  /// A quantity typed straight into the stepper (#21). The stepper has already
  /// clamped it; one service is still the floor here.
  void setQuantity(int value) {
    quantity.value = value < 1 ? 1 : value;
    calculatePrice();
  }

  void setDateTime(DateTime dateTime) {
    selectedDateTime.value = dateTime;
    dateTimeText.value = DateFormat('dd-MM-yyyy HH:mm').format(dateTime);
    dateTimeController.value.text = dateTimeText.value;
  }

  void applyCoupon(CouponModel coupon) {
    double discount = 0.0;
    if (coupon.discountType == "Percentage" || coupon.discountType == "Percent") {
      discount = price.value * (double.tryParse(coupon.discount.toString()) ?? 0) / 100;
    } else {
      discount = double.tryParse(coupon.discount.toString()) ?? 0;
    }

    if (subTotal.value > discount) {
      discountType.value = coupon.discountType ?? '';
      discountLabel.value = coupon.discount.toString();
      offerCode.value = coupon.code ?? '';
      calculatePrice();
    } else {
      Get.snackbar("Error", "Coupon cannot be applied");
    }
  }

  String getDate(String date) {
    try {
      DateTime dt = DateTime.parse(date);
      return "${dt.day}-${dt.month}-${dt.year}";
    } catch (e) {
      return date;
    }
  }

  void calculatePrice() {
    orderTaxAmount.value = 0.0;
    platformTaxAmount.value = 0.0;
    taxAmount.value = 0.0;
    subTotal.value = 0.0;
    totalAmount.value = 0.0;
    double basePrice =
        (provider.value?.disPrice == "" || provider.value?.disPrice == "0")
            ? double.tryParse(provider.value?.price.toString() ?? "0") ?? 0
            : double.tryParse(provider.value?.disPrice.toString() ?? "0") ?? 0;

    price.value = basePrice * quantity.value;

    // discount
    if (discountType.value == "Percentage" || discountType.value == "Percent") {
      discountAmount.value = price.value * (double.tryParse(discountLabel.value) ?? 0) / 100;
    } else {
      discountAmount.value = double.tryParse(discountLabel.value.isEmpty ? '0' : discountLabel.value) ?? 0;
    }

    subTotal.value = price.value - discountAmount.value;

    for (var taxElement in Constant.orderProductTaxList ?? []) {
      orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value).toString(), taxModel: taxElement);
    }

    // Platform fee and its taxes only while the admin has it enabled.
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.current();
    platformFee.value = platformCharge.fee;
    platformTaxAmount.value = platformCharge.taxAmount();

    taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;

    totalAmount.value = (subTotal.value) + platformFee.value + taxAmount.value;
  }

  /// The rule of the Admin Product & Service Commission for this booking: paid
  /// by the provider out of their earnings, so nothing here changes what the
  /// customer pays or sees.
  Future<Map<String, dynamic>> _productServiceCommissionFields(UserModel? providerUser) async => ProductServiceCommission.orderFields(
    ProductServiceCommission.resolve(
      master: await FireStoreUtils.productServiceCommissionSwitch(),
      own: providerUser?.productServiceCommission,
      section: Constant.sectionConstantModel?.productServiceCommission,
    ),
  );

  /// True while a booking is being confirmed: a second tap does nothing.
  final RxBool confirming = false.obs;

  bool _booked = false;

  Future<void> confirmBooking(BuildContext context) async {
    if (confirming.value) return;
    confirming.value = true;
    try {
      await _confirmBooking();
    } finally {
      // Booked, the page is closing: not again from here.
      if (!_booked) confirming.value = false;
    }
  }

  Future<void> _confirmBooking() async {
    if (selectedAddress.value.getFullAddress().isEmpty) {
      ShowToastDialog.showToast("Please enter address".tr);
    } else if (dateTimeController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please select time slot.".tr);
    } else {
      // The service comes in through Get.arguments, so `provider.value!` was a
      // crash on Confirm whenever this screen was reached without one — the
      // same guard fetchCoupons() already applies to the author id.
      final String providerAuthorId = (provider.value?.author ?? '').trim();
      if (providerAuthorId.isEmpty) {
        ShowToastDialog.showToast("Something went wrong, please try again.".tr);
        return;
      }
      final UserModel? providerUser;
      final Map<String, dynamic> commissionFields;
      try {
        // Its provider may have closed the account since (spec F30).
        if (await FireStoreUtils.getProviderServiceById(provider.value?.id ?? '').timeout(const Duration(seconds: 15)) == null) {
          ShowToastDialog.showToast("This service is not available right now.".tr);
          return;
        }
        providerUser = await FireStoreUtils.getUserProfile(providerAuthorId).timeout(const Duration(seconds: 15));
        commissionFields = await _productServiceCommissionFields(providerUser).timeout(const Duration(seconds: 15));
      } catch (e) {
        ShowToastDialog.showToast("Something went wrong, please try again.".tr);
        return;
      }

      if (provider.value?.priceUnit == "Fixed") {
        OnProviderOrderModel onDemandOrderModel = OnProviderOrderModel(
          authorID: FireStoreUtils.getCurrentUid(),
          author: Constant.userModel!,
          quantity: double.parse(quantity.value.toString()),
          sectionId: Constant.sectionConstantModel!.id,
          address: selectedAddress.value,

          provider: provider.value,
          status: Constant.orderPlaced,
          scheduleDateTime: Timestamp.fromDate(selectedDateTime.value),
          notes: descriptionController.value.text,
          discount: discountAmount.toString(),
          discountType: discountType.toString(),
          discountLabel: discountLabel.toString(),
          adminCommission:
              Constant.sectionConstantModel?.adminCommision?.isEnabled == false ? '0' : "${providerUser?.adminCommissionModel?.amount ?? Constant.sectionConstantModel?.adminCommision?.amount ?? 0}",
          adminCommissionType:
              Constant.sectionConstantModel?.adminCommision?.isEnabled == false
                  ? 'fixed'
                  : providerUser?.adminCommissionModel?.commissionType ?? Constant.sectionConstantModel?.adminCommision?.commissionType,
          otp: Constant.getReferralCode(),
          couponCode: offerCode.toString(),
          taxModel: Constant.orderProductTaxList,
          // Recorded as charged: "0.0" / [] while the fee is disabled.
          platformFee: PlatformFeeCharge.current().feeField,
          platformTax: PlatformFeeCharge.current().taxes,
          productServiceCommissionFields: commissionFields,
        );
        print('totalAmount ::::::: ${double.tryParse(Constant.amountShow(amount: totalAmount.value.toString())) ?? 0.0}');
        print('totalAmount value ::::::: ${totalAmount.value}');

        Get.to(() => OnDemandPaymentScreen(), arguments: {'onDemandOrderModel': Rxn<OnProviderOrderModel>(onDemandOrderModel), 'totalAmount': totalAmount.value, 'isExtra': false});
      } else {
        ShowToastDialog.showLoader("Please wait...".tr);
        OnProviderOrderModel onDemandOrder = OnProviderOrderModel(
          otp: Constant.getReferralCode(),
          authorID: FireStoreUtils.getCurrentUid(),
          author: Constant.userModel!,
          sectionId: Constant.sectionConstantModel!.id,
          address: selectedAddress.value,
          status: Constant.orderPlaced,
          createdAt: Timestamp.now(),
          quantity: double.parse(quantity.value.toString()),
          provider: provider.value,
          extraPaymentStatus: true,
          scheduleDateTime: Timestamp.fromDate(selectedDateTime.value),
          notes: descriptionController.value.text,
          adminCommission:
              Constant.sectionConstantModel?.adminCommision?.isEnabled == false ? '0' : "${providerUser?.adminCommissionModel?.amount ?? Constant.sectionConstantModel?.adminCommision?.amount ?? 0}",
          adminCommissionType:
              Constant.sectionConstantModel?.adminCommision?.isEnabled == false
                  ? 'fixed'
                  : providerUser?.adminCommissionModel?.commissionType ?? Constant.sectionConstantModel?.adminCommision?.commissionType,
          paymentStatus: true,
          taxModel: Constant.orderProductTaxList,
          // Recorded as charged: "0.0" / [] while the fee is disabled.
          platformFee: PlatformFeeCharge.current().feeField,
          platformTax: PlatformFeeCharge.current().taxes,
          productServiceCommissionFields: commissionFields,
        );

        final int mark = TransactionGuard.mark();
        // Once the booking is saved, whenever that is known: event 1 (hourly
        // booking; a fixed-price one is booked after payment,
        // OnDemandPaymentController), the email and the customer's region. A
        // failed push or email never holds up the booking.
        Future<void> afterSaved() async {
          _booked = true;
          confirming.value = true;
          unawaited(OnDemandNotifier.bookingPlaced(onDemandOrder));
          unawaited(TransactionGuard.after(() => FireStoreUtils.sendOrderOnDemandServiceEmail(orderModel: onDemandOrder)));
          unawaited(TransactionGuard.after(() => FireStoreUtils.addCustomerRegion(onDemandOrder.regionId)));
        }

        try {
          final String scope = 'ondemand:new:${provider.value?.id ?? ''}';
          final bookings = FireStoreUtils.fireStore.collection(CollectionName.providerOrders);
          await TransactionGuard.requireOnline();
          // Another booking than one whose result is not known yet is not sent.
          onDemandOrder.id = await BookingAttempt.begin(scope, BookingAttempt.signService(onDemandOrder), () => bookings.doc().id);
          try {
            // provider_orders.regionId = the provider's region (spec 18.12).
            onDemandOrder.regionId ??= await RegionService.providerRegionId(onDemandOrder.provider).timeout(const Duration(seconds: 8));
          } on TimeoutException {
            log('provider region not read');
          }
          await FireStoreUtils.saveOnline(
            [WalletOrderWrite.create(bookings.doc(onDemandOrder.id), onDemandOrder.toJson())],
            scope: scope,
            id: onDemandOrder.id,
            label: 'Booking',
            onLate: () async {
              await afterSaved();
              if (!isClosed) _openBookings();
            },
          );
        } catch (e) {
          BookingPayment.tell(e);
          return;
        }
        await afterSaved();
        ShowToastDialog.closeLoader();
        ShowToastDialog.showToast("OnDemand Service successfully booked".tr);
        if (!TransactionGuard.leftSince(mark)) _openBookings();
      }
    }
  }

  void _openBookings() {
    Get.offAll(const OnDemandDashboardScreen());
    OnDemandDashboardController controller = Get.put(OnDemandDashboardController());
    controller.selectedIndex.value = 2;
  }
}
