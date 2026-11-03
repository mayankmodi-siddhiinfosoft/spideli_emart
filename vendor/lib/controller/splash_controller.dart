import 'dart:async';
import 'dart:developer';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import 'package:vendor/app/auth_screen/login_screen.dart';
import 'package:vendor/app/dash_board_screens/app_not_access_screen.dart';
import 'package:vendor/app/dash_board_screens/dash_board_screen.dart';
import 'package:vendor/app/maintenance_mode_screen/maintenance_mode_screen.dart';
import 'package:vendor/app/on_boarding_screen.dart';
import 'package:vendor/app/subscription_plan_screen/subscription_plan_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/launch_session.dart';
import 'package:vendor/utils/notification_service.dart';
import 'package:vendor/utils/preferences.dart';

class SplashController extends GetxController {
  static const Duration _retryDelay = Duration(seconds: 5);
  bool _offlineToastShown = false;

  @override
  void onInit() {
    Timer(const Duration(seconds: 3), () => redirectScreen());
    super.onInit();
  }

  /// A read that failed says nothing about the account, so it never signs
  /// anyone out: the session stays and the app tries again.
  Future<void> redirectScreen() async {
    try {
      await _redirect();
    } catch (e) {
      log("Splash redirect failed: $e");
      if (!LaunchSession.keepsSession(e)) {
        await _toLogin();
        return;
      }
      if (!_offlineToastShown) {
        _offlineToastShown = true;
        ShowToastDialog.showToast("No internet connection. Please check your connection and try again.".tr);
      }
      if (!isClosed) Timer(_retryDelay, () => redirectScreen());
    }
  }

  Future<void> _toLogin() async {
    await FirebaseAuth.instance.signOut();
    Get.offAll(const LoginScreen());
  }

  Future<void> _redirect() async {
    if (await FireStoreUtils.isMaintenanceMode() == true) {
      Get.offAll(() => MaintenanceModeScreen());
      return;
    } else {
      if (Preferences.getBoolean(Preferences.isFinishOnBoardingKey) == false) {
        Get.offAll(const OnboardingScreen());
      } else {
        final String uid = FirebaseAuth.instance.currentUser?.uid ?? '';
        if (uid.isNotEmpty) {
          // Throws when it could not be read (redirectScreen tries again).
          await FireStoreUtils.getUserProfile(uid).then((value) async {
            if (value != null) {
              Constant.userModel = value;
              if (Constant.userModel?.role == Constant.userRoleVendor) {
                if (Constant.userModel?.active == true) {
                  // The token is saved field by field and never as '' (it used to be
                  // written here as '' on iOS, before the APNs token existed).
                  unawaited(NotificationService.syncToken());
                  // Bounded: offline the write waits in its queue and must not hold the dashboard back.
                  await FireStoreUtils.updateUser(Constant.userModel!).timeout(const Duration(seconds: 8), onTimeout: () => false);
                  // VendorModel? vendor = await FireStoreUtils.getVendorById(Constant.userModel!.vendorID!);
                  bool isPlanExpire = false;

                  if (Constant.userModel?.subscriptionPlan?.id != null) {
                    if (Constant.userModel?.subscriptionExpiryDate == null) {
                      if (Constant.userModel?.subscriptionPlan?.expiryDay == '-1') {
                        isPlanExpire = false;
                      } else {
                        isPlanExpire = true;
                      }
                    } else {
                      DateTime expiryDate = Constant.userModel!.subscriptionExpiryDate!.toDate();
                      isPlanExpire = expiryDate.isBefore(DateTime.now());
                    }
                  } else {
                    isPlanExpire = true;
                  }

                  if (value.sectionId != null || value.sectionId!.isNotEmpty) {
                    await FireStoreUtils.getSectionById(value.sectionId.toString()).then((value) {
                      if (value != null) {
                        Constant.selectedSection = value;
                      }
                    });
                  }

                  if (Constant.userModel?.subscriptionPlanId == null || isPlanExpire == true) {
                    if (Constant.userModel!.sectionId!.isEmpty && Constant.isSubscriptionModelApplied == false) {
                      Get.offAll(const DashBoardScreen());
                    } else {
                      Get.offAll(const SubscriptionPlanScreen());
                    }
                  } else if (Constant.userModel!.subscriptionPlan?.features?.ownerMobileApp == true) {
                    Get.offAll(const DashBoardScreen());
                  } else {
                    Get.offAll(const AppNotAccessScreen());
                  }
                } else {
                  await _toLogin();
                }
              } else if (Constant.userModel?.role == Constant.userRoleEmployee) {
                if (Constant.userModel?.active == true) {
                  // The token is saved field by field and never as '' (it used to be
                  // written here as '' on iOS, before the APNs token existed).
                  unawaited(NotificationService.syncToken());
                  // Bounded: offline the write waits in its queue and must not hold the dashboard back.
                  await FireStoreUtils.updateUser(Constant.userModel!).timeout(const Duration(seconds: 8), onTimeout: () => false);
                  VendorModel? vendor = await FireStoreUtils.getVendorById(Constant.userModel!.vendorID!);
                  bool isPlanExpire = false;
                  if (vendor?.subscriptionPlan?.id != null) {
                    if (vendor?.subscriptionExpiryDate == null) {
                      if (vendor?.subscriptionPlan?.expiryDay == '-1') {
                        isPlanExpire = false;
                      } else {
                        isPlanExpire = true;
                      }
                    } else {
                      DateTime expiryDate = vendor!.subscriptionExpiryDate!.toDate();
                      isPlanExpire = expiryDate.isBefore(DateTime.now());
                    }
                  } else {
                    isPlanExpire = true;
                  }

                  if (value.sectionId != null || value.sectionId!.isNotEmpty) {
                    await FireStoreUtils.getSectionById(value.sectionId.toString()).then((value) {
                      if (value != null) {
                        Constant.selectedSection = value;
                      }
                    });
                  }

                  if (vendor?.subscriptionPlanId == null || isPlanExpire == true) {
                    if (vendor!.sectionId!.isEmpty && Constant.isSubscriptionModelApplied == false) {
                      Get.offAll(const DashBoardScreen());
                    }
                  } else if (vendor!.subscriptionPlan?.features?.ownerMobileApp == true) {
                    Get.offAll(const DashBoardScreen());
                  } else {
                    Get.offAll(const AppNotAccessScreen());
                  }
                } else {
                  await _toLogin();
                }
              } else {
                await _toLogin();
              }
            } else {
              await _toLogin();
            }
          });
        } else {
          await _toLogin();
        }
      }
    }
  }
}
