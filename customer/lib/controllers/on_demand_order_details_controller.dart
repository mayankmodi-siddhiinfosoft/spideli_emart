import 'dart:async';
import 'dart:developer';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';
import '../constant/collection_name.dart';
import '../constant/constant.dart';
import '../models/onprovider_order_model.dart';
import '../models/wallet_transaction_model.dart';
import '../models/worker_model.dart';
import '../service/account_marks.dart';
import '../service/fire_store_utils.dart';
import '../service/on_demand_notifier.dart';
import '../service/task_job_service.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/account_status.dart';
import '../utils/cancel_once.dart';
import '../utils/deleted_account.dart';
import '../utils/task_job_rules.dart';
import '../utils/transaction_guard.dart';
import '../widget/cancel_reason_sheet.dart';

class OnDemandOrderDetailsController extends GetxController {
  Rx<UserModel?> providerUser = Rx<UserModel?>(null);
  Rxn<OnProviderOrderModel> onProviderOrder = Rxn<OnProviderOrderModel>();
  Rxn<WorkerModel> worker = Rxn<WorkerModel>();

  /// The booking's worker no longer exists (spec F30).
  final RxBool workerGone = false.obs;

  /// The booking's people were read (a missing one is null then).
  final RxBool peopleRead = false.obs;

  /// The provider's profile is confirmed gone: no document, or marked
  /// deleted (F30, F33). False after a failed read: unknown, so neither
  /// "Deleted account" nor a badge.
  final RxBool providerGone = false.obs;

  String get workerName => worker.value?.fullName() ?? (workerGone.value ? DeletedAccount.label : '');

  /// The provider's name, else the one the booking kept.
  String get providerName {
    final String? name = providerUser.value?.fullName();
    if (name != null) return name;
    final String? kept = onProviderOrder.value?.provider.authorName;
    return providerGone.value ? DeletedAccount.nameOf(kept) : kept ?? '';
  }

  /// The worker's badge (F33): the profile just read gives green or grey at
  /// once; the server read wins when it says the account is gone. None read:
  /// the server says whether it is gone (black) or could not be read (none).
  Future<AccountMark> get workerMark {
    final WorkerModel? w = worker.value;
    final Future<AccountMark> server = AccountMarks.worker(onProviderOrder.value?.workerId);
    if (w != null) return _loaded(AccountMark.flag(w.isDocumentVerify == true), server);
    if (!peopleRead.value) return Future.value(AccountMark.none);
    return server;
  }

  /// The provider's badge (F33): the profile read for this screen (never one
  /// marked deleted, see [providerGone]) gives green or grey; the server read
  /// wins when it says deleted. Confirmed gone: the server's black. A failed
  /// read: none.
  Future<AccountMark> get providerMark {
    final UserModel? p = providerUser.value;
    if (p != null) return _loaded(AccountMark.flag(p.isDocumentVerify == true), AccountMarks.documents(p.id));
    if (!providerGone.value) return Future.value(AccountMark.none);
    return AccountMarks.documents(onProviderOrder.value?.provider.author);
  }

  /// [local] (a profile just read), unless [server] says deleted.
  static Future<AccountMark> _loaded(AccountMark local, Future<AccountMark> server) async {
    try {
      return (await server).isDeleted ? AccountMark.deleted : local;
    } catch (_) {
      return local;
    }
  }

  Rx<TextEditingController> couponTextController = TextEditingController().obs;

  RxDouble subTotal = 0.0.obs;
  RxDouble price = 0.0.obs;
  RxDouble discountAmount = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;
  RxDouble quantity = 0.0.obs;

  RxString discountType = "".obs;
  RxString discountLabel = "".obs;
  RxString offerCode = "".obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;

  RxList<CouponModel> couponList = <CouponModel>[].obs;

  final RxBool isLoading = false.obs;

  @override
  void onInit() {
    super.onInit();

    final args = Get.arguments;
    if (args != null && args is OnProviderOrderModel) {
      onProviderOrder.value = args;
    }
    getData();
    _watchTaskJob();
  }

  StreamSubscription<Map<String, dynamic>?>? _taskJobWatch;

  /// A task job changes while the customer looks at it (progress, new tasks,
  /// what is left to pay). Other bookings are read once, as before.
  void _watchTaskJob() {
    final String id = onProviderOrder.value?.id ?? '';
    if (id.isEmpty) return;
    _taskJobWatch = TaskJobService.bookingStream(id).listen((Map<String, dynamic>? data) {
      if (data == null || (!TaskJob.isTaskJob(data) && onProviderOrder.value?.hasTasks != true)) return;
      onProviderOrder.value = OnProviderOrderModel.fromJson(data);
      calculatePrice();
    }, onError: (Object e) => log("Task job watch failed: $e"));
  }

