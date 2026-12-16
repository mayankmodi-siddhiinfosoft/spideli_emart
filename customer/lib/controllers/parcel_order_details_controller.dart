import 'dart:developer';

import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/rating_model.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/widget/cancel_reason_sheet.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../constant/constant.dart';
import '../models/parcel_category.dart';
import '../models/parcel_order_model.dart';
import '../models/user_model.dart';
import '../service/fire_store_utils.dart';
import '../service/parcel_cancellation.dart';
import '../service/parcel_shipping_service.dart';
import '../utils/booking_status_tabs.dart';
import '../models/tax_model.dart';
import '../utils/parcel_bill.dart';
import '../utils/parcel_receipt_pdf.dart' show ParcelAmounts;

class ParcelOrderDetailsController extends GetxController {
  Rx<ParcelOrderModel> parcelOrder = ParcelOrderModel().obs;
  RxList<ParcelCategory> parcelCategory = <ParcelCategory>[].obs;
  RxBool isLoading = false.obs;

  Rx<UserModel?> driverUser = Rx<UserModel?>(null);
  Rx<RatingModel> ratingModel = RatingModel().obs;

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments;
    if (args != null && args is ParcelOrderModel) {
      parcelOrder.value = args;
      setStatusHistoryFromString(parcelOrder.value);
    }
    loadParcelCategories();
    calculateTotalAmount();
    fetchDriverDetails();
  }

  RxDouble subTotal = 0.0.obs;
  RxDouble discount = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;

  /// The bill exactly as checkout charged it ([ParcelAmounts], the receipt's
  /// and the Driver app's numbers). Tolerant: a record without `subTotal` or
  /// with an empty `discount` (written by the website / panel) used to throw
  /// in `double.parse` here and leave the screen broken.
  void calculateTotalAmount() {
    final ParcelAmounts amounts = ParcelAmounts.of(parcelOrder.value);
    subTotal.value = amounts.subTotal;
    discount.value = amounts.discount;
    orderTaxAmount.value = amounts.orderTax;
    platformTaxAmount.value = amounts.platformTax;
    taxAmount.value = amounts.taxes;
    platformFee.value = amounts.platformFee;
    totalAmount.value = amounts.total;
    update();
  }

  /// The platform fee in [totalAmount] (0 when none was charged).
  RxDouble platformFee = 0.0.obs;

  /// The bill as the website lists a placed order ([ParcelBill]), from what
  /// the order recorded ([ParcelAmounts]).
  List<ParcelBillLine> get billLines {
    final ParcelOrderModel o = parcelOrder.value;
    final ParcelAmounts a = ParcelAmounts.of(o);
    return ParcelBill.lines(
      subTotal: a.subTotal,
      trafficCharge: TrafficBillSplit.of(a.subTotal, o.trafficChargeAmount, decimals: RegionService.currencyForRecord(o.regionId)?.decimal ?? 2).charge,
      discount: a.discount,
      platformFee: a.platformFee,
      options: a.options,
      scopeTax: a.scopeTax,
      receiverSms: o.sendReceiverSms == true,
      smsCharge: a.smsCharge,
      orderTaxed: (o.taxSetting ?? const <TaxModel>[]).any((t) => t.enable == true),
      orderTax: a.orderTax,
      platformTaxes: [
        if (a.platformTax > 0)
          for (final TaxModel tax in o.platformTax ?? const <TaxModel>[])
            if (tax.enable == true) (tax.title ?? '', Constant.calculateTax(amount: a.platformFee.toString(), taxModel: tax)),
      ],
      total: a.total,
    );
  }

  Future<void> fetchDriverDetails() async {
    // Only a driver who accepted the parcel: at "Driver Pending" the dispatch
    // has written the id of a driver who was only OFFERED it, and a decline
    // ("Driver Rejected") nulls it; nor the offered driver of a parcel
    // cancelled before anyone accepted it.
    if (!BookingStatusTabs.hasAssignedDriver(parcelOrder.value.status, parcelOrder.value.driverId, acceptedDriverId: parcelOrder.value.driver?.id)) {
      driverUser.value = null;
      return;
    }
    await FireStoreUtils.getUserProfile(parcelOrder.value.driverId!).then((value) {
      if (value != null) {
        driverUser.value = value;
      }
    });

    await FireStoreUtils.getReviewsbyID(parcelOrder.value.id.toString()).then((value) {
      if (value != null) {
        ratingModel.value = value;
      }
    });
  }

  void setStatusHistoryFromString(ParcelOrderModel order) {
    final steps = ["Order Placed", "Driver Accepted", "Pickup Done", "In Transit", "Delivered"];

    final history = <ParcelStatus>[];

    DateTime baseTime = order.createdAt?.toDate() ?? DateTime.now();
    int minutesGap = 30;

    for (int i = 0; i < steps.length; i++) {
      final step = steps[i];

      history.add(ParcelStatus(status: step, time: baseTime.add(Duration(minutes: i * minutesGap))));

      if (step == order.status) break;
    }

    order.statusHistory = history;
  }

  /// Cancellable while placed, an unpaid quote or with the driver dispatch
  /// (Driver Pending / Driver Rejected), and still with the sender.
  static bool canCancel(ParcelOrderModel order) => ParcelCancellation.canCancel(order.status, order.parcelStatus);

  Future<void> cancelParcelOrder() async {
    final String? orderId = parcelOrder.value.id;
    if (orderId == null) return;
    // Mandatory reason (CANCEL-REASON-CONTRACT): backing out changes nothing.
    final reason = await CancelReasonSheet.show(title: "Why are you cancelling this parcel?".tr);
    if (reason == null) return;
    ShowToastDialog.showLoader("Cancelling order...".tr);
    // Re-reads the order and writes only the status, the reason and the
    // tracking event (never the whole model), with the refund if any.
    final int mark = TransactionGuard.mark();
    final ParcelCancelResult result = await ParcelCancellation.cancel(orderId, reason.toFields());
    if (!result.ok) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(result.error!);
      // Show what the order says now (e.g. a driver accepted meanwhile).
      ParcelOrderModel? fresh;
      await TransactionGuard.after(() async => fresh = await ParcelShippingService.findOrder(orderId));
      final ParcelOrderModel? now = fresh;
      if (now != null) {
        parcelOrder.value.status = now.status;
        parcelOrder.value.parcelStatus = now.parcelStatus;
      }
      parcelOrder.refresh();
      return;
    }
    parcelOrder.value.status = Constant.orderCancelled;
    reason.applyTo(parcelOrder.value);
    if (parcelOrder.value.isTrackable) parcelOrder.value.parcelStatus = ParcelShipping.cancelled;
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast("Order cancelled successfully".tr);
    if (!TransactionGuard.leftSince(mark)) Get.back(result: true);
  }

  /// The order's own section's categories (the order can be opened from the
  /// Notification Center with no service selected). The screen never stays
  /// on its shimmer: a failed read leaves the list empty.
  Future<void> loadParcelCategories() async {
    isLoading.value = true;
    try {
      final String? sectionId = (parcelOrder.value.sectionId ?? '').trim().isEmpty ? null : parcelOrder.value.sectionId;
      parcelCategory.value = await FireStoreUtils.getParcelServiceCategory(sectionId: sectionId);
    } catch (e) {
      log('parcel details: categories not loaded (${e.runtimeType})');
    } finally {
      isLoading.value = false;
    }
  }

  /// Fields [ParcelOrderModel.toJson] does not write back but a quote
  /// payment needs to read (manual price, events, status).
  Map<String, dynamic> readOnlyJson() => {
    'manualPrice': parcelOrder.value.manualPrice,
    'parcelStatus': parcelOrder.value.parcelStatus,
    'trackingEvents': parcelOrder.value.trackingEvents.map((e) => e.toJson()).toList(),
    'createdAt': parcelOrder.value.createdAt,
  };

  String formatDate(Timestamp timestamp) {
    final dateTime = timestamp.toDate();
    return DateFormat("dd MMM yyyy, hh:mm a").format(dateTime);
  }

  /// The order's category (for its picture): the one whose id the order
  /// saved at booking (`parcelCategoryID`), so a category the admin renamed
  /// since is still found. An order saved without the id, or whose category
  /// is no longer listed, is matched by the title it copied (`parcelType`),
  /// as before.
  ParcelCategory? getSelectedCategory() {
    try {
      final String id = (parcelOrder.value.parcelCategoryID ?? '').trim();
      final ParcelCategory? byId = id.isEmpty ? null : parcelCategory.firstWhereOrNull((cat) => (cat.id ?? '').trim() == id);
      if (byId != null) return byId;
      return parcelCategory.firstWhere((cat) => cat.title?.toLowerCase().trim() == parcelOrder.value.parcelType?.toLowerCase().trim(), orElse: () => ParcelCategory());
    } catch (e) {
      return null;
    }
  }
}
