import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/location_enable_screens/location_permission_screen.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import '../constant/constant.dart';
import '../models/referral_model.dart';
import '../screen_ui/auth_screens/login_screen.dart';
import '../screen_ui/service_home_screen/service_list_screen.dart';
import '../service/fire_store_utils.dart';
import '../service/verified_self.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/push_token.dart';
import '../utils/email_verification.dart';
import '../utils/push_token_sync.dart';
import '../utils/social_sign_in.dart';
import '../widget/terms_acceptance.dart';

class SignUpController extends GetxController {
  Rx<TextEditingController> firstNameEditingController = TextEditingController().obs;
  Rx<TextEditingController> lastNameEditingController = TextEditingController().obs;
  Rx<TextEditingController> emailEditingController = TextEditingController().obs;
  Rx<TextEditingController> phoneNUmberEditingController = TextEditingController().obs;
  Rx<TextEditingController> countryCodeEditingController = TextEditingController().obs;
  Rx<TextEditingController> countryISOCodeEditingController = TextEditingController().obs;
  Rx<TextEditingController> passwordEditingController = TextEditingController().obs;
  Rx<TextEditingController> conformPasswordEditingController = TextEditingController().obs;
  Rx<TextEditingController> referralCodeEditingController = TextEditingController().obs;

  final FocusNode emailFocusNode = FocusNode();
  final FocusNode passwordFocusNode = FocusNode();

  // State
  final RxBool isLoading = false.obs;
  late final auth.FirebaseAuth firebaseAuth = auth.FirebaseAuth.instance;

  RxString type = "email".obs;
  Rx<UserModel> userModel = UserModel().obs;

  RxBool passwordVisible = true.obs;
  RxBool conformPasswordVisible = true.obs;

  /// The registration's Terms and Privacy checkbox (client point 103).
  RxBool termsAccepted = false.obs;

