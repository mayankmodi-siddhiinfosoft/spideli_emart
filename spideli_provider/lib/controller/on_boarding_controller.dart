import 'package:spideliprovider/model/on_boarding_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/preferences.dart';
import 'package:spideliprovider/ui/auth/auth_screen.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class OnBoardingController extends GetxController {
  var selectedPageIndex = 0.obs;

  bool get isLastPage => selectedPageIndex.value == onBoardingList.length - 1;
  var pageController = PageController();

  @override
  void onInit() {
    getOnBoardingData();
    super.onInit();
  }

  RxBool isLoading = true.obs;
  RxList<OnBoardingModel> onBoardingList = <OnBoardingModel>[].obs;

  // getOnBoardingData() async {
  //   onBoardingList.add(OnBoardingModel(image: "assets/images/onBoarding_1.svg", id: "1", description: "Manage your business, workers, and services – all in one place.", title: "Welcome to spideli-Provider!"));
  //   onBoardingList.add(OnBoardingModel(image: "assets/images/onBoarding_2.svg", id: "2", description: "Add services, assign tasks, and track progress effortlessly..", title: "Simplify Your Workflow"));
  //   onBoardingList.add(OnBoardingModel(image: "assets/images/onBoarding_3.svg", id: "3", description: "Add & manage workers, assign tasks, and boost collaboration.", title: "Build Your Dream Team"));
  //   update();
  //   isLoading.value = false;
  // }


  getOnBoardingData() async {
    await FireStoreUtils.getOnBoardingList().then((value) {
      onBoardingList.value = value;
      isLoading.value = false;
    });
    update();
    // None set up in the admin: straight to sign-in, not an empty page with
    // Skip / Next. It counts as done, as Skip did: the start asks for
    // onboarding before the account, so a signed-in user would otherwise be
    // sent back to sign-in at every start.
    if (onBoardingList.isEmpty) {
      await Preferences.setBoolean(Preferences.isFinishOnBoardingKey, true);
      Get.offAll(() => const AuthScreen());
    }
  }
}
