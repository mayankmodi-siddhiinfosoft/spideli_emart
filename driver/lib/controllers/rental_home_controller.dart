import 'dart:async';
import 'package:driver/utils/rental_by_day.dart';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/app/wallet_screen/payment_list_screen.dart';
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/send_notification.dart';
import 'package:driver/models/rental_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/models/wallet_transaction_model.dart';
import 'package:driver/services/order_settlement.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../constant/show_toast_dialog.dart' show ShowToastDialog;

class RentalHomeController extends GetxController {
  RxList<RentalOrderModel> rentalBookingData = <RentalOrderModel>[].obs;

  RxBool isLoading = true.obs;

  Rx<TextEditingController> currentKilometerController = TextEditingController().obs;
  Rx<TextEditingController> completeKilometerController = TextEditingController().obs;
  Rx<UserModel> userModel = UserModel().obs;
  Rx<UserModel> ownerModel = UserModel().obs;


  // One subscription each. Pull-to-refresh calls [getBookingData] again, and
  // every call used to add another set of listeners on top of the last.
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _bookingSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _ownerSub;

  @override
  void onInit() {
    getBookingData();
    // The money of bookings ended without signal: now, and when it is back.
    _resumeCredits();
    NetworkMonitor.offline.addListener(_resumeCredits);
    // TODO: implement onInit
    super.onInit();
  }

  @override
  void onClose() {
    NetworkMonitor.offline.removeListener(_resumeCredits);
    _cancelSubscriptions();
    super.onClose();
  }

  void _cancelSubscriptions() {
    _bookingSub?.cancel();
    _userSub?.cancel();
    _ownerSub?.cancel();
    _bookingSub = null;
    _userSub = null;
    _ownerSub = null;
  }

  Future<void> getBookingData() async {
    _cancelSubscriptions();
    isLoading.value = true;
    rentalBookingData.clear();

    // Driver’s active rental bookings
    _bookingSub = FireStoreUtils.fireStore
        .collection(CollectionName.rentalOrders)
        .where("driverId", isEqualTo: FireStoreUtils.getCurrentUid())
        .where("status", whereIn: [
          Constant.driverAccepted,
          Constant.orderInTransit,
          Constant.orderShipped,
        ])
        .snapshots()
        .listen((event) {
          rentalBookingData.clear();

          for (var element in event.docs) {
            // One unreadable booking must not take the list (and the loader)
            // down with it: a throw here left the skeleton up for good.
            try {
              rentalBookingData.add(RentalOrderModel.fromJson(element.data()));
            } catch (e) {
              log("RentalHomeController: ${element.id} could not be read: $e");
            }
          }

          // ✅ Turn off loader *after first snapshot*
          isLoading.value = false;
          update();
        }, onError: (Object e) {
          log("RentalHomeController.getBookingData failed: $e");
          isLoading.value = false;
          update();
        });

    // Driver user data listener
    _userSub = FireStoreUtils.fireStore.collection(CollectionName.users).doc(FireStoreUtils.getCurrentUid()).snapshots().listen((event) {
      if (event.exists) {
        userModel.value = UserModel.fromJson(event.data()!);
      }
    });

    // An independent driver has no owner, and `Constant.userModel` itself
    // can still be null on a cold start — the `!` threw here and took the
    // whole subscribe step (including the driver listener below it in the
    // other modules) down with it.
    final String ownerId = Constant.userModel?.ownerId ?? '';
    if (ownerId.isNotEmpty) {
      _ownerSub = FireStoreUtils.fireStore.collection(CollectionName.users).doc(ownerId).snapshots().listen(
            (event) async {
          if (event.exists) {
            ownerModel.value = UserModel.fromJson(event.data()!);
          }
        },
      );
    }
  }

  /// True while a booking is being completed: a second tap does nothing.
  bool _completing = false;

