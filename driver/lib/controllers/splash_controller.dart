import 'dart:async';

import 'package:driver/app/auth_screen/login_screen.dart';
import 'package:driver/app/on_boarding_screen.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/services/driver_sign_in.dart';
import 'package:driver/utils/maintenance_mode.dart';
import 'package:driver/utils/app_update.dart';
import 'package:driver/app/update_required/update_required_screen.dart';
import 'package:driver/utils/notification_service.dart';
import 'package:driver/utils/preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';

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

  Future<void> redirectScreen() async {
    if (_redirecting) return;
    _redirecting = true;
    _retry?.cancel();
    if (offline) update();
    bool routed = true;
    try {
      routed = await _redirect();
    } finally {
      _redirecting = false;
      if (offline && !isClosed) update();
      // A notification tap that opened the app is handled after this
      // navigation, or this navigation would replace the screen it opened.
      if (routed) NotificationService.onAppRouted();
    }
    if (!routed && !isClosed) _retry = Timer(_retryDelay, () => redirectScreen());
  }

  /// False when nothing opened yet: the profile could not be read, and the
  /// driver stays signed in while the app tries again.
  Future<bool> _redirect() async {
    // Closed by the admin: the maintenance screen covers this one until it is
    // over (spec F28). Without a connection the app goes on with the last
    // setting known: a driver in a dead zone must get back to the trip.
    await MaintenanceMode.passed(offlineOk: true, limit: const Duration(seconds: 6));
    // Client point 81: a newer version in the store is installed first (on
    // Android, Play's update has just been offered); also asked again when
    // the app comes back to the front hours later.
    if (Constant.appVersion.isEmpty) Constant.appVersion = await AppUpdate.installedLabel();
    if (await AppUpdate.atStart() == UpdateNeed.required) {
      Get.offAll(const UpdateRequiredScreen());
      return true;
    }
    AppUpdate.watch(() => Get.offAll(const UpdateRequiredScreen()));
    if (Preferences.getBoolean(Preferences.isFinishOnBoardingKey) == false) {
      Get.offAll(const OnboardingScreen());
      return true;
    }
    final String uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (uid.isEmpty) {
      Get.offAll(const LoginScreen());
      return true;
    }
    // The same path as every sign-in (token and topics included). It never
    // throws: a profile that is missing, not a driver's, not approved or
    // unreadable goes back to login. A profile that failed to parse used to
    // leave this screen up for ever.
    final AccountResult result = await DriverSignIn.open(uid, atLaunch: true);
    if (result.outcome == AccountOutcome.opened) return true;
    if (result.outcome == AccountOutcome.unreachable) {
      offline = true;
      update();
      return false;
    }
    if (result.outcome == AccountOutcome.missing) await DriverSignIn.signOutQuietly(clearStoredToken: false);
    Get.offAll(const LoginScreen());
    if (result.outcome == AccountOutcome.inactive && result.message != null) {
      ShowToastDialog.showToast(result.message!.tr);
    }
    return true;
  }
}
