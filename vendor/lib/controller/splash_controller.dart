import 'dart:async';
import 'dart:developer';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:get/get.dart';
import 'package:vendor/app/auth_screen/login_screen.dart';
import 'package:vendor/app/dash_board_screens/app_not_access_screen.dart';
import 'package:vendor/app/dash_board_screens/dash_board_screen.dart';
import 'package:vendor/utils/maintenance_mode.dart';
import 'package:vendor/utils/app_update.dart';
import 'package:vendor/app/update_required/update_required_screen.dart';
import 'package:vendor/app/on_boarding_screen.dart';
import 'package:vendor/app/subscription_plan_screen/subscription_plan_screen.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/email_verification.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/launch_session.dart';
import 'package:vendor/utils/notification_service.dart';
import 'package:vendor/utils/preferences.dart';

class SplashController extends GetxController {
  static const Duration _retryDelay = Duration(seconds: 5);

  /// Shown instead of the logo while the app cannot open without a
  /// connection; the app keeps trying by itself.
  bool offline = false;

  /// Why, when it is known.
  Object? error;

  /// A try is running.
  bool get redirecting => _redirecting;
  bool _redirecting = false;
  Timer? _retry;

  @override
  void onInit() {
    Timer(const Duration(seconds: 3), () => redirectScreen());
    super.onInit();
  }

  /// A read that failed says nothing about the account, so it never signs
  /// anyone out: the session stays and the app tries again.
  Future<void> redirectScreen() async {
    if (_redirecting) return;
    _redirecting = true;
    _retry?.cancel();
    if (offline) update();
    try {
      await _redirect();
    } catch (e) {
      log("Splash redirect failed: $e");
      if (!LaunchSession.keepsSession(e)) {
        await _toLogin();
        return;
      }
      offline = true;
      error = e;
      update();
      if (!isClosed) _retry = Timer(_retryDelay, () => redirectScreen());
    } finally {
      _redirecting = false;
      if (offline && !isClosed) update();
    }
  }

  Future<void> _toLogin() async {
    await FirebaseAuth.instance.signOut();
    Get.offAll(const LoginScreen());
  }

  Future<void> _redirect() async {
    // Closed by the admin: the maintenance screen covers this one until it is
    // over (spec F28).
    await MaintenanceMode.passed();
    // Client point 81: a newer version in the store is installed first (on
    // Android, Play's update has just been offered); also asked again when
    // the app comes back to the front hours later.
    if (Constant.appVersion.isEmpty) Constant.appVersion = await AppUpdate.installedLabel();
    if (await AppUpdate.atStart() == UpdateNeed.required) {
      Get.offAll(const UpdateRequiredScreen());
      return;
    }
    AppUpdate.watch(() => Get.offAll(const UpdateRequiredScreen()));
    if (Preferences.getBoolean(Preferences.isFinishOnBoardingKey) == false) {
      Get.offAll(const OnboardingScreen());
    } else {
      final String uid = FirebaseAuth.instance.currentUser?.uid ?? '';
      if (uid.isNotEmpty) {
        // Throws when it could not be read (redirectScreen tries again).
        await FireStoreUtils.getUserProfile(uid).then((value) async {
          if (value != null) {
            Constant.userModel = value;
            final User? me = FirebaseAuth.instance.currentUser;
            if (Constant.userModel?.role == Constant.userRoleVendor && me != null && value.emailVerificationRequired && !await EmailVerification.confirmedNow(me)) {
              // Spec F39 (3.3): kept signed in before the e-mail was confirmed.
              await FirebaseAuth.instance.signOut();
              Get.offAll(const LoginScreen());
              ShowToastDialog.showToast(EmailVerification.notConfirmed.trParams({'email': me.email ?? value.email ?? ''}));
            } else if (Constant.userModel?.role == Constant.userRoleVendor) {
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

                if ((value.sectionId ?? '').isNotEmpty) {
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
                // From the server: a copy in the cache may say "missing" offline.
                // Throws when it could not be read (redirectScreen tries again).
                final String storeId = (value.vendorID ?? '').trim();
                final Map<String, dynamic>? store = storeId.isEmpty ? null : (await FireStoreUtils.fireStore.collection(CollectionName.vendors).doc(storeId).get(const GetOptions(source: Source.server))).data();
                if (store == null) {
                  // The store is gone: there is nothing to open (it threw here).
                  await _toLogin();
                  ShowToastDialog.showToast("Your store is no longer available.".tr);
                  return;
                }
                final VendorModel vendor = VendorModel.fromJson(store);
                bool isPlanExpire = false;
                if (vendor.subscriptionPlan?.id != null) {
                  if (vendor.subscriptionExpiryDate == null) {
                    if (vendor.subscriptionPlan?.expiryDay == '-1') {
                      isPlanExpire = false;
                    } else {
                      isPlanExpire = true;
                    }
                  } else {
                    DateTime expiryDate = vendor.subscriptionExpiryDate!.toDate();
                    isPlanExpire = expiryDate.isBefore(DateTime.now());
                  }
                } else {
                  isPlanExpire = true;
                }

                if ((value.sectionId ?? '').isNotEmpty) {
                  await FireStoreUtils.getSectionById(value.sectionId.toString()).then((value) {
                    if (value != null) {
                      Constant.selectedSection = value;
                    }
                  });
                }

                if (vendor.subscriptionPlanId == null || isPlanExpire == true) {
                  if ((vendor.sectionId ?? '').isEmpty && Constant.isSubscriptionModelApplied == false) {
                    Get.offAll(const DashBoardScreen());
                  } else {
                    // No plan: it stayed on the splash screen for ever.
                    Get.offAll(const AppNotAccessScreen());
                  }
                } else if (vendor.subscriptionPlan?.features?.ownerMobileApp == true) {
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
