import 'dart:async';
import 'dart:developer';

import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:get/get.dart';
import 'package:spideliworker/utils/account_marks.dart';
import 'package:spideliworker/constant/show_toast_dialog.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/ui/login/login_screen.dart';
import 'package:spideliworker/utils/account_removal.dart';

/// Spec F30: a worker whose provider deleted them, the app open or at its
/// start. They are signed out and the profile is never written again.
abstract final class ProfileGone {
  static const String text = 'This account no longer exists.';

  static bool _leaving = false;

  // Replaced by tests.
  static Future<void> Function() signOut = () => auth.FirebaseAuth.instance.signOut();
  static void Function() openLogin = () => Get.offAll(() => const LoginScreen());
  static void Function(String text) toast = (text) => ShowToastDialog.showToast(text.tr);
  static Future<bool?> Function() signInGone = () async => auth.FirebaseAuth.instance.currentUser == null ? true : await AccountRemoval.signInGone();

  static Future<void> leave({bool tell = true}) async {
    if (_leaving) return;
    _leaving = true;
    try {
      try {
        await signOut().timeout(const Duration(seconds: 10));
      } catch (e) {
        log('ProfileGone: $e');
      }
      MyAppState.currentUser = null;
      AccountMarks.reset();
      ShowToastDialog.closeLoader();
      openLogin();
      if (tell) toast(text);
    } finally {
      _leaving = false;
    }
  }

  /// After a read of the worker's own profile was refused: [leave] when the
  /// sign-in is gone. Not during a log out (nobody is signed in then).
  static Future<void> leaveIfSignInGone() async {
    if (MyAppState.currentUser == null || await signInGone() != true || MyAppState.currentUser == null) return;
    await leave();
  }
}
