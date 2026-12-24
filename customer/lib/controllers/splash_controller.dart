import 'dart:async';
import 'dart:developer';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/utils/app_update.dart';
import 'package:customer/screen_ui/update_required/update_required_screen.dart';
import 'package:customer/screen_ui/service_home_screen/service_list_screen.dart';
import 'package:customer/utils/email_verification.dart';
import 'package:customer/utils/launch_session.dart';
import 'package:customer/utils/push_token_sync.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/wholesale_entitlement.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import '../screen_ui/auth_screens/login_screen.dart';
import '../screen_ui/location_enable_screens/location_permission_screen.dart';
import '../screen_ui/on_boarding_screen/on_boarding_screen.dart';
import '../service/fire_store_utils.dart';
import '../service/verified_self.dart';
import '../themes/show_toast_dialog.dart';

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
    VerifiedSelf.stop();
    await FirebaseAuth.instance.signOut();
    Get.offAll(const LoginScreen());
  }

  Future<void> _redirect() async {
    // A saved sign-in Firebase no longer accepts would hold every read below
    // forever (they wait for a token that never comes): sign in again. Offline
    // or slow, the app goes on as before.
    final User? user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        await user.getIdToken().timeout(const Duration(seconds: 10));
      } on FirebaseAuthException catch (e) {
        if (LaunchSession.signInRefused(e)) {
          log("Splash: sign-in refused (${e.code})");
          await _toLogin();
          return;
        }
      } on TimeoutException catch (_) {}
    }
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
        await FireStoreUtils.launchProfile(uid).then((value) async {
          if (value != null) {
            UserModel userModel = value;
            if (userModel.role == Constant.userRoleCustomer) {
              final User? me = FirebaseAuth.instance.currentUser;
              if (me != null && userModel.emailVerificationRequired && !await EmailVerification.confirmedNow(me)) {
                // Spec F39 (3.3): kept signed in by an older version before
                // the e-mail was confirmed.
                await _toLogin();
                ShowToastDialog.showToast(EmailVerification.notConfirmed.trParams({'email': me.email ?? userModel.email ?? ''}));
              } else if (userModel.active == true) {
                // Bounded: offline the write waits in its queue and must not hold the home back.
                await FireStoreUtils.updateUser(userModel).timeout(const Duration(seconds: 8), onTimeout: () => false);
                // This device's token, field-level (never '' over a good one).
                unawaited(PushTokenSync.syncForCurrentUser());
                VerifiedSelf.start(uid);
                // Whether wholesale applies at all (WEB spec §19): looked up
                // ONCE and awaited here, so no listing renders on a guess.
                // Every failure path answers "retail".
                await WholesaleEntitlement.load(force: true);
                if (userModel.shippingAddress != null && userModel.shippingAddress!.isNotEmpty) {
                  if (userModel.shippingAddress!.where((element) => element.isDefault == true).isNotEmpty) {
                    Constant.selectedLocation = userModel.shippingAddress!.where((element) => element.isDefault == true).single;
                  } else {
                    Constant.selectedLocation = userModel.shippingAddress!.first;
                  }
                  // A delivery-code push that launched the app opens its
                  // order once the home is up (ServiceListController.onReady).
                  Get.offAll(const ServiceListScreen());
                } else {
                  // No address yet: a held delivery-code push waits until the
                  // customer has set one and reached the home.
                  Get.offAll(const LocationPermissionScreen());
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
