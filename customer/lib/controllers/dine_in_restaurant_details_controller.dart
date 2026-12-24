import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/dine_in_booking_model.dart';
import 'package:customer/models/favourite_model.dart';
import 'package:customer/models/vendor_model.dart';
import '../screen_ui/multi_vendor_service/dine_in_booking/dine_in_booking_screen.dart';
import '../service/fire_store_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import '../service/push_message.dart';
import '../service/send_notification.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/transaction_guard.dart';

class DineInRestaurantDetailsController extends GetxController {
  Rx<TextEditingController> searchEditingController = TextEditingController().obs;

  Rx<TextEditingController> additionRequestController = TextEditingController().obs;

  RxBool isLoading = true.obs;
  RxBool firstVisit = false.obs;
  Rx<PageController> pageController = PageController().obs;
  RxInt currentPage = 0.obs;
  RxInt noOfQuantity = 1.obs;

  RxList<FavouriteModel> favouriteList = <FavouriteModel>[].obs;
  RxList tags = [].obs;

  // List occasionList = ["Birthday", "Anniversary"];
  RxList<String> occasionList = ["Birthday", "Anniversary"].obs;

  /// Localized title for each occasion
  String getLocalizedOccasion(String key) {
    switch (key) {
      case "Birthday":
        return "Birthday".tr;
      case "Anniversary":
        return "Anniversary".tr;
      default:
        return key;
    }
  }

  RxString selectedOccasion = "".obs;

  RxList<DateModel> dateList = <DateModel>[].obs;
  RxList<TimeModel> timeSlotList = <TimeModel>[].obs;

  Rx<Timestamp> selectedDate = Timestamp.now().obs;
  RxString selectedTimeSlot = '6:00 PM'.obs;

