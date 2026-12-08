import 'dart:async';
import 'dart:convert';
import 'package:customer/screen_ui/location_enable_screens/location_permission_screen.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import '../constant/constant.dart';
import '../models/user_model.dart';
import '../screen_ui/auth_screens/login_screen.dart';
import '../screen_ui/auth_screens/sign_up_screen.dart';
import '../screen_ui/service_home_screen/service_list_screen.dart';
import '../service/fire_store_utils.dart';
import '../service/verified_self.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/email_verification.dart';
import '../utils/login_validation.dart';
import '../utils/mfa_challenge.dart';
import '../utils/push_token_sync.dart';
import '../utils/social_sign_in.dart';
import 'package:crypto/crypto.dart';

class LoginController extends GetxController {
  Rx<TextEditingController> emailController = TextEditingController().obs;
  Rx<TextEditingController> passwordController = TextEditingController().obs;

  /// Focus nodes
  final FocusNode emailFocusNode = FocusNode();
  final FocusNode passwordFocusNode = FocusNode();

  /// Loading indicator
  final RxBool isLoading = false.obs;

  RxBool passwordVisible = true.obs;

  /// Inline messages under the email / password fields (translation keys,
  /// null = no error). Set by [loginWithEmail], cleared as the user edits.
  final RxnString emailError = RxnString();
  final RxnString passwordError = RxnString();

  void onEmailChanged(String _) {
    if (emailError.value != null) emailError.value = null;
  }

  void onPasswordChanged(String _) {
    if (passwordError.value != null) passwordError.value = null;
  }

