import 'dart:async';
import 'dart:developer';

import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/notification_service.dart';
import 'package:spideliworker/services/preferences.dart';
import 'package:spideliworker/ui/dashboard/dashboard_screen.dart';
import 'package:spideliworker/ui/login/login_screen.dart';
import 'package:spideliworker/utils/maintenance_mode.dart';
import 'package:spideliworker/utils/app_update.dart';
import 'package:spideliworker/ui/update_required/update_required_screen.dart';
import 'package:spideliworker/ui/on_boarding_screen.dart';
import 'package:spideliworker/utils/profile_gone.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException, GetOptions, Source;
import 'package:spideliworker/constant/constants.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:get/get.dart';
import 'package:spideliworker/utils/account_marks.dart';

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
        User? user;
        try {
          user = await FireStoreUtils.getWorkerCurrentUser(firebaseUser.uid);
        } on FirebaseException catch (e) {
          // Refused because the sign-in is gone too, not a lost connection.
          if (!const ['permission-denied', 'unauthenticated'].contains(e.code) || await ProfileGone.signInGone() != true) rethrow;
        }

        if (user != null) {
          if (user.active == true) {
            user.active = true;
            // Not awaited: on iOS getting the token waits for the APNs token
            // (up to ~10 s) and must not hold the dashboard back. It shares
            // the launch's sync started in main.dart, and never throws.
            unawaited(NotificationService.syncTokenToUserDoc());
            MyAppState.currentUser = user;
            Get.offAll(const DashBoardScreen(), arguments: {'user': user});
            // A push tapped while the app was killed opens now, on top of
            // the dashboard (opening it earlier, it was replaced by it).
            NotificationService.openPendingTap();
          } else {
            // Only this device's token, and only the fcmToken field.
            await NotificationService.clearTokenOnSignOut();
            await auth.FirebaseAuth.instance.signOut();
            MyAppState.currentUser = null;
            AccountMarks.reset();
            Get.offAll(const LoginScreen());
          }
        } else {
          // Deleted by the provider (spec F30), as the server says: a read
          // from the cache offline is no answer, so the splash tries again.
          final bool gone = !(await FireStoreUtils.firestore.collection(WORKERS).doc(firebaseUser.uid).get(const GetOptions(source: Source.server))).exists;
          if (!gone) throw StateError('worker profile not read');
          await ProfileGone.leave(tell: false);
        }
      } else {
        Get.offAll(const LoginScreen());
      }
    }
  }
}
