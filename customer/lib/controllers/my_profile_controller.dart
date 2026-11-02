import 'dart:developer';
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/theme_controller.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/website_account_deletion.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;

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

  /// Asks the website to delete the account (client point 84). With the
  /// customer's ID token it deletes `users/{uid}` and the Firebase sign-in
  /// itself; without it, it used to delete only its own records, and the
  /// email stayed taken. After its 200 the sign-in is checked
  /// ([WebsiteAccountDeletion.signInGone]).
  Future<WebsiteDeletion> deleteUserFromServer() async {
    final String base = (Constant.websiteUrl ?? '').trim().replaceFirst(RegExp(r'/+$'), '');
    final User? user = FirebaseAuth.instance.currentUser;
    if (base.isEmpty || user == null) return WebsiteDeletion.notDone;
    try {
      final String? token = await user.getIdToken();
      final http.Response response = await http
          .post(Uri.parse('$base/api/delete-user'), headers: {'Authorization': 'Bearer $token'}, body: {'uuid': user.uid})
          .timeout(const Duration(seconds: 30));
      log("deleteUserFromServer :: ${response.statusCode} ${response.body}");
      final WebsiteDeletion answer = WebsiteAccountDeletion.fromStatus(response.statusCode);
      if (answer != WebsiteDeletion.deleted) return answer;
      return await WebsiteAccountDeletion.signInGone(() => user.getIdToken(true)) ? WebsiteDeletion.deleted : WebsiteDeletion.notDone;
    } catch (e) {
      log("deleteUserFromServer :: $e");
      return WebsiteDeletion.notDone;
    }
  }
}