  @override
  void onInit() {
    super.onInit();
    getArgument();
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
      } else if (type.value == "google" || type.value == "apple" || type.value == "linkedin") {
        emailEditingController.value.text = userModel.value.email ?? "";
        firstNameEditingController.value.text = userModel.value.firstName ?? "";
        lastNameEditingController.value.text = userModel.value.lastName ?? "";
      }
    }
  }

  /// LinkedIn from this screen (shown only when settings/authProviders turns
  /// it on): a new account completes this form, like one coming from Google;
  /// an existing customer is signed in.
  Future<void> signUpWithLinkedIn(String providerId) async {
    final UserCredential? value = await SocialSignIn.signInWithLinkedIn(providerId);
    if (value == null) return;
    if (!await SocialSignIn.isNewCustomer(value)) {
      await SocialSignIn.openExistingCustomer(value.user!.uid);
      return;
    }
    userModel.value = SocialSignIn.newProfile(value, 'linkedin');
    type.value = "linkedin";
    emailEditingController.value.text = userModel.value.email ?? "";
    firstNameEditingController.value.text = userModel.value.firstName ?? "";
    lastNameEditingController.value.text = userModel.value.lastName ?? "";
  }

  Future<void> signUpWithEmailAndPassword() async {
    if (!termsAccepted.value) {
      ShowToastDialog.showToast(TermsAcceptance.required.tr);
      return;
    }
    if (referralCodeEditingController.value.text.toString().isNotEmpty) {
      await FireStoreUtils.checkReferralCodeValidOrNot(referralCodeEditingController.value.text.toString()).then((value) async {
        if (value == true) {
          signUp();
        } else {
          ShowToastDialog.showToast("Referral code is Invalid".tr);
        }
      });
    } else {
      signUp();
    }
  }

  Future<void> signUp() async {
    ShowToastDialog.showLoader("Please wait".tr);
    if (type.value == "google" || type.value == "apple" || type.value == "linkedin" || type.value == "mobileNumber") {
      userModel.value.firstName = firstNameEditingController.value.text.toString();
      userModel.value.lastName = lastNameEditingController.value.text.toString();
      userModel.value.email = emailEditingController.value.text.toString().toLowerCase();
      userModel.value.phoneNumber = phoneNUmberEditingController.value.text.toString();
      userModel.value.role = Constant.userRoleCustomer;
      // This device's token when it already has one; PushTokenSync saves it
      // (field-level) once the document exists.
      userModel.value.fcmToken = PushToken.preferDevice(userModel.value.fcmToken) ?? '';
      userModel.value.active = true;
      userModel.value.countryCode = countryCodeEditingController.value.text;
      userModel.value.countryISOCode = countryISOCodeEditingController.value.text;
      userModel.value.createdAt = Timestamp.now();
      userModel.value.termsAcceptedAt = Timestamp.now();
      userModel.value.appIdentifier = Platform.isAndroid ? 'android' : 'ios';

      await FireStoreUtils.getReferralUserByCode(referralCodeEditingController.value.text).then((value) async {
        if (value != null) {
          ReferralModel ownReferralModel = ReferralModel(id: FireStoreUtils.getCurrentUid(), referralBy: value.id, referralCode: Constant.getReferralCode());
          await FireStoreUtils.referralAdd(ownReferralModel);
        } else {
          ReferralModel referralModel = ReferralModel(id: FireStoreUtils.getCurrentUid(), referralBy: "", referralCode: Constant.getReferralCode());
          await FireStoreUtils.referralAdd(referralModel);
        }
      });

      await FireStoreUtils.updateUser(userModel.value, create: true).then((value) {
        if (!value) {
          ShowToastDialog.showToast("Your account could not be saved. Please check your connection and try again.".tr);
          return;
        }
        unawaited(PushTokenSync.syncForCurrentUser());
        VerifiedSelf.start(userModel.value.id ?? '');
        if (userModel.value.shippingAddress != null && userModel.value.shippingAddress!.isNotEmpty) {
          if (userModel.value.shippingAddress!.where((element) => element.isDefault == true).isNotEmpty) {
            Constant.selectedLocation = userModel.value.shippingAddress!.where((element) => element.isDefault == true).single;
          } else {
            Constant.selectedLocation = userModel.value.shippingAddress!.first;
          }
          Get.offAll(const ServiceListScreen());
        } else {
          Get.offAll(const LocationPermissionScreen());
        }
        ShowToastDialog.showToast("Account create successfully".tr);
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
          userModel.value.role = Constant.userRoleCustomer;
          userModel.value.fcmToken = PushToken.preferDevice(userModel.value.fcmToken) ?? '';
          userModel.value.active = true;
          userModel.value.countryCode = countryCodeEditingController.value.text;
          userModel.value.countryISOCode = countryISOCodeEditingController.value.text;
          userModel.value.createdAt = Timestamp.now();
          userModel.value.termsAcceptedAt = Timestamp.now();
          userModel.value.appIdentifier = Platform.isAndroid ? 'android' : 'ios';
          userModel.value.provider = 'email';
          // Spec F39: the admin may ask new e-mail accounts to confirm the
          // address first. Read while signed in; unreadable = off.
          userModel.value.emailVerificationRequired = await EmailVerification.requiredAtSignUp(EmailVerification.customers);

          await FireStoreUtils.getReferralUserByCode(referralCodeEditingController.value.text).then((value) async {
            if (value != null) {
              ReferralModel ownReferralModel = ReferralModel(id: FireStoreUtils.getCurrentUid(), referralBy: value.id, referralCode: Constant.getReferralCode());
              await FireStoreUtils.referralAdd(ownReferralModel);
            } else {
              ReferralModel referralModel = ReferralModel(id: FireStoreUtils.getCurrentUid(), referralBy: "", referralCode: Constant.getReferralCode());
              await FireStoreUtils.referralAdd(referralModel);
            }
          });

          await FireStoreUtils.updateUser(userModel.value, create: true).then((value) async {
            if (!value) {
              // No account without its profile: the login goes too, so trying
              // again does not meet "email already in use".
              await credential.user!.delete().catchError((Object e) => debugPrint("Sign-up: the new login stayed: $e"));
              ShowToastDialog.showToast("Your account could not be saved. Please check your connection and try again.".tr);
              return;
            }
            if (userModel.value.emailVerificationRequired) {
              // Not usable until the link is clicked: send it, sign out, and
              // send the customer to sign in.
              final String email = credential.user!.email ?? userModel.value.email ?? '';
              final bool sent = await EmailVerification.sendLink(credential.user!);
              await FirebaseAuth.instance.signOut();
              ShowToastDialog.closeLoader();
              await EmailVerification.showLinkSent(email, sent: sent);
              Get.offAll(() => const LoginScreen());
              return;
            }
            unawaited(PushTokenSync.syncForCurrentUser());
            VerifiedSelf.start(userModel.value.id ?? '');
            if (userModel.value.shippingAddress != null && userModel.value.shippingAddress!.isNotEmpty) {
              if (userModel.value.shippingAddress!.where((element) => element.isDefault == true).isNotEmpty) {
                Constant.selectedLocation = userModel.value.shippingAddress!.where((element) => element.isDefault == true).single;
              } else {
                Constant.selectedLocation = userModel.value.shippingAddress!.first;
              }
              Get.offAll(const ServiceListScreen());
            } else {
              Get.offAll(const LocationPermissionScreen());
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
