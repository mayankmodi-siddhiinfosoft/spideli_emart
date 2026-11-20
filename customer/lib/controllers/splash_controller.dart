import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/language_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/maintenance_mode_screen/maintenance_mode_screen.dart';
import 'package:customer/screen_ui/service_home_screen/service_list_screen.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/themes/show_toast_dialog.dart';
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

class SplashController extends GetxController {
  static const Duration _retryDelay = Duration(seconds: 5);
  bool _offlineToastShown = false;

  @override
  void onInit() {
    Timer(const Duration(seconds: 3), () => redirectScreen());
    super.onInit();
  }

  Future<void> getLanguage() async {
    final jsonString = Preferences.getString(Preferences.languageCodeKey);
    if (jsonString != '' && jsonString.isNotEmpty) {
      final Map<String, dynamic> jsonData = jsonDecode(jsonString);
      final model = LanguageModel.fromJson(jsonData);
      LocalizationService().changeLocale(model.slug!);
    } else {
      LocalizationService().changeLocale('en');
    }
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
    VerifiedSelf.stop();
    await FirebaseAuth.instance.signOut();
    Get.offAll(const LoginScreen());
  }

  Future<void> _redirect() async {
    getLanguage();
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
    if (await FireStoreUtils.isMaintenanceMode() == true) {
      Get.offAll(() => MaintenanceModeScreen());
      return;
    } else {
      if (Preferences.getBoolean(Preferences.isFinishOnBoardingKey) == false) {
        Get.offAll(const OnboardingScreen());
      } else {
        final String uid = FirebaseAuth.instance.currentUser?.uid ?? '';
        if (uid.isNotEmpty) {
          await FireStoreUtils.launchProfile(uid).then((value) async {
            if (value != null) {
              UserModel userModel = value;
              if (userModel.role == Constant.userRoleCustomer) {
                if (userModel.active == true) {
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
}
