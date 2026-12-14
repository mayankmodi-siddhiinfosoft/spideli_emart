import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/themes/theme_controller.dart';
import 'package:driver/utils/background_delivery.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/preferences.dart';
import 'package:driver/utils/region_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';

/// The drawer pages of the Real Estate owner mode
/// ([RealEstateOwnerDashboardScreen]).
abstract final class ReOwnerPage {
  static const int home = 0;
  static const int properties = 1;
  static const int requests = 2;
  static const int documents = 3;
  static const int regionAndAddress = 4;
  static const int language = 5;
  static const int terms = 6;
  static const int privacy = 7;
  static const int changePassword = 8;

  /// Spideli Real Estate, phase 2 (RE4, RE5, RE5b, RE6, RE9).
  static const int agencies = 9;
  static const int leases = 10;
  static const int repairs = 11;
  static const int projects = 12;
  static const int statements = 13;
}

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 5): the owner
/// mode's shell. Follows `users/{uid}` (as the company owner's dashboard:
/// the session ends when the account is gone, the region's currency is
/// applied), the drawer page and the theme.
class RealEstateOwnerController extends GetxController {
  RxInt drawerIndex = ReOwnerPage.home.obs;
  Rx<UserModel> userModel = UserModel().obs;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;

  @override
  void onInit() {
    getUser();
    getTheme();
    super.onInit();
  }

  @override
  void onReady() {
    super.onReady();
    // Xiaomi & co.: explain Autostart once, or a closed app gets no push.
    BackgroundDelivery.maybePrompt();
  }

  Future<void> getUser() async {
    final String? uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    await _userSub?.cancel();
    _userSub = FireStoreUtils.fireStore.collection(CollectionName.users).doc(uid).snapshots().listen((event) {
      if (DriverSessions.endIfGone(event)) return;
      if (event.exists) {
        userModel.value = UserModel.fromJson(event.data()!);
        Constant.userModel = UserModel.fromJson(event.data()!);
        RegionService.applyDriver(Constant.userModel);
      }
    });
  }

  /// Stops the `users/{uid}` listener (`DriverSessions.stopAll`; also on close).
  Future<void> stopSession() async {
    await _userSub?.cancel();
    _userSub = null;
  }

  @override
  void onClose() {
    _userSub?.cancel();
    super.onClose();
  }

  RxBool isDarkModeSwitch = false.obs;

  void getTheme() {
    isDarkModeSwitch.value = Preferences.getBoolean(Preferences.themKey);
  }

  void toggleDarkMode(bool value) {
    isDarkModeSwitch.value = value;
    Preferences.setBoolean(Preferences.themKey, value);
    if (Get.isRegistered<ThemeController>()) Get.find<ThemeController>().isDark.value = value;
  }
}
