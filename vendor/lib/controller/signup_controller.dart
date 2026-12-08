import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/app/auth_screen/login_screen.dart';
import 'package:vendor/app/dash_board_screens/app_not_access_screen.dart';
import 'package:vendor/app/dash_board_screens/dash_board_screen.dart';
import 'package:vendor/app/subscription_plan_screen/subscription_plan_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/utils/account_verification.dart';
import 'package:vendor/utils/email_verification.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/notification_service.dart';
import 'package:vendor/widget/terms_acceptance.dart';

class SignupController extends GetxController {
  Rx<TextEditingController> firstNameEditingController = TextEditingController().obs;
  Rx<TextEditingController> lastNameEditingController = TextEditingController().obs;
  Rx<TextEditingController> emailEditingController = TextEditingController().obs;
  Rx<TextEditingController> phoneNUmberEditingController = TextEditingController().obs;
  Rx<TextEditingController> countryCodeEditingController = TextEditingController(text: Constant.defaultCountryCode).obs;
  Rx<TextEditingController> countryISOCodeEditingController = TextEditingController(text: Constant.defaultCountryCode).obs;
  Rx<TextEditingController> passwordEditingController = TextEditingController().obs;
  Rx<TextEditingController> conformPasswordEditingController = TextEditingController().obs;

  RxBool passwordVisible = true.obs;
  RxBool conformPasswordVisible = true.obs;

  /// The registration's Terms and Privacy checkbox (client point 103).
  RxBool termsAccepted = false.obs;

  RxString type = "".obs;