  RxString selectedTimeDiscount = '0'.obs;
  RxString selectedTimeDiscountType = ''.obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    // Never let a malformed store record crash the screen (it used to show a
    // blank grey screen): fall back to the next 7 days without discounts.
    try {
      getRecord();
    } catch (e) {
      debugPrint('Dine-in dates could not be built: $e');
      dateList.assignAll(List.generate(7, (i) => DateModel(date: Timestamp.fromDate(DateTime.now().add(Duration(days: i))), discountPer: "0")));
      selectedDate.value = dateList.first.date;
    }
    super.onInit();
  }

  /// A booking is being sent: the button waits.
  RxBool isBooking = false.obs;

  Future<void> orderBook() async {
    if (isBooking.value) return;
    isBooking.value = true;
    ShowToastDialog.showLoader("Please wait...".tr);
    Object? error;
    String? refusal;
    final int mark = TransactionGuard.mark();
    try {
      DateTime dt = selectedDate.value.toDate();
      String hour = DateFormat("kk:mm", 'en_US').format(DateFormat('hh:mm a', 'en_US').parse(selectedTimeSlot.value));
      dt = DateTime(dt.year, dt.month, dt.day, int.parse(hour.split(":")[0]), int.parse(hour.split(":")[1]), dt.second, dt.millisecond, dt.microsecond);
      Timestamp selectedDateTime = Timestamp.fromDate(dt);
      if (selectedDateTime.toDate().isBefore(DateTime.now())) {
        refusal = 'Please select a future time for your Dine-In request.';
      } else {
        // One booking per store, day and time, whatever the number of attempts.
        final String scope = 'dinein:${vendorModel.value.id}:${dt.year}-${dt.month}-${dt.day} $hour';
        DineInBookingModel dineInBookingModel = DineInBookingModel(
          id: AttemptIds.of(scope, Constant.getUuid),
          author: Constant.userModel,
          authorID: FireStoreUtils.getCurrentUid(),
          createdAt: Timestamp.now(),
          date: selectedDate.value,
          status: Constant.orderPlaced,
          vendor: vendorModel.value,
          specialRequest: additionRequestController.value.text.isEmpty ? "" : additionRequestController.value.text,
          vendorID: vendorModel.value.id,
          guestEmail: Constant.userModel!.email,
          guestFirstName: Constant.userModel!.firstName,
          guestLastName: Constant.userModel!.lastName,
          guestPhone: Constant.userModel!.phoneNumber,
          occasion: selectedOccasion.value,
          discount: selectedTimeDiscount.value,
          discountType: selectedTimeDiscountType.value,
          totalGuest: noOfQuantity.value.toString(),
          firstVisit: firstVisit.value,
        );
        Future<void> push() async {
          // The store owner's own token (users/{vendor.author}), which the store
          // app keeps current; the copy on the vendor document is only refreshed
          // when the store edits its profile, so it is just the fallback.
          final String ownerId = (vendorModel.value.author ?? '').trim();
          final String ownerToken = ownerId.isEmpty ? '' : ((await FireStoreUtils.getUserProfile(ownerId))?.fcmToken ?? '');
          await SendNotification.sendFcmMessage(
            Constant.dineInPlaced,
            PushPayload.isUsableToken(ownerToken) ? ownerToken : (vendorModel.value.fcmToken ?? ''),
            {'orderId': dineInBookingModel.id},
            recipient: PushRecipient.store,
          );
        }

        await FireStoreUtils.saveOnline([FireStoreUtils.bookedOrderWrite(dineInBookingModel)], scope: scope, id: dineInBookingModel.id.toString(), label: 'Booking', onLate: push);
        await TransactionGuard.after(push);
      }
    } catch (e) {
      error = e;
    } finally {
      isBooking.value = false;
      ShowToastDialog.closeLoader();
    }
    if (error != null) {
      TransactionGuard.show(error);
      return;
    }
    if (refusal != null) {
      ShowToastDialog.showToast(refusal.tr);
      return;
    }
    if (!TransactionGuard.leftSince(mark)) {
      selectedDate.value = Timestamp.now();
      Get.back();
      Get.to(const DineInBookingScreen());
    }
    ShowToastDialog.showToast('Dine-In Request submitted successfully.'.tr);
  }

  void getRecord() {
    dateList.clear();
    for (int i = 0; i < 7; i++) {
      final now = DateTime.now().add(Duration(days: i));
      // Store days are saved in English ("Monday"); the device language must
      // not decide the match (a French phone formats "lundi").
      final String day = DateFormat('EEEE', 'en_US').format(now);
      String discountPer = "0";
      if (vendorModel.value.specialDiscount?.isNotEmpty == true && vendorModel.value.specialDiscountEnable == true) {
        for (var element in vendorModel.value.specialDiscount!) {
          final List<SpecialDiscountTimeslot> slots = element.timeslot ?? <SpecialDiscountTimeslot>[];
          if (day == element.day.toString() && slots.isNotEmpty) {
            final SpecialDiscountTimeslot best = slots.reduce(
              (item1, item2) => (double.tryParse(item1.discount.toString()) ?? 0) > (double.tryParse(item2.discount.toString()) ?? 0) ? item1 : item2,
            );
            if (best.discountType == "dinein") discountPer = best.discount.toString();
          }
        }
      }
      // Exactly one entry per day: an unmatched day used to be left out, and
      // with no match at all `dateList.first` threw.
      dateList.add(DateModel(date: Timestamp.fromDate(now), discountPer: discountPer));
    }
    selectedDate.value = dateList.first.date;

    timeSet(selectedDate.value);
    if (timeSlotList.isNotEmpty) {
      selectedTimeSlot.value = DateFormat('hh:mm a', 'en_US').format(timeSlotList[0].time!);
    }
  }

  void timeSet(Timestamp selectedDate) {
    timeSlotList.clear();

    for (
      DateTime time = Constant.stringToDate(vendorModel.value.openDineTime.toString(), fallback: '10:00 AM');
      time.isBefore(Constant.stringToDate(vendorModel.value.closeDineTime.toString(), fallback: '10:00 PM'));
      time = time.add(const Duration(minutes: 30))
    ) {
      final now = DateTime.parse(selectedDate.toDate().toString());
      var day = DateFormat('EEEE', 'en_US').format(now);
      var date = DateFormat('dd-MM-yyyy', 'en_US').format(now);

      if (vendorModel.value.specialDiscount?.isNotEmpty == true && vendorModel.value.specialDiscountEnable == true) {
        for (var element in vendorModel.value.specialDiscount!) {
          if (day == element.day.toString()) {
            if ((element.timeslot ?? const []).isNotEmpty) {
              for (var element in element.timeslot!) {
                final DateTime? start = _tryParseSlot(date, element.from);
                final DateTime? end = _tryParseSlot(date, element.to);
                if (element.discountType == "dinein" && start != null && end != null) {
                  var selected = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${DateFormat.Hm('en_US').format(time)}");

                  if (isCurrentDateInRangeDineIn(start, end, selected)) {
                    var contains = timeSlotList.where((element) => element.time == time);
                    if (contains.isNotEmpty) {
                      var index = timeSlotList.indexWhere((element) => element.time == time);
                      if (timeSlotList[index].discountPer == "0") {
                        timeSlotList.removeAt(index);
                        TimeModel model = TimeModel(time: time, discountPer: element.discount, discountType: element.type);
                        timeSlotList.insert(index == 0 ? 0 : index, model);
                      }
                    } else {
                      TimeModel model = TimeModel(time: time, discountPer: element.discount, discountType: element.type);
                      timeSlotList.add(model);
                    }
                  } else {
                    var contains = timeSlotList.where((element) => element.time == time);
                    if (contains.isEmpty) {
                      TimeModel model = TimeModel(time: time, discountPer: "0", discountType: "amount");
                      timeSlotList.add(model);
                    }
                  }
                } else {
                  TimeModel model = TimeModel(time: time, discountPer: "0", discountType: "amount");
                  timeSlotList.add(model);
                }
              }
            } else {
              TimeModel model = TimeModel(time: time, discountPer: "0", discountType: "amount");
              timeSlotList.add(model);
            }
          }
        }
      } else {
        TimeModel model = TimeModel(time: time, discountPer: "0", discountType: "amount");
        timeSlotList.add(model);
      }
    }
  }

  void animateSlider() {
    if (vendorModel.value.photos != null && vendorModel.value.photos!.isNotEmpty) {
      Timer.periodic(const Duration(seconds: 2), (Timer timer) {
        if (currentPage < vendorModel.value.photos!.length) {
          currentPage++;
        } else {
          currentPage.value = 0;
        }

        if (pageController.value.hasClients) {
          pageController.value.animateToPage(currentPage.value, duration: const Duration(milliseconds: 300), curve: Curves.easeIn);
        }
      });
    }
  }

  Rx<VendorModel> vendorModel = VendorModel().obs;

  Future<void> getArgument() async {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      vendorModel.value = argumentData['vendorModel'];
    }
    animateSlider();
    statusCheck();
    isLoading.value = false;
    await getFavouriteList();

    update();
  }

  Future<void> getFavouriteList() async {
    if (Constant.userModel != null) {
      await FireStoreUtils.getFavouriteRestaurant().then((value) {
        favouriteList.value = value;
      });
    }

    await FireStoreUtils.getVendorCuisines(vendorModel.value.id.toString()).then((value) {
      tags.value = value;
    });
    update();
  }

  RxBool isOpen = false.obs;

  void statusCheck() {
    // Its owner deleted their account (spec F30): it takes no order any more.
    if (vendorModel.value.ownerDeleted) return;
    final now = DateTime.now();
    var day = DateFormat('EEEE', 'en_US').format(now);
    var date = DateFormat('dd-MM-yyyy', 'en_US').format(now);
    for (var element in vendorModel.value.workingHours ?? <WorkingHours>[]) {
      if (day == element.day.toString()) {
        if ((element.timeslot ?? const []).isNotEmpty) {
          for (var element in element.timeslot!) {
            final DateTime? start = _tryParseSlot(date, element.from);
            final DateTime? end = _tryParseSlot(date, element.to);
            if (start != null && end != null && isCurrentDateInRange(start, end)) {
              isOpen.value = true;
            }
          }
        }
      }
    }
  }

  /// "dd-MM-yyyy HH:mm" for [date] and a stored "HH:mm" (or "hh:mm a") time;
  /// null when the stored time is missing or unreadable.
  DateTime? _tryParseSlot(String date, String? time) {
    final DateTime? t = Constant.tryStringToDate(time);
    if (t == null) return null;
    try {
      return DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${DateFormat('HH:mm', 'en_US').format(t)}");
    } catch (_) {
      return null;
    }
  }

  bool isCurrentDateInRangeDineIn(DateTime startDate, DateTime endDate, DateTime selected) {
    return selected.isAtSameMomentAs(startDate) || selected.isAtSameMomentAs(endDate) || selected.isAfter(startDate) && selected.isBefore(endDate);
  }

  bool isCurrentDateInRange(DateTime startDate, DateTime endDate) {
    final currentDate = DateTime.now();
    return currentDate.isAfter(startDate) && currentDate.isBefore(endDate);
  }
}

class DateModel {
  late Timestamp date;
  late String discountPer;

  DateModel({required this.date, required this.discountPer});
}

class TimeModel {
  DateTime? time;
  String? discountPer;
  String? discountType;

  TimeModel({required this.time, required this.discountPer, required this.discountType});
}
