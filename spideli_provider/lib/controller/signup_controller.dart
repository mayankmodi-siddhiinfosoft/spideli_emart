import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/helper.dart';
import 'package:spideliprovider/ui/dashboard/dashboard_screen.dart';
import 'package:spideliprovider/model/region_model.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/ui/documents/provider_documents_screen.dart';
import 'package:spideliprovider/ui/subscription_plan_screen/app_not_access_screen.dart';
import 'package:spideliprovider/ui/subscription_plan_screen/subscription_plan_screen.dart';
import 'package:spideliprovider/ui/login/login_screen.dart';
import 'package:spideliprovider/utils/email_verification.dart';
import 'package:spideliprovider/widgets/terms_acceptance.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../constant/constants.dart';
import '../services/notification_service.dart';

class SignUpController extends GetxController {
  File? image;
  dynamic auto_approve_provider = false;

  Rx<TextEditingController> firstNameEditingController = TextEditingController().obs;
  Rx<TextEditingController> lastNameEditingController = TextEditingController().obs;
  Rx<TextEditingController> emailEditingController = TextEditingController().obs;
  Rx<TextEditingController> phoneNUmberEditingController = TextEditingController().obs;
  Rx<TextEditingController> countryCodeEditingController = TextEditingController(text: defaultCountryCode).obs;
  Rx<TextEditingController> passwordEditingController = TextEditingController().obs;
  Rx<TextEditingController> conformPasswordEditingController = TextEditingController().obs;

  RxBool passwordVisible = true.obs;
  RxBool conformPasswordVisible = true.obs;

  /// The registration's Terms and Privacy checkbox (client point 103).
  RxBool termsAccepted = false.obs;

  RxString type = "".obs;

