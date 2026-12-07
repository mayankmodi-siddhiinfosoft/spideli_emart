import 'package:customer/utils/platform_fee_charge.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'dart:async';
import 'dart:developer';
import 'dart:math' as maths;

import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/rental_days.dart';
import 'package:customer/utils/rental_proposal_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../screen_ui/rental_service/rental_dashboard_screen.dart';
import 'cab_rental_dashboard_controllers.dart';

class RentalConformationController extends GetxController {
  RxBool isLoading = false.obs;

  Rx<RentalOrderModel> rentalOrderModel = RentalOrderModel().obs;
  Rx<TextEditingController> couponController = TextEditingController().obs;

  /// The customer's optional note for the car owner (client point 112), any
  /// booking; saved as `bookingNote` by [placeOrder] (RentalDays.cleanNote).
  final TextEditingController noteController = TextEditingController();

  @override
  void onInit() {
    getArguments();
    fetchCoupons();
    super.onInit();
  }

  @override
  void onClose() {
    noteController.dispose();
    super.onClose();
  }

  void getArguments() {
    final args = Get.arguments;
    if (args.containsKey('rentalOrderModel') && args['rentalOrderModel'] is RentalOrderModel) {
      rentalOrderModel.value = args['rentalOrderModel'] as RentalOrderModel;
      calculateAmount();
    } else {
      debugPrint('No rental order found in arguments or invalid format.');
    }
    isLoading.value = false;
  }

  RxDouble subTotal = 0.0.obs;
  RxDouble discount = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;

  /// The platform fee in [totalAmount] (0 when not charged).
  RxDouble platformFee = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;
  Rx<CouponModel> selectedCouponModel = CouponModel().obs;

  void calculateAmount() {
    subTotal.value = 0.0;
    discount.value = 0.0;
    taxAmount.value = 0.0;
    totalAmount.value = 0.0;
    orderTaxAmount.value = 0;
    platformTaxAmount.value = 0;

    subTotal.value = double.tryParse(rentalOrderModel.value.subTotal ?? '0') ?? 0.0;
    if (selectedCouponModel.value.id != null) {
      discount.value = Constant.calculateDiscount(amount: subTotal.value.toString(), offerModel: selectedCouponModel.value);
    }
    log("orderProductTaxList.value ::11:: ${Constant.orderProductTaxList?.length}");
    for (var taxElement in Constant.orderProductTaxList ?? []) {
      orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value - discount.value).toString(), taxModel: taxElement);
    }
    log("platformTaxAmount.value ::11:: ${Constant.platformTaxList?.length}");
    // Platform fee and its taxes only while the admin has it enabled.
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.current();
    platformFee.value = platformCharge.fee;
    platformTaxAmount.value = platformCharge.taxAmount();
    taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;
    totalAmount.value = subTotal.value - discount.value + platformFee.value + taxAmount.value;
  }

  RxList<CouponModel> couponList = <CouponModel>[].obs;

  Future<void> fetchCoupons() async {
    try {
      await FireStoreUtils.getRentalCoupon().then((value) {
        couponList.value = value;
      });
    } catch (e) {
      print("Error fetching coupons: $e");
    }
  }

  /// "Propose my price" (spec 4.9): books the car like [placeOrder] and adds a
  /// pending `priceProposal`. The listed price stays in `subTotal` (and is kept
  /// in `listedPrice`); it changes only when a proposal / counter is accepted.
  /// A coupon is not combined with a proposal (the discount would apply to a
  /// price that is still being negotiated).
  Future<void> proposePrice({required num amount, String? message}) async {
    if (selectedCouponModel.value.id != null) {
      selectedCouponModel.value = CouponModel();
      couponController.value.clear();
      calculateAmount();
      ShowToastDialog.showToast("Coupons can't be combined with a price proposal".tr);
    }
    await placeOrder(
      extraFields: {'priceProposal': RentalProposalService.initial(amount: amount, message: message), 'listedPrice': subTotal.value.toString()},
      successMessage: "Your price proposal was sent".tr,
    );
  }

  /// True while the booking is being saved: a second tap does nothing.
  final RxBool placingOrder = false.obs;

  Future<void> placeOrder({Map<String, dynamic>? extraFields, String? successMessage}) async {
    if (placingOrder.value) return;
    placingOrder.value = true;
    ShowToastDialog.showLoader("Placing booking...".tr);
    rentalOrderModel.value.discount = discount.value.toString();
    rentalOrderModel.value.couponCode = selectedCouponModel.value.code;
    rentalOrderModel.value.couponId = selectedCouponModel.value.id;
    // A booking by the day keeps the `subTotal` its package was scaled to
    // ("45000", APP-SPEC-112 §3.2; the same amount [subTotal] holds); one by
    // the hour is written as it always was.
    if (!rentalOrderModel.value.isDaily) rentalOrderModel.value.subTotal = subTotal.value.toString();
    // Any booking: trimmed, 500 UTF-16 code units at most, left out when empty.
    rentalOrderModel.value.bookingNote = RentalDays.cleanNote(noteController.text);
    rentalOrderModel.value.otpCode = (maths.Random().nextInt(9000) + 1000).toString();
    // Recorded as charged: "0.0" / [] while the admin has the fee disabled.
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.current();
    rentalOrderModel.value.platformFee = platformCharge.feeField;
    rentalOrderModel.value.platformTax = platformCharge.taxes;
    rentalOrderModel.value.taxSetting = Constant.orderProductTaxList;
    final RentalOrderModel booking = rentalOrderModel.value;
    final int mark = TransactionGuard.mark();
    // After the booking is saved, whenever that is known. The customer carries
    // `users.regionIds` (array) only - appended with every region they order
    // in, exactly as the ride flows do.
    Future<void> afterSaved() async {
      unawaited(TransactionGuard.after(() => FireStoreUtils.sendCarBookEmail(orderModel: booking)));
      unawaited(TransactionGuard.after(() => FireStoreUtils.addCustomerRegion(booking.regionId)));
    }

    // Creation write; `priceProposal` / `listedPrice` are not in toJson (the
    // Driver app answers the proposal), so they are added here. The id is made
    // once per checkout (the choice screen).
    try {
      final ref = FireStoreUtils.fireStore.collection(CollectionName.rentalOrders).doc(booking.id);
      await FireStoreUtils.saveOnline(
        [WalletOrderWrite.create(ref, {...booking.toJson(), ...?extraFields})],
        scope: 'rental:new:${booking.id}',
        id: booking.id ?? '',
        label: 'Booking',
        onLate: () async {
          // Not booked again from this page.
          placingOrder.value = true;
          await afterSaved();
          if (!isClosed) _openBookings();
        },
      );
    } catch (e) {
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e);
      placingOrder.value = false;
      return;
    }
    await afterSaved();
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast(successMessage ?? "Order placed successfully".tr);
    if (TransactionGuard.leftSince(mark)) return;
    _openBookings();
  }

  void _openBookings() {
    Get.offAll(const RentalDashboardScreen());
    CabRentalDashboardControllers controller = Get.put(CabRentalDashboardControllers());
    controller.selectedIndex.value = 1;
  }
}
