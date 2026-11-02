import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/theme_controller.dart';
import 'package:customer/screen_ui/multi_vendor_service/profile_screen/profile_screen.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The profile opened from the home's menu bar, where no service is chosen
/// (`Constant.sectionConstantModel` is null): it crashed with "Null check
/// operator used on a null value" on its Dining group.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    Get.put(ThemeController());
    Constant.sectionConstantModel = null;
    Constant.userModel = null;
  });
  tearDown(Get.reset);

  testWidgets('opens with no service chosen, without the Dining group', (tester) async {
    await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const ProfileScreen()));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    expect(find.text('Dining'), findsNothing);
  });
}