  Rx<UserModel> userModel = UserModel().obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    super.onInit();
  }

  void getArgument() {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      type.value = argumentData['type'];
      userModel.value = argumentData['userModel'];
      if (type.value == "mobileNumber") {
        phoneNUmberEditingController.value.text = userModel.value.phoneNumber.toString();
        countryCodeEditingController.value.text = userModel.value.countryCode.toString();
        countryISOCodeEditingController.value.text = userModel.value.countryISOCode.toString();
      } else if (type.value == "google" || type.value == "apple") {
        emailEditingController.value.text = userModel.value.email ?? "";
        firstNameEditingController.value.text = userModel.value.firstName ?? "";
        lastNameEditingController.value.text = userModel.value.lastName ?? "";
      }
    }
  }

  Future<void> signUpWithEmailAndPassword() async {
    if (!termsAccepted.value) {
      ShowToastDialog.showToast(TermsAcceptance.required.tr);
      return;
    }
    signUp();
  }

  Future<void> signUp() async {
    ShowToastDialog.showLoader("Please wait".tr);
    if (type.value == "google" || type.value == "apple" || type.value == "mobileNumber") {
      userModel.value.firstName = firstNameEditingController.value.text.toString();
      userModel.value.lastName = lastNameEditingController.value.text.toString();
      userModel.value.email = emailEditingController.value.text.toString().toLowerCase();
      userModel.value.phoneNumber = phoneNUmberEditingController.value.text.toString();
      userModel.value.role = Constant.userRoleVendor;
      userModel.value.active = Constant.autoApproveVendor == true ? true : false;
      userModel.value.countryCode = countryCodeEditingController.value.text;
      userModel.value.countryISOCode = countryISOCodeEditingController.value.text;
      userModel.value.createdAt = Timestamp.now();
      userModel.value.termsAcceptedAt = Timestamp.now();
      userModel.value.appIdentifier = Platform.isAndroid ? 'android' : 'ios';
      // Report Doc 37: never "verified" before the administrator approved
      // anything; verification switched off is `isAutoVerify`.
      final verification = AccountVerification.newStoreOwner(storeVerificationOn: Constant.isStoreVerification);
      userModel.value.isDocumentVerify = verification.isDocumentVerify;
      userModel.value.isAutoVerify = verification.isAutoVerify;

      await FireStoreUtils.updateUser(userModel.value, isNew: true).then((value) async {
        if (!value) {
          ShowToastDialog.showToast("Your account could not be saved. Please check your connection and try again.".tr);
          return;
        }
        // Once the profile exists: the token is saved field by field.
        unawaited(NotificationService.syncToken());
        if (Constant.autoApproveVendor == true) {
          bool isPlanExpire = false;
          if (userModel.value.subscriptionPlan?.id != null) {
            if (userModel.value.subscriptionExpiryDate == null) {
              if (userModel.value.subscriptionPlan?.expiryDay == '-1') {
                isPlanExpire = false;
              } else {
                isPlanExpire = true;
              }
            } else {
              DateTime expiryDate = userModel.value.subscriptionExpiryDate!.toDate();
              isPlanExpire = expiryDate.isBefore(DateTime.now());
            }
          } else {
            isPlanExpire = true;
          }
          if (userModel.value.subscriptionPlanId == null || isPlanExpire == true) {
            if (Constant.isSubscriptionModelApplied == false) {
              Get.offAll(const DashBoardScreen());
            } else {
              Get.offAll(const SubscriptionPlanScreen());
            }
          } else if (userModel.value.subscriptionPlan?.features?.ownerMobileApp != false || userModel.value.subscriptionPlan?.type == 'free') {
            Get.offAll(const DashBoardScreen());
          } else {
            Get.offAll(const AppNotAccessScreen());
          }
        } else {
          ShowToastDialog.showToast("Thank you for sign up, your application is under approval so please wait till that approve.".tr);
          Get.offAll(const LoginScreen());
        }
      });
    } else {
      try {
        final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(email: emailEditingController.value.text.trim(), password: passwordEditingController.value.text.trim());
        if (credential.user != null) {
          userModel.value.id = credential.user!.uid;
          userModel.value.firstName = firstNameEditingController.value.text.toString();
          userModel.value.lastName = lastNameEditingController.value.text.toString();
          userModel.value.email = emailEditingController.value.text.toString().toLowerCase();
          userModel.value.phoneNumber = phoneNUmberEditingController.value.text.toString();
          userModel.value.role = Constant.userRoleVendor;
          userModel.value.active = Constant.autoApproveVendor == true ? true : false;
          userModel.value.countryCode = countryCodeEditingController.value.text;
          userModel.value.countryISOCode = countryISOCodeEditingController.value.text;
          userModel.value.appIdentifier = Platform.isAndroid ? 'android' : 'ios';
          userModel.value.createdAt = Timestamp.now();
          userModel.value.termsAcceptedAt = Timestamp.now();
          userModel.value.provider = 'email';
          // Spec F39: the admin may ask new e-mail store accounts to confirm
          // the address first. Read while signed in; unreadable = off.
          userModel.value.emailVerificationRequired = await EmailVerification.requiredAtSignUp(EmailVerification.stores);
          // Report Doc 37: see the branch above.
          final verification = AccountVerification.newStoreOwner(storeVerificationOn: Constant.isStoreVerification);
          userModel.value.isDocumentVerify = verification.isDocumentVerify;
          userModel.value.isAutoVerify = verification.isAutoVerify;

          await FireStoreUtils.updateUser(userModel.value, isNew: true).then((value) async {
            if (!value) {
              // No account without its profile: the login goes too, so trying
              // again does not meet "email already in use".
              await credential.user!.delete().catchError((Object e) => debugPrint("Sign-up: the new login stayed: $e"));
              ShowToastDialog.showToast("Your account could not be saved. Please check your connection and try again.".tr);
              return;
            }
            if (userModel.value.emailVerificationRequired) {
              // Not usable until the link is clicked (and, when the admin
              // approves stores, approved): send it, sign out, go to sign in.
              final String email = credential.user!.email ?? userModel.value.email ?? '';
              final bool sent = await EmailVerification.sendLink(credential.user!);
              await FirebaseAuth.instance.signOut();
              ShowToastDialog.closeLoader();
              await EmailVerification.showLinkSent(email, sent: sent);
              Get.offAll(const LoginScreen());
              return;
            }
            // Once the profile exists: the token is saved field by field.
            unawaited(NotificationService.syncToken());
            if (Constant.autoApproveVendor == true) {
              bool isPlanExpire = false;
              if (userModel.value.subscriptionPlan?.id != null) {
                if (userModel.value.subscriptionExpiryDate == null) {
                  if (userModel.value.subscriptionPlan?.expiryDay == '-1') {
                    isPlanExpire = false;
                  } else {
                    isPlanExpire = true;
                  }
                } else {
                  DateTime expiryDate = userModel.value.subscriptionExpiryDate!.toDate();
                  isPlanExpire = expiryDate.isBefore(DateTime.now());
                }
              } else {
                isPlanExpire = true;
              }
              if (userModel.value.subscriptionPlanId == null || isPlanExpire == true) {
                if (Constant.isSubscriptionModelApplied == false) {
                  Get.offAll(const DashBoardScreen());
                } else {
                  Get.offAll(const SubscriptionPlanScreen());
                }
              } else if (userModel.value.subscriptionPlan?.features?.ownerMobileApp != false || userModel.value.subscriptionPlan?.type == 'free') {
                Get.offAll(const DashBoardScreen());
              } else {
                Get.offAll(const AppNotAccessScreen());
              }
            } else {
              ShowToastDialog.showToast("Thank you for sign up, your application is under approval so please wait till that approve.".tr);
              Get.offAll(const LoginScreen());
            }
          });
        }
      } on FirebaseAuthException catch (e) {
        if (e.code == 'weak-password') {
          ShowToastDialog.showToast("The password provided is too weak.".tr);
        } else if (e.code == 'email-already-in-use') {
          ShowToastDialog.showToast("The account already exists for that email.".tr);
        } else if (e.code == 'invalid-email') {
          ShowToastDialog.showToast("Enter email is Invalid".tr);
        }
      } catch (e) {
        ShowToastDialog.showToast(e.toString());
      }
    }

    ShowToastDialog.closeLoader();
  }
}