  /// Completes a booking (spec F27): its wallet rows, the balance and its
  /// `Order Completed` together ([OrderSettlement]), once per booking.
  ///
  /// [cash]: the driver has just confirmed collecting it. Without signal a
  /// cash booking still ends, as the driver has the money: its status waits on
  /// the phone with `creditPending`, the commission follows when the
  /// connection is back. One paid online needs the server for its credit.
  /// True when it is completed.
  Future<bool> completeParcel(RentalOrderModel parcelBookingData, {bool cash = false}) async {
    final String? id = parcelBookingData.id;
    if (id == null || _completing) return false;
    _completing = true;
    final Map<String, dynamic> fields = {if (cash) 'paymentStatus': true};
    bool owed = false;
    bool queued = false;
    bool paid = true;
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      final due = bookingMovements(parcelBookingData);
      try {
        paid = await OrderSettlement.complete(
          collection: CollectionName.rentalOrders,
          orderId: id,
          label: 'Booking',
          userId: due.userId,
          movements: due.movements,
          fields: fields,
          onLate: () => _afterBooking(parcelBookingData, referral: !cash),
        );
      } on OfflineException {
        if (parcelBookingData.paymentMethod != PaymentGateway.cod.name) rethrow;
        queued = !await OrderSettlement.queueEnd(
          collection: CollectionName.rentalOrders,
          orderId: id,
          fields: fields,
          onSent: () {
            _resumeCredits(sent: true);
            if (!cash) unawaited(TransactionGuard.after(() => _payReferral(parcelBookingData)));
          },
        );
        owed = true;
      }
      ShowToastDialog.closeLoader();
    } catch (e) {
      log("RentalHomeController.completeParcel failed: $e");
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e, refused: e is OrderCancelledException ? "Booking cancelled" : null);
      return false;
    } finally {
      _completing = false;
    }
    parcelBookingData.status = Constant.orderCompleted;
    if (cash) parcelBookingData.paymentStatus = true;
    if (owed) {
      // The customer is told when it reaches the server ([_resumeCredits]).
      unawaited(TransactionGuard.after(() => releaseBooking(id)));
    } else {
      if (!paid) _told.add(id);
      _afterBooking(parcelBookingData, referral: !cash);
    }
    ShowToastDialog.showToast(queued ? FireStoreUtils.queuedMessage.tr : "Ride completed successfully".tr);
    return true;
  }

  /// Bookings whose customer was told while their money was left owed.
  static final Set<String> _told = {};

  /// What follows a completed booking; nothing waits for it. The [referral] is
  /// not paid when the driver confirms the cash, as before.
  void _afterBooking(RentalOrderModel booking, {required bool referral}) {
    unawaited(TransactionGuard.after(() => releaseBooking(booking.id)));
    unawaited(TransactionGuard.after(() => _notifyCompleted(booking)));
    if (referral) unawaited(TransactionGuard.after(() => _payReferral(booking)));
  }

  Future<void> _notifyCompleted(RentalOrderModel booking) {
    Map<String, dynamic> payLoad = <String, dynamic>{"type": "rental_order", "orderId": booking.id};
    return SendNotification.notifyCustomer(Constant.rentalCompleted,
        customerId: booking.authorID ?? booking.author?.id,
        embeddedToken: booking.author?.fcmToken,
        payload: payLoad,
        status: Constant.orderCompleted);
  }

  Future<void> _payReferral(RentalOrderModel booking) async {
    if (await FireStoreUtils.getRentalFirstOrderOrNOt(booking)) {
      await FireStoreUtils.updateRentalReferralAmount(booking);
    }
  }

  /// Pays what bookings ended without signal still owe ([OrderSettlement]).
  /// [sent]: such a booking has just reached the server.
  void _resumeCredits({bool sent = false}) {
    if (NetworkMonitor.offline.value && !sent) return;
    unawaited(OrderSettlement.resume(
      collection: CollectionName.rentalOrders,
      driverId: TransactionGuard.uid(),
      movementsOf: (booking) => bookingMovements(RentalOrderModel.fromJson(booking)),
      onPaid: (booking) async {
        if (!_told.remove(booking['id'])) await TransactionGuard.after(() => _notifyCompleted(RentalOrderModel.fromJson(booking)));
      },
    ));
  }

  /// A finished booking leaves `users/{me}.inProgressOrderID` (spec §4:
  /// accepted and active only), field-level: the dispatch Cloud Function
  /// reads that array as "busy" (`singleOrderReceive`).
  Future<void> releaseBooking(String? bookingId) async {
    final String uid = FireStoreUtils.getCurrentUid();
    if (bookingId == null || bookingId.isEmpty) return;
    await FireStoreUtils.updateUserFields(uid, {
      'inProgressOrderID': FieldValue.arrayRemove([bookingId]),
    });
  }

  /// What the end of [orderModel] moves on the driver's (or their company's) wallet.
  static ({String? userId, List<WalletMovement> movements}) bookingMovements(RentalOrderModel orderModel) {
    // Who the money moves on: the company when this driver belongs to one, the
    // driver themselves otherwise. `orderModel.driver!` threw for every booking
    // whose embedded driver map is absent — which is exactly the independent
    // driver's case (client point 10), and it threw BETWEEN the two wallet
    // writes below, leaving the booking credited but the commission never
    // taken.
    final String ownerId = orderModel.driver?.ownerId ?? '';
    final String walletUserId = ownerId.isNotEmpty ? ownerId : FireStoreUtils.getCurrentUid();

    double taxAmount = 0.0;
    double extraKilometerCharge = 0.0;
    double adminComm = 0.0;
    double subTotal = double.tryParse(orderModel.subTotal?.toString() ?? "0") ?? 0.0;
    final double discount = double.tryParse(orderModel.discount?.toString() ?? "0") ?? 0.0;

    // Null-safe: a booking set straight to "In Transit" by hand has no
    // `startTime`, and one without a package has no included hours / km.
    // Late return in minutes, as the order details and the customer see it
    // (it was whole hours here, so the driver was credited less).
    final double extraMinutesCharge = RentalByDay.lateCharge(
        start: orderModel.startTime?.toDate(),
        end: orderModel.endTime?.toDate(),
        includedHours: orderModel.rentalPackageModel?.includedHours,
        extraMinuteFare: orderModel.rentalPackageModel?.extraMinuteFare);

    if (orderModel.startKitoMetersReading != null && orderModel.endKitoMetersReading != null) {
      double startKm = double.tryParse(orderModel.startKitoMetersReading?.toString() ?? "0") ?? 0.0;
      double endKm = double.tryParse(orderModel.endKitoMetersReading?.toString() ?? "0") ?? 0.0;
      if (endKm > startKm) {
        double totalKm = endKm - startKm;
        final double? includedDistance = double.tryParse('${orderModel.rentalPackageModel?.includedDistance ?? ''}');
        if (includedDistance != null && totalKm > includedDistance) {
          totalKm = totalKm - includedDistance;
          double extraKmRate = double.tryParse(orderModel.rentalPackageModel?.extraKmFare?.toString() ?? "0") ?? 0.0;
          extraKilometerCharge = totalKm * extraKmRate;
        }
      }
    }
    subTotal = subTotal + extraKilometerCharge + extraMinutesCharge;

    if (orderModel.taxSetting != null) {
      for (var element in orderModel.taxSetting!) {
        taxAmount += Constant.calculateTax(amount: (subTotal - discount).toString(), taxModel: element);
      }
    }

    final double totalAmount = (subTotal - discount) + taxAmount;

    if ((orderModel.adminCommission ?? '').isNotEmpty) {
      adminComm = Constant.calculateAdminCommission(
          amount: (subTotal - discount).toString(), adminCommissionType: orderModel.adminCommissionType.toString(), adminCommission: orderModel.adminCommission ?? '0');
    }

    WalletMovement movement({required String rowId, required double amount, required bool isTopup, required String note}) => WalletMovement(
        WalletTransactionModel(
            id: rowId,
            amount: amount,
            date: Timestamp.now(),
            paymentMethod: orderModel.paymentMethod ?? '',
            transactionUser: "driver",
            userId: walletUserId,
            isTopup: isTopup,
            orderId: orderModel.id,
            note: note,
            paymentStatus: "success"),
        isTopup ? amount : -amount);

    final String bookingId = orderModel.id!;
    return (
      userId: walletUserId,
      movements: [
        if (orderModel.paymentMethod.toString() != PaymentGateway.cod.name)
          movement(rowId: OrderSettlement.creditRowId('rental', bookingId), amount: totalAmount, isTopup: true, note: "Booking amount credited"),
        movement(rowId: OrderSettlement.commissionRowId('rental', bookingId), amount: adminComm, isTopup: false, note: "Admin commission deducted"),
      ],
    );
  }
}