  @override
  void onClose() {
    _taskJobWatch?.cancel();
    super.onClose();
  }

  Future<void> getData() async {
    try {
      final order = await FireStoreUtils.getProviderOrderById(onProviderOrder.value!.id);
      if (order != null) {
        onProviderOrder.value = order;

        discountType.value = order.discountType ?? "";
        discountLabel.value = order.discountLabel ?? "";
        discountAmount.value = double.tryParse(order.discount.toString()) ?? 0.0;
        offerCode.value = order.couponCode ?? "";

        // Fetch provider. A failed read throws: unknown, neither "Deleted
        // account" nor a badge. No document, or one marked deleted: gone.
        await readProvider(order.provider.author ?? '');

        // Fetch worker (if exists)
        if (order.workerId != null && order.workerId!.isNotEmpty) {
          worker.value = await FireStoreUtils.getWorker(order.workerId!);
          workerGone.value = worker.value == null && await FireStoreUtils.workerGone(order.workerId!);
        } else {
          worker.value = null;
          workerGone.value = false;
        }
        peopleRead.value = true;

        calculatePrice();

        // Load available coupons
        FireStoreUtils.getProviderCouponAfterExpire(order.provider.author.toString()).then((expiredCoupons) {
          couponList.assignAll(expiredCoupons);
        });
      } else {
        onProviderOrder.value = null;
        providerUser.value = null;
        worker.value = null;
        couponList.clear();
      }
    } catch (e, st) {
      log("Error in getData: $e\n$st");
      onProviderOrder.value = null;
      providerUser.value = null;
      worker.value = null;
      couponList.clear();
    }
  }

  /// Reads the provider's profile into [providerUser] / [providerGone].
  @visibleForTesting
  Future<void> readProvider(String author) async {
    if (author.trim().isEmpty) {
      providerUser.value = null;
      providerGone.value = false;
      return;
    }
    try {
      final UserModel? profile = await FireStoreUtils.personOf(author);
      final bool gone = profile == null || profile.isDeleted;
      providerUser.value = gone ? null : profile;
      providerGone.value = gone;
    } catch (e) {
      log("provider read failed (${e.runtimeType})");
      providerUser.value = null;
      providerGone.value = false;
    }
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

  void calculatePrice() {
    orderTaxAmount.value = 0.0;
    platformTaxAmount.value = 0.0;
    taxAmount.value = 0.0;
    subTotal.value = 0.0;
    totalAmount.value = 0.0;
    double basePrice =
        (onProviderOrder.value?.provider.disPrice == "" || onProviderOrder.value?.provider.disPrice == "0")
            ? double.tryParse(onProviderOrder.value?.provider.price.toString() ?? "0") ?? 0
            : double.tryParse(onProviderOrder.value?.provider.disPrice.toString() ?? "0") ?? 0;

    // A task job's price is the tasks' total.
    price.value = basePrice * (onProviderOrder.value?.quantity ?? 0.0);

    // discount
    if (discountType.value == "Percentage" || discountType.value == "Percent") {
      discountAmount.value = price.value * (double.tryParse(discountLabel.value) ?? 0) / 100;
    } else {
      discountAmount.value = double.tryParse(discountLabel.value.isEmpty ? '0' : discountLabel.value) ?? 0;
    }

    subTotal.value = price.value - discountAmount.value;

    for (var taxElement in onProviderOrder.value?.taxModel ?? []) {
      orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value).toString(), taxModel: taxElement);
    }

    if (double.parse(onProviderOrder.value?.platformFee ?? '0.0') > 0.0) {
      for (var taxElement in onProviderOrder.value?.platformTax ?? []) {
        platformTaxAmount.value += Constant.calculateTax(amount: onProviderOrder.value?.platformFee ?? '0.0', taxModel: taxElement);
      }
    }

    taxAmount.value = orderTaxAmount.value + platformTaxAmount.value;

