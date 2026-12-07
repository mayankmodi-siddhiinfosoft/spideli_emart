import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/user.dart';

import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/controller/verification_controller.dart';
import 'package:spideliworker/ui/booking_list/booking_list.dart';
import 'package:spideliworker/ui/documents/documents_screen.dart';
import 'package:spideliworker/ui/profile/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:spideliworker/utils/background_delivery.dart';

class DashBoardController extends GetxController {
  @override
  void onReady() {
    super.onReady();
    // Xiaomi & co.: explain Autostart once, or a closed app gets no push.
    BackgroundDelivery.maybePrompt();
  }

  RxBool isLoading = true.obs;

  RxInt selectedIndex = 0.obs;

  RxList pageList = [
    const BookingListScreen(),
    const DocumentsScreen(),
    ProfileScreen(),
  ].obs;

  PageController pageController = PageController(
    initialPage: 0,
  );

  void onItemTapped(int index) {
    selectedIndex.value = index;
    pageController.animateToPage(index, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  Rx<User> user = User().obs;
  RxString userId = ''.obs;

  @override
  void onInit() {
    // Verification status + worker region, read by Jobs / Documents / Profile.
    VerificationController.ensure();
    getData();
    super.onInit();
  }

  @override
  void onClose() {
    Get.delete<VerificationController>(force: true);
    super.onClose();
  }

  void getData() {
    FireStoreUtils.getWorkerCurrentUser(MyAppState.currentUser!.id.toString()).then((value) {
      // None: deleted by the provider ([VerificationController] signs out).
      if (value != null) MyAppState.currentUser = value;
    });

    isLoading.value = false;
    FireStoreUtils.getPlaceHolderImage();
    // No notification-permission request here: it is asked once per launch
    // by NotificationService.initInfo (MyAppState.notificationInit). A second
    // request here (it is NOT a no-op on Android 13+) raised a second dialog
    // and "A request for permissions is already running".
  }
}

class DrawerItem {
  String title;
  String icon;

  DrawerItem(this.title, this.icon);
}
