import 'package:customer/constant/constant.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/themes/custom_dialog_box.dart';
import 'package:customer/utils/account_removal.dart';
import 'package:customer/utils/push_token_sync.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:share_plus/share_plus.dart';

/// The account actions of the profile screens - the app's Profile tab and
/// Spideli Finance's Profile tab run the same code, so both behave alike.
abstract final class ProfileActions {
  /// Shares the store links of the app.
  static void shareApp() {
    SharePlus.instance.share(
      ShareParams(
        text:
            '${'Check out spideli, the ultimate all-in-one multi-vendor eBusiness platform.'.tr} \n\n${'Google Play:'.tr} ${Constant.googlePlayLink} \n\n${'App Store:'.tr} ${Constant.appStoreLink}',
        subject: 'Look what I made!'.tr,
      ),
    );
  }

  /// Asks the store for the in-app rating sheet.
  static void rateApp() => InAppReview.instance.requestReview();

  /// Asks first, then signs out on this phone and opens the login screen.
  static void confirmLogout(BuildContext context) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return CustomDialogBox(
          title: "Log out".tr,
          descriptions: "Are you sure you want to log out? You will need to enter your credentials to log back in.".tr,
          positiveString: "Log out".tr,
          negativeString: "Cancel".tr,
          positiveClick: _signOutToLogin,
          negativeClick: () {
            Get.back();
          },
          img: Image.asset('assets/images/ic_logout.gif', height: 50, width: 50),
        );
      },
    );
  }

  /// Signs out on this phone and opens the login screen.
  static Future<void> _signOutToLogin() async {
    // Clears users/{uid}.fcmToken only while it is still this phone's token
    // (field-level). A whole-user save with '' wiped the token of a phone the
    // customer had signed in on since.
    await PushTokenSync.clearOnSignOut();
    Constant.userModel = null;
    VerifiedSelf.stop();
    await FirebaseAuth.instance.signOut();
    Get.offAll(const LoginScreen());
  }

  /// Deletes the customer's account (spec F30): the website checks, deletes
  /// and answers; the app signs in again first when it asks for it - always
  /// anew, whatever the age of the sign-in.
  static Future<void> deleteAccount() => AccountRemovalFlow.own(
    reauth: () => FinanceReauth.confirm(force: true),
    done: _accountDeleted,
  );

  /// The account is gone: nothing of it stays signed in on this phone, and
  /// nothing writes to its profile any more (so no
  /// [PushTokenSync.clearOnSignOut] either).
  static Future<void> _accountDeleted() async {
    PushTokenSync.stop();
    Constant.userModel = null;
    VerifiedSelf.stop();
    await FirebaseAuth.instance.signOut();
    Get.offAll(const LoginScreen());
  }
}
