import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../app/auth_screen/login_screen.dart';
import '../models/on_boarding_model.dart';
import '../utils/fire_store_utils.dart';
import '../utils/preferences.dart';

class OnboardingController extends GetxController {
  RxInt currentPage = 0.obs;
  late PageController pageController;

  RxBool isLoading = true.obs;
  RxList<OnBoardingModel> onboardingList = <OnBoardingModel>[].obs;

  @override
  void onInit() {
    super.onInit();
    pageController = PageController();
    getOnBoardingData();
  }

  void nextPage() {
    if (currentPage.value < onboardingList.length - 1) {
      pageController.nextPage(duration: 300.milliseconds, curve: Curves.ease);
    }
  }

  void onPageChanged(int index) {
    currentPage.value = index;
  }

  Future<void> getOnBoardingData() async {
    isLoading.value = true;
    await FireStoreUtils.getOnBoardingList().then((value) {
      onboardingList.value = value;
    });

    print(onboardingList.length);
    isLoading.value = false;
    // None set up in the admin: straight to sign-in, not an empty page with
    // Skip / Next. It counts as done, as Skip did: the start asks for
    // onboarding before the account, so a signed-in user would otherwise be
    // sent back to sign-in at every start.
    if (onboardingList.isEmpty) {
      await Preferences.setBoolean(Preferences.isFinishOnBoardingKey, true);
      Get.offAll(() => const LoginScreen());
    }
  }

  @override
  void onClose() {
    pageController.dispose();
    super.onClose();
  }
}
