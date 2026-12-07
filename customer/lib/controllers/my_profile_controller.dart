import 'package:customer/controllers/theme_controller.dart';
import 'package:customer/utils/preferences.dart';
import 'package:get/get.dart';

class MyProfileController extends GetxController {
  RxBool isLoading = true.obs;

  RxString isDarkMode = "Light".obs; // For UI text
  RxBool isDarkModeSwitch = false.obs; // For switch widget

  @override
  void onInit() {
    getTheme();
    super.onInit();
  }

  void getTheme() {
    bool isDark = Preferences.getBoolean(Preferences.themKey);
    isDarkMode.value = isDark ? "Dark" : "Light";
    isDarkModeSwitch.value = isDark;
    isLoading.value = false;
  }

  void toggleDarkMode(bool value) {
    isDarkModeSwitch.value = value;
    isDarkMode.value = value ? "Dark" : "Light";
    Preferences.setBoolean(Preferences.themKey, value);

    // Update ThemeController for instant app theme change
    if (Get.isRegistered<ThemeController>()) {
      final themeController = Get.find<ThemeController>();
      themeController.isDark.value = value;
    }
  }
}
