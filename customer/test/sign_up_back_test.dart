import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/auth_screens/sign_up_screen.dart';
import 'package:customer/screen_ui/auth_screens/widgets/auth_shell.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/preferences.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Back on Sign Up (23 Dec 2026): Login opens Sign Up with Get.offAll, so
/// Sign Up was the only page and Back (Android 14+ predictive Back) closed
/// the app. Back now goes to Login; opened over another page (the code
/// screen for a new phone number), Back still returns to that page.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    Get.locale = null;
    FireStoreUtils.fireStore = FakeFirebaseFirestore();
  });

  tearDown(() {
    Get.reset();
    Get.locale = null;
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        translations: LocalizationService(),
        locale: LocalizationService.locale,
        fallbackLocale: LocalizationService.locale,
        builder: EasyLoading.init(),
        home: home,
      ),
    );
    await tester.pumpAndSettle();
  }

  // The footer's "Sign up" / "Log in" link, as a tap on it does.
  void followFooterLink(WidgetTester tester) {
    final GestureRecognizer link = tester.widget<AuthFooterLink>(find.byType(AuthFooterLink)).recognizer;
    (link as TapGestureRecognizer).onTap!();
  }

  testWidgets('Login > Sign up > Back: Login again, not the app closed', (tester) async {
    await pump(tester, const LoginScreen());
    followFooterLink(tester);
    await tester.pumpAndSettle();
    expect(find.byType(SignUpScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(Navigator.of(tester.element(find.byType(SignUpScreen))).canPop(), isFalse);

    final bool handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue, reason: 'the app handles Back (else Android closes it)');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(SignUpScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sign Up as the only page (from the phone or code screens): Back opens Login', (tester) async {
    await pump(tester, const SignUpScreen());
    final bool handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(SignUpScreen), findsNothing);
  });

  testWidgets('Sign Up opened over another page: Back returns to that page', (tester) async {
    await pump(tester, const Scaffold(body: Text('code screen')));
    Get.to(() => const SignUpScreen());
    await tester.pumpAndSettle();
    expect(find.byType(SignUpScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('code screen'), findsOneWidget);
    expect(find.byType(SignUpScreen), findsNothing);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets('Sign Up > Log in link still opens Login', (tester) async {
    await pump(tester, const SignUpScreen());
    followFooterLink(tester);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(SignUpScreen), findsNothing);
  });
}
