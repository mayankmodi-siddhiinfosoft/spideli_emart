import 'dart:async';
import 'dart:developer';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import 'package:vendor/app/auth_screen/login_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/controller/home_controller.dart';
import 'package:vendor/models/tax_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/theme_controller.dart';
import 'package:vendor/utils/account_reauth.dart';
import 'package:vendor/utils/account_removal.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/notification_service.dart';
import 'package:vendor/utils/panel_login.dart';
import 'package:vendor/utils/preferences.dart';

class ProfileController extends GetxController {
  RxBool isLoading = true.obs;

  Rx<UserModel> userModel = UserModel().obs;

  @override
  void onInit() {
    // TODO: implement onInit
    print("ProfileController onInit");
    print(Constant.selectedSection!.toJson());
    getUserProfile();
    getTheme();
    super.onInit();
  }

  Future<void> getUserProfile({Map<String, dynamic>? location}) async {
    await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then((value) {
      if (value != null) {
        userModel.value = value;
        Constant.userModel = userModel.value;
      }
    });

    if (location != null) {
      await getProductTax(latitude: location['lat'], longitude: location['lng'], sectionId: Constant.selectedSection!.id.toString());
    }
    isLoading.value = false;
  }

  Future<void> getProductTax({required double latitude, required double longitude, required String sectionId}) async {
    await FireStoreUtils.getTaxList(latitude, longitude, sectionId).then((value) {
      if (value != null) {
        Constant.taxProductList = value.where((TaxModel taxModel) => taxModel.scope == "product" && taxModel.enable == true).toList();
        log("getProductTax :: ${Constant.taxProductList?.length}");
      }
    });
  }

  RxString isDarkMode = "Light".obs;
  RxBool isDarkModeSwitch = false.obs;

  void getTheme() {
    bool isDark = Preferences.getBoolean(Preferences.themKey);
    isDarkMode.value = isDark ? "Dark" : "Light";
    isDarkModeSwitch.value = isDark;
    isLoading.value = false;
  }

  void toggleDarkMode(bool value) {
    isDarkModeSwitch.value = value;
    isDarkMode.value = value ? "Dark" : "Light";
    Preferences.setBoolean(Preferences.themKey, value);
    // Update ThemeController for instant app theme change
    if (Get.isRegistered<ThemeController>()) {
      final themeController = Get.find<ThemeController>();
      themeController.isDark.value = value;
    }
  }

  /// "Delete account" is offered to the store's owner only: an employee's is
  /// deleted by the owner (spec F30; the website refuses the others anyway).
  static bool canDeleteAccount(UserModel? user) => user?.role == Constant.userRoleVendor;

  /// Deletes the signed-in owner's account. The website does it, after its
  /// checks: nothing of the account, the store or its history is deleted here.
  Future<void> deleteAccount() async {
    final String uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (uid.isEmpty || !canDeleteAccount(Constant.userModel)) return;
    await AccountRemovalFlow.own(
      reauth: AccountReauth.confirm,
      // The closed stores would keep this phone's token; given back by [kept].
      before: () async {
        ShowToastDialog.showLoader("Please wait...");
        try {
          await NotificationService.clearTokenOnSignOut().timeout(const Duration(seconds: 5));
        } catch (e) {
          log("account removal: $e");
        }
      },
      kept: () async => unawaited(NotificationService.syncToken()),
      done: () async {
        // No token: the panel checks that the profile is gone. Never waited
        // for, so the phone is signed out at once.
        unawaited(PanelLogin.remove(uid));
        try {
          await HomeController.stopOrderAlerts();
        } catch (e) {
          log("account removal: $e");
        }
        Constant.userModel = null;
        await FirebaseAuth.instance.signOut();
        Get.offAll(const LoginScreen());
      },
    );
  }
}