  Rx<User> userModel = User().obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    getData();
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
      } else if (type.value == "google" || type.value == "apple") {
        emailEditingController.value.text = userModel.value.email;
        firstNameEditingController.value.text = userModel.value.firstName;
        lastNameEditingController.value.text = userModel.value.lastName;
      }
    }
  }

  getData() async {
    await RegionService.ensureLoaded();
    regions.value = RegionService.regions;
    await FireStoreUtils.firestore.collection(Setting).doc('provider').get().then((value) {
      auto_approve_provider = value.data()!['auto_approve_provider'];
      update();
    });
  }

  // ---------------- Registration attached to a management zone (spec 3.1, 10) ----------------

  RxList<RegionModel> regions = <RegionModel>[].obs;
  RxString selectedRegionId = ''.obs;
  Rx<TextEditingController> companyNameEditingController = TextEditingController().obs;

  /// A management zone is mandatory as soon as the admin panel defines some.
  bool get regionRequired => regions.isNotEmpty;

  /// Writes `users.regionId` (+ company name, and when the Terms were accepted)
  /// on the new account. Separate from the model's toJson, which never writes
  /// regionId.
  Future<void> writeRegistrationFields(User user) async {
    final String companyName = companyNameEditingController.value.text.trim();
    user.termsAcceptedAt = Timestamp.now();
    final Map<String, dynamic> data = {
      if (selectedRegionId.value.isNotEmpty) 'regionId': selectedRegionId.value,
      if (companyName.isNotEmpty) 'companyName': companyName,
      'termsAcceptedAt': user.termsAcceptedAt,
    };
    if (user.id.isEmpty) return;
    try {
      // Sign-up: the profile may not exist yet.
      await FireStoreUtils.writeUserFields(user.id, data, create: true);
      if (selectedRegionId.value.isNotEmpty) user.regionId = selectedRegionId.value;
      if (companyName.isNotEmpty) user.companyName = companyName;
    } catch (e) {
      debugPrint("Registration fields not written: $e");
    }
  }

  /// Account created but awaiting approval: continue with the documents
  /// (spec 10 "Company information > Upload documents > Pending verification").
  void showPendingVerification(BuildContext context) {
    Get.dialog(
      AlertDialog(
        title: Text('Signup Successfull'.tr),
        content: Text("Thank you for sign up, your application is under approval. Upload your documents so that it can be verified.".tr),
        actions: [
          TextButton(
            onPressed: () => Get.offAll(() => const ProviderDocumentsScreen(pendingMode: true)),
            child: Text('Upload documents'.tr),
          ),
        ],
      ),
      barrierDismissible: false,
    );
  }

  /// if the fields are validated and location is enabled we create a new user
  /// and navigate to [ContainerScreen] else we show error
  signUpWithEmailAndPassword(BuildContext context) async {
    if (!termsAccepted.value) {
      ShowToastDialog.showToast(TermsAcceptance.required.tr);
      return;
    }
    if (type.value == "google" || type.value == "apple" || type.value == "mobileNumber") {
      userModel.value.firstName = firstNameEditingController.value.text.toString();
      userModel.value.lastName = lastNameEditingController.value.text.toString();
      userModel.value.email = emailEditingController.value.text.toString().toLowerCase();
      userModel.value.phoneNumber = phoneNUmberEditingController.value.text.toString();
      userModel.value.role = USER_ROLE_PROVIDER;
      userModel.value.fcmToken = await NotificationService.freshTokenOr(userModel.value.fcmToken);
      userModel.value.active = auto_approve_provider == true ? true : false;
      userModel.value.countryCode = countryCodeEditingController.value.text;
      userModel.value.createdAt = Timestamp.now();
      userModel.value.appIdentifier = Platform.isAndroid ? 'android' : 'ios';
      await writeRegistrationFields(userModel.value);

      // Creates the profile of a Google, Apple or phone sign-up.
      await FireStoreUtils.updateCurrentUser(userModel.value, create: true).then((value) async {
        if (auto_approve_provider == true) {
          if (value?.active == true) {
            value?.active = true;
            await FireStoreUtils.updateCurrentUser(value!);
            MyAppState.currentUser = value;
            if (MyAppState.currentUser!.sectionId.isNotEmpty) {
              await FireStoreUtils.getSectionsById(MyAppState.currentUser!.sectionId).then(
                (value) {
                  if (value != null) {
                    selectedSectionModel = value;
                  }
                },
              );
            }
            if (MyAppState.currentUser?.subscriptionPlanId == null && isSubscriptionModelApplied == false) {
              Get.offAll(const DashBoardScreen(), arguments: {'user': MyAppState.currentUser});
            } else if (value.subscriptionPlanId == null || isExpire(value) == true) {
              if (isSubscriptionModelApplied == false) {
                Get.offAll(const DashBoardScreen(), arguments: {'user': value});
              } else {
                Get.offAll(const SubscriptionPlanScreen(), arguments: {"isShowAppBar": false});
              }
            } else if (value.subscriptionPlan?.features?.ownerMobileApp == true) {
              Get.offAll(const DashBoardScreen(), arguments: {'user': value});
            } else {
              Get.offAll(const AppNotAccessScreen());
            }
          } else {
            showPendingVerification(context);
          }
        } else {
          showPendingVerification(context);
        }
      });
    } else {
      ShowToastDialog.showLoader('Creating new account, Please wait...'.tr);
      dynamic result = await FireStoreUtils.firebaseSignUpWithEmailAndPassword(emailEditingController.value.text.toString().trim(), passwordEditingController.value.text.toString().trim(), image,
          firstNameEditingController.value.text.toString(), lastNameEditingController.value.text.toString(), phoneNUmberEditingController.value.text.toString(), auto_approve_provider);
      ShowToastDialog.closeLoader();
      if (result != null && result is User) {
        await writeRegistrationFields(result);
        final auth.User? created = auth.FirebaseAuth.instance.currentUser;
        if (result.emailVerificationRequired && created != null) {
          // Spec F39: not usable until the link is clicked (and, when the
          // admin approves providers, approved): send it, sign out, sign in.
          final bool sent = await EmailVerification.sendLink(created);
          await auth.FirebaseAuth.instance.signOut();
          await EmailVerification.showLinkSent(created.email ?? result.email, sent: sent);
          Get.offAll(() => const LoginScreen());
          return;
        }
        if (auto_approve_provider == true) {
          if (result.active == true) {
            result.active = true;
            await FireStoreUtils.updateCurrentUser(result);
            MyAppState.currentUser = result;
            if (MyAppState.currentUser!.sectionId.isNotEmpty) {
              await FireStoreUtils.getSectionsById(MyAppState.currentUser!.sectionId).then(
                (value) {
                  if (value != null) {
                    selectedSectionModel = value;
                  }
                },
              );
            }
            if (MyAppState.currentUser?.subscriptionPlanId == null && isSubscriptionModelApplied == false) {
              Get.offAll(const DashBoardScreen(), arguments: {'user': MyAppState.currentUser});
            } else if (result.subscriptionPlanId == null || isExpire(result) == true) {
              if ((selectedSectionModel != null && selectedSectionModel!.adminCommision!.enable == false) && isSubscriptionModelApplied == false) {
                Get.offAll(const DashBoardScreen(), arguments: {'user': result});
              } else {
                Get.offAll(const SubscriptionPlanScreen(), arguments: {"isShowAppBar": false});
              }
            } else if (result.subscriptionPlan?.features?.ownerMobileApp == true) {
              Get.offAll(const DashBoardScreen(), arguments: {'user': result});
            } else {
              Get.offAll(const AppNotAccessScreen());
            }
          } else {
            showPendingVerification(context);
          }
        } else {
          showPendingVerification(context);
        }
      } else if (result != null && result is String) {
        showAlertDialog(context, 'Failed'.tr, result, true);
      } else {
        showAlertDialog(context, 'Failed'.tr, "Couldn't sign up".tr, true);
      }
    }
  }

  /// dispose text controllers to avoid memory leaks
  @override
  void dispose() {
    passwordEditingController.value.dispose();
    image = null;
    super.dispose();
  }
}