  Future<void> loginWithEmail() async {
    // One request at a time (double tap, Enter key on web / desktop).
    if (isLoading.value) return;
    final email = emailController.value.text.trim();
    final password = passwordController.value.text.trim();
    // Checked before any request: nothing is sent with an empty field or a
    // malformed email. The problem is shown under the field and as a toast.
    final LoginFormErrors errors = LoginValidation.validateForm(email, password);
    emailError.value = errors.email;
    passwordError.value = errors.password;
    if (!errors.isValid) {
      ShowToastDialog.showToast(errors.message!.tr);
      return;
    }

    String? message;
    bool signedIn = false;
    // Spec F39: signed in, but the e-mail is not confirmed yet.
    User? unconfirmed;
    try {
      isLoading.value = true;
      ShowToastDialog.showLoader("Logging in...".tr);

      // With two-step verification the SMS code is asked here; null = the
      // user closed that step (nobody is signed in, nothing to say).
      final credential = await MfaChallenge.signIn(() => FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: password));
      if (credential == null) return;
      signedIn = true;

      final userModel = await FireStoreUtils.getUserProfile(credential.user!.uid);

      if (userModel != null && userModel.role == Constant.userRoleCustomer) {
        if (EmailVerification.blocks(marked: userModel.emailVerificationRequired, emailVerified: credential.user!.emailVerified)) {
          // Checked before "disabled", as the panels do. Still signed in, so
          // the link can be sent again; signed out below.
          unconfirmed = credential.user;
        } else if (userModel.active == true) {
          await FireStoreUtils.updateUser(userModel);
          // This device's token, field-level (never '' over a good one).
          unawaited(PushTokenSync.syncForCurrentUser());
          VerifiedSelf.start(userModel.id ?? credential.user!.uid);

          if (userModel.shippingAddress != null && userModel.shippingAddress!.isNotEmpty) {
            final defaultAddress = userModel.shippingAddress!.firstWhere((e) => e.isDefault == true, orElse: () => userModel.shippingAddress!.first);

            Constant.selectedLocation = defaultAddress;

            Get.offAll(() => const ServiceListScreen());
          } else {
            Get.offAll(() => const LocationPermissionScreen());
          }
        } else {
          VerifiedSelf.stop();
          await FirebaseAuth.instance.signOut();
          message = "This user is disabled. Please contact admin.";
          Get.offAll(() => const LoginScreen());
        }
      } else {
        VerifiedSelf.stop();
        await FirebaseAuth.instance.signOut();
        message = "This user does not exist in the customer app.";
        Get.offAll(() => const LoginScreen());
      }
    } on FirebaseException catch (e) {
      // FirebaseAuthException (sign-in) or a Firestore error (profile save).
      // One message for a wrong email, a wrong password or both; Firebase's
      // own text (e.message) is never shown.
      debugPrint("Email login failed: ${e.plugin}/${e.code}");
      message = LoginValidation.authErrorMessage(e.code);
      // Firebase rejected an address the local pattern accepted: show it
      // under the field too, like the local check does.
      if (message == LoginValidation.emailInvalid) emailError.value = message;
      if (signedIn) await _signOutQuietly();
    } catch (e) {
      debugPrint("Email login failed: ${e.runtimeType}");
      message = LoginValidation.genericError;
      if (signedIn) await _signOutQuietly();
    } finally {
      isLoading.value = false;
      ShowToastDialog.closeLoader();
    }
    final User? waiting = unconfirmed;
    if (waiting != null) {
      await EmailVerification.showNotConfirmed(waiting.email ?? email, () => EmailVerification.sendLink(waiting));
      await _signOutQuietly();
      return;
    }
    // Shown after the loader closes: EasyLoading has one overlay, so a toast
    // shown before closeLoader() was dismissed with it.
    if (message != null) ShowToastDialog.showToast(message.tr);
  }

  /// A step after a successful sign-in failed: sign out again so the app is
  /// not left signed in behind an error on the login screen.
  Future<void> _signOutQuietly() async {
    try {
      VerifiedSelf.stop();
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint("Sign out after failed login: ${e.runtimeType}");
    }
  }

  Future<void> loginWithGoogle() async {
    ShowToastDialog.showLoader("please wait...".tr);
    await signInWithGoogle().then((value) async {
      ShowToastDialog.closeLoader();
      if (value != null) {
        if (value.additionalUserInfo!.isNewUser) {
          UserModel userModel = UserModel();
          userModel.id = value.user!.uid;
          userModel.email = value.user!.email;
          userModel.firstName = value.user!.displayName?.split(' ').first;
          userModel.lastName = value.user!.displayName?.split(' ').last;
          userModel.provider = 'google';

          ShowToastDialog.closeLoader();
          Get.off(const SignUpScreen(), arguments: {"userModel": userModel, "type": "google"});
        } else {
          await FireStoreUtils.userExistOrNot(value.user!.uid).then((userExit) async {
            ShowToastDialog.closeLoader();
            if (userExit == true) {
              UserModel? userModel = await FireStoreUtils.getUserProfile(value.user!.uid);
              if (userModel != null && userModel.role == Constant.userRoleCustomer) {
                if (userModel.active == true) {
                  await FireStoreUtils.updateUser(userModel);
                  // This device's token, field-level (never '' over a good one).
                  unawaited(PushTokenSync.syncForCurrentUser());
                  VerifiedSelf.start(userModel.id ?? '');

                  if (userModel.shippingAddress != null && userModel.shippingAddress!.isNotEmpty) {
                    final defaultAddress = userModel.shippingAddress!.firstWhere((e) => e.isDefault == true, orElse: () => userModel.shippingAddress!.first);

                    Constant.selectedLocation = defaultAddress;

                    Get.offAll(() => const ServiceListScreen());
                  } else {
                    Get.offAll(() => const LocationPermissionScreen());
                  }
                } else {
                  VerifiedSelf.stop();
                  await FirebaseAuth.instance.signOut();
                  ShowToastDialog.showToast("This user is disabled. Please contact admin.".tr);
                  Get.offAll(() => const LoginScreen());
                }
              } else {
                VerifiedSelf.stop();
                await FirebaseAuth.instance.signOut();
                ShowToastDialog.showToast("This user does not exist in the customer app.".tr);
                Get.offAll(() => const LoginScreen());
              }
            } else {
              UserModel userModel = UserModel();
              userModel.id = value.user!.uid;
              userModel.email = value.user!.email;
              userModel.firstName = value.user!.displayName?.split(' ').first;
              userModel.lastName = value.user!.displayName?.split(' ').last;
              userModel.provider = 'google';

              Get.off(const SignUpScreen(), arguments: {"userModel": userModel, "type": "google"});
            }
          });
        }
      }
    });
  }

  Future<void> loginWithApple() async {
    ShowToastDialog.showLoader("please wait...".tr);
    await signInWithApple().then((value) async {
      ShowToastDialog.closeLoader();
      if (value != null) {
        Map<String, dynamic> map = value;
        AuthorizationCredentialAppleID appleCredential = map['appleCredential'];
        UserCredential userCredential = map['userCredential'];

        print("isNewUser: ${userCredential.additionalUserInfo!.isNewUser}");
        print("apple email: ${appleCredential.email}");
        if (userCredential.additionalUserInfo!.isNewUser) {
          // New user → go to sign-up
          UserModel userModel = UserModel();
          userModel.id = userCredential.user!.uid;
          userModel.email = appleCredential.email ?? userCredential.user!.email;
          userModel.firstName = appleCredential.givenName ?? "";
          userModel.lastName = appleCredential.familyName ?? "";
          userModel.provider = 'apple';

          Get.off(const SignUpScreen(), arguments: {"userModel": userModel, "type": "apple"});
        } else {
          // Existing user
          await FireStoreUtils.userExistOrNot(userCredential.user!.uid).then((userExit) async {
            if (userExit == true) {
              UserModel? userModel = await FireStoreUtils.getUserProfile(userCredential.user!.uid);
              if (userModel != null && userModel.role == Constant.userRoleCustomer) {
                if (userModel.active == true) {
                  await FireStoreUtils.updateUser(userModel);
                  // This device's token, field-level (never '' over a good one).
                  unawaited(PushTokenSync.syncForCurrentUser());
                  VerifiedSelf.start(userModel.id ?? '');

                  if (userModel.shippingAddress != null && userModel.shippingAddress!.isNotEmpty) {
                    final defaultAddress = userModel.shippingAddress!.firstWhere((e) => e.isDefault == true, orElse: () => userModel.shippingAddress!.first);

                    Constant.selectedLocation = defaultAddress;
                    Get.offAll(() => const ServiceListScreen());
                  } else {
                    Get.offAll(() => const LocationPermissionScreen());
                  }
                } else {
                  VerifiedSelf.stop();
                  await FirebaseAuth.instance.signOut();
                  ShowToastDialog.showToast("This user is disabled. Please contact admin.".tr);
                  Get.offAll(() => const LoginScreen());
                }
              } else {
                VerifiedSelf.stop();
                await FirebaseAuth.instance.signOut();
                ShowToastDialog.showToast("This user does not exist in the customer app.".tr);
                Get.offAll(() => const LoginScreen());
              }
            } else {
              // User not in DB → go to signup
              UserModel userModel = UserModel();
              userModel.id = userCredential.user!.uid;
              userModel.email = appleCredential.email ?? userCredential.user!.email;
              userModel.firstName = appleCredential.givenName ?? "";
              userModel.lastName = appleCredential.familyName ?? "";
              userModel.provider = 'apple';

              Get.off(const SignUpScreen(), arguments: {"userModel": userModel, "type": "apple"});
            }
          });
        }
      }
    });
  }

  /// LinkedIn (an OpenID Connect provider in Firebase, shown only when
  /// settings/authProviders turns it on): the Google flow - a new account
  /// completes its profile on the sign-up screen, an existing one goes in.
  Future<void> loginWithLinkedIn(String providerId) async {
    final UserCredential? value = await SocialSignIn.signInWithLinkedIn(providerId);
    if (value == null) return;
    if (await SocialSignIn.isNewCustomer(value)) {
      Get.off(const SignUpScreen(), arguments: {"userModel": SocialSignIn.newProfile(value, 'linkedin'), "type": "linkedin"});
    } else {
      await SocialSignIn.openExistingCustomer(value.user!.uid);
    }
  }

  Future<UserCredential?> signInWithGoogle() async {
    try {
      final GoogleSignIn googleSignIn = GoogleSignIn.instance;

      try {
        await googleSignIn.initialize(
          serverClientId: '248496578266-almm73oio98umbj2lbalovsemeerpoba.apps.googleusercontent.com',
        );
      } catch (_) {
        // Already initialized
      }

      final GoogleSignInAccount googleUser = await googleSignIn.authenticate();
      if (googleUser.id.isEmpty) return null;

      final GoogleSignInAuthentication googleAuth = googleUser.authentication;

      final credential = GoogleAuthProvider.credential(idToken: googleAuth.idToken);
      // Null when the two-step verification code was not given (like a closed Google sheet).
      final userCredential = await MfaChallenge.signIn(() => FirebaseAuth.instance.signInWithCredential(credential));

      return userCredential;
    } catch (e) {
      print("Google Sign-In Error: $e");
      return null;
    }
  }

  String sha256ofString(String input) {
    final bytes = utf8.encode(input);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  Future<Map<String, dynamic>?> signInWithApple() async {
    try {
      final rawNonce = generateNonce();
      final nonce = sha256ofString(rawNonce);

      AuthorizationCredentialAppleID appleCredential = await SignInWithApple.getAppleIDCredential(scopes: [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName], nonce: nonce);

      final oauthCredential = OAuthProvider("apple.com").credential(idToken: appleCredential.identityToken, rawNonce: rawNonce, accessToken: appleCredential.authorizationCode);

      // Null when the two-step verification code was not given (like a closed Apple sheet).
      final UserCredential? userCredential = await MfaChallenge.signIn(() => FirebaseAuth.instance.signInWithCredential(oauthCredential));
      if (userCredential == null) return null;
      return {"appleCredential": appleCredential, "userCredential": userCredential};
    } catch (e) {
      debugPrint(e.toString());
    }
    return null;
  }
}
