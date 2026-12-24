import 'dart:async';
import 'dart:developer';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/notification_service.dart';
import 'package:spideliprovider/services/preferences.dart';
import 'package:spideliprovider/ui/dashboard/dashboard_screen.dart';
import 'package:spideliprovider/utils/email_verification.dart';
import 'package:spideliprovider/utils/maintenance_mode.dart';
import 'package:spideliprovider/utils/app_update.dart';
import 'package:spideliprovider/ui/update_required/update_required_screen.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/ui/on_boarding_screen.dart';
import 'package:spideliprovider/ui/subscription_plan_screen/app_not_access_screen.dart';
import 'package:spideliprovider/ui/subscription_plan_screen/subscription_plan_screen.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:spideliprovider/ui/auth/auth_screen.dart';
import 'package:get/get.dart';

class SplashController extends GetxController {
  @override
  void onInit() {
    Timer(const Duration(seconds: 3), () => redirectScreen());
    super.onInit();
  }

  /// Retries after a failure instead of leaving the splash spinner up for
  /// ever: an unreachable Firestore (no network, DNS failing) used to throw
  /// out of the redirect, and nothing ever moved on.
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

  Future<void> redirectScreen() async {
    if (_redirecting) return;
    _redirecting = true;
    _retry?.cancel();
    if (offline) update();
    try {
      await _redirect();
    } catch (e) {
      log("Splash redirect failed, retrying in ${_retryDelay.inSeconds}s: $e");
      offline = true;
      error = e;
      update();
      if (!isClosed) _retry = Timer(_retryDelay, () => redirectScreen());
    } finally {
      _redirecting = false;
      if (offline && !isClosed) update();
    }
  }

  Future<void> _redirect() async {
    // Closed by the admin: the maintenance screen covers this one until it is
    // over (spec F28).
    await MaintenanceMode.passed();
    // Client point 81: a newer version in the store is installed first (on
    // Android, Play's update has just been offered); also asked again when
    // the app comes back to the front hours later.
    if (appVersion.isEmpty) appVersion = await AppUpdate.installedLabel();
    if (await AppUpdate.atStart() == UpdateNeed.required) {
      Get.offAll(const UpdateRequiredScreen());
      return;
    }
    AppUpdate.watch(() => Get.offAll(const UpdateRequiredScreen()));
    if (Preferences.getBoolean(Preferences.isFinishOnBoardingKey) == false) {
      Get.offAll(const OnBoardingScreen());
    } else {
      auth.User? firebaseUser = auth.FirebaseAuth.instance.currentUser;
      if (firebaseUser != null) {
        User? user = await FireStoreUtils.getCurrentUser(firebaseUser.uid);

        if (user != null && user.role == USER_ROLE_PROVIDER && user.emailVerificationRequired && !await EmailVerification.confirmedNow(firebaseUser)) {
          // Spec F39 (3.3): kept signed in before the e-mail was confirmed.
          await auth.FirebaseAuth.instance.signOut();
          Get.offAll(AuthScreen());
          ShowToastDialog.showToast(EmailVerification.notConfirmed.trParams({'email': firebaseUser.email ?? user.email}));
        } else if (user != null && user.role == USER_ROLE_PROVIDER) {
          if (user.active == true) {
            user.active = true;
            user.role = USER_ROLE_PROVIDER;
            // `value!` threw when FCM had no token yet (iOS, before the APNS
            // token arrives). The shared helper also registers the
            // `onTokenRefresh` write, so the stored token stays current. Not
            // awaited: on iOS it can wait seconds for the APNs token, and the
            // splash must not.
            unawaited(NotificationService.syncTokenToUserDoc());
            MyAppState.currentUser = user;
            if (MyAppState.currentUser!.sectionId.isNotEmpty) {
              await FireStoreUtils.getSectionsById(MyAppState.currentUser!.sectionId).then(
                (value) {
                  if (value != null) {
                    selectedSectionModel = value;
                  }
                },
              );
            }

            if ((isSubscriptionModelApplied == true || selectedSectionModel?.adminCommision?.enable == true) &&
                MyAppState.currentUser?.sectionId.isNotEmpty == true &&
                MyAppState.currentUser?.subscriptionPlanId == null) {
              Get.offAll(const SubscriptionPlanScreen(), arguments: {"isShowAppBar": false, "isDropdownDisable": MyAppState.currentUser?.sectionId.isEmpty == true ? false : true});
            } else if ((MyAppState.currentUser?.sectionId == null || MyAppState.currentUser?.sectionId == '' || MyAppState.currentUser?.subscriptionPlanId == null) &&
                isSubscriptionModelApplied == false) {
              Get.offAll(const DashBoardScreen(), arguments: {'user': MyAppState.currentUser});
            } else if (user.subscriptionPlanId == null || isExpire(user) == true) {
              if ((selectedSectionModel?.adminCommision?.enable == false || selectedSectionModel?.id == null) && isSubscriptionModelApplied == false) {
                Get.offAll(const DashBoardScreen(), arguments: {'user': user});
              } else {
                Get.offAll(const SubscriptionPlanScreen(), arguments: {"isShowAppBar": false, "isDropdownDisable": MyAppState.currentUser?.sectionId.isEmpty == true ? false : true});
              }
            } else if (user.subscriptionPlan?.features?.ownerMobileApp == true && isExpire(user) == false) {
              Get.offAll(const DashBoardScreen(), arguments: {'user': user});
            } else {
              Get.offAll(const AppNotAccessScreen());
            }
          } else {
            user.lastOnlineTimestamp = Timestamp.now();
            // Only while the stored token is still this device's (field-level).
            await NotificationService.clearTokenOnSignOut(user.id);

            MyAppState.currentUser = null;
            Get.offAll(AuthScreen());
          }
        } else {
          Get.offAll(AuthScreen());
        }
      } else {
        Get.offAll(AuthScreen());
      }
    }
  }
}