    totalAmount.value = (subTotal.value) + double.parse(onProviderOrder.value?.platformFee ?? '0.0') + taxAmount.value;
  }

  String getDate(String date) {
    try {
      DateTime dt = DateTime.parse(date);
      return "${dt.day}-${dt.month}-${dt.year}";
    } catch (e) {
      return date;
    }
  }

  /// The booking's tasks; no answer is "offline": nothing was sent.
  Future<List<BookingTask>> _tasksNow(String bookingId) async {
    await TransactionGuard.requireOnline();
    try {
      return await TaskJobService.tasksOnce(bookingId).timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const OfflineException();
    }
  }

  /// True while a cancellation is being sent: a second tap does nothing.
  final RxBool cancelling = false.obs;

  /// Cancels with the reason chosen in [CancelReasonSheet] (mandatory, see
  /// CANCEL-REASON-CONTRACT); the caller shows the sheet and does nothing
  /// when the customer backs out.
  Future<void> cancelBooking(CancelReasonResult reason) async {
    final order = onProviderOrder.value;
    if (order == null || cancelling.value) return;
    cancelling.value = true;

    ShowToastDialog.showLoader("Please wait...".tr);

    try {
      double price = 0.0;
      double discountAmount = 0.0;
      double orderTaxAmount = 0.0;
      double platformTaxAmount = 0.0;
      double taxAmount = 0.0;
      double totalAmount = 0.0;

      // Calculate total
      final pricePerUnit =
          (order.provider.disPrice == "" || order.provider.disPrice == "0") ? double.tryParse(order.provider.price.toString()) ?? 0 : double.tryParse(order.provider.disPrice.toString()) ?? 0;

      price = pricePerUnit * (order.quantity);

      if (discountType.value == "Percentage" || discountType.value == "Percent") {
        discountAmount = price * (double.tryParse(discountLabel.value) ?? 0) / 100;
      } else {
        discountAmount = double.tryParse(discountLabel.value.isEmpty ? '0' : discountLabel.value) ?? 0;
      }

      // Add tax
      for (var taxElement in order.taxModel ?? []) {
        orderTaxAmount += Constant.calculateTax(amount: (price - discountAmount).toString(), taxModel: taxElement);
      }
      // The platform fee's taxes the booking recorded (and was charged), not
      // the current section's list.
      if (double.parse(order.platformFee ?? '0.0') > 0.0) {
        for (var taxElement in order.platformTax ?? []) {
          platformTaxAmount += Constant.calculateTax(amount: order.platformFee ?? '0.0', taxModel: taxElement);
        }
      }
      taxAmount = orderTaxAmount + platformTaxAmount;

      totalAmount = (price - discountAmount) + double.parse(order.platformFee ?? '0.0') + taxAmount;

      // Only what they really paid (never an hourly booking not paid yet). A
      // provider credited at Accept gives it back through the Provider app
      // (`reverseCancelledCredits`): this app may not move someone else's balance.
      final double refund = order.refundOnCancel(totalAmount) + (order.hasTasks ? TaskJob.refundOf(await _tasksNow(order.id)) : 0);

      // The cancellation and its refund in ONE transaction: never a refund of
      // a booking that is still active, nor twice.
      final ref = FireStoreUtils.fireStore.collection(CollectionName.providerOrders).doc(order.id);
      await FireStoreUtils.cancelAndRefund(
        orderWrites: [
          WalletOrderWrite.update(
            ref,
            // `reason` is the pre-contract field the Provider / Worker apps
            // read; the contract fields go out in the same write.
            {'status': Constant.orderCancelled, 'reason': reason.reason, ...reason.toFields()},
            fromStored: (stored) {
              if (stored['status'] == Constant.orderCancelled) throw AlreadyDoneException(order.id);
              return const {};
            },
          ),
        ],
        refundRow: WalletTransactionModel(
          id: CancelOnce.refundId(order.id),
          serviceType: 'ondemand-service',
          amount: refund,
          date: Timestamp.now(),
          paymentMethod: 'wallet',
          transactionUser: 'customer',
          userId: Constant.userModel?.id,
          isTopup: true,
          orderId: order.id,
          regionId: order.regionId,
          note: 'Booking Amount Refund',
          paymentStatus: "success",
        ),
        amount: refund,
        userId: FireStoreUtils.getCurrentUid(),
        scope: 'cancel:${ref.path}',
        label: refund > 0 ? 'Refund' : 'Request',
        checks: refund > 0 ? null : [GuardCheck(ref.path, field: 'cancelledBy', values: const ['customer'])],
        onLate: () {
          unawaited(OnDemandNotifier.bookingCancelled(order));
          if (!isClosed) unawaited(getData());
        },
      );

      // Update order status & reason
      order.status = Constant.orderCancelled;
      order.reason = reason.reason;
      reason.applyTo(order);

      // Event 2: the provider and the assigned worker (it used to send the
      // provider the "booking placed" template). Not awaited: a failed push
      // never holds up the cancellation.
      unawaited(OnDemandNotifier.bookingCancelled(order));

      ShowToastDialog.closeLoader();
      // Stay on the details screen, now showing who cancelled and why.
      onProviderOrder.refresh();
      ShowToastDialog.showToast("Booking cancelled successfully".tr);
    } catch (e, st) {
      log("Cancel error: $e\n$st");
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e, refused: "Something went wrong");
      // Cancelled already: show it.
      if (e is AlreadyDoneException) unawaited(getData());
    } finally {
      cancelling.value = false;
    }
  }
}
