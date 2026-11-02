import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/themes/custom_dialog_box.dart';
import 'package:driver/utils/account_deletion.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Delete Account on every driver dashboard (food, cab, parcel, rental and
/// the company owner's), once the driver confirmed it: the account's data
/// and its Firebase sign-in, so its email or phone number can be used again
/// ([AccountDeletion]).
abstract final class DeleteAccountFlow {
  static Future<void> confirmed() async {
    ShowToastDialog.showLoader("Please wait".tr);
    // Checked before anything is deleted: an account must never lose its data
    // and keep its sign-in.
    if (!await AccountDeletion.signInIsRecent()) {
      ShowToastDialog.closeLoader();
      Get.back();
      _askToSignInAgain();
      return;
    }
    // Stopped first: a location tick after the users document is gone must
    // not run (or write) with a deleted account.
    await DriverSessions.stopAll();
    final AccountDeletionOutcome outcome = await FireStoreUtils.deleteUser();
    ShowToastDialog.closeLoader();
    if (!AccountDeletion.accountGone(outcome)) {
      DriverSessions.resumeAll();
      ShowToastDialog.showToast(AccountDeletion.messageFor(outcome).tr);
      Get.back();
      return;
    }
    // Ends the session without writing to the deleted users document, and
    // stops this phone receiving the account's job pushes.
    await DriverSessions.endDeletedAccount(message: AccountDeletion.messageFor(outcome));
  }

  /// Firebase removes only a recent sign-in, so a deletion starts from one:
  /// nothing is deleted, and the driver signs in again (going offline first,
  /// as at every log-out), then deletes from there.
  static void _askToSignInAgain() {
    Get.dialog(
      CustomDialogBox(
        title: "Sign in again to delete your account".tr,
        descriptions: AccountDeletion.messageFor(AccountDeletionOutcome.signInAgain).tr,
        positiveString: "Sign in again".tr,
        negativeString: "Cancel".tr,
        positiveClick: () {
          Get.back();
          DriverSessions.signOutToLogin();
        },
        negativeClick: () {
          Get.back();
        },
        img: Image.asset('assets/icons/delete_dialog.gif', height: 50, width: 50),
      ),
    );
  }
}
