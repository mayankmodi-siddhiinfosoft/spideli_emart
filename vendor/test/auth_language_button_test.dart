import 'dart:convert';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/app/auth_screen/login_screen.dart';
import 'package:vendor/app/auth_screen/signup_screen.dart';
import 'package:vendor/controller/change_language_controller.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/service/localization_service.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/app_language.dart';
import 'package:vendor/utils/default_language.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/language_offer.dart';
import 'package:vendor/utils/preferences.dart';

/// The language button of the Login and Sign Up screens: a store owner picks
/// the app's language before signing in, and the choice is the language
/// screen's (same saved entry, words, right to left for Arabic, dates),
/// signed out and with every Firestore read refused.
void main() {
  const String refuseAll = '''service cloud.firestore {
  match /databases/{database}/documents {
    match /{document=**} {
      allow read, write: if false;
    }
  }
}''';
  final Finder button = find.byKey(const ValueKey('auth-language-button'));
  Finder row(String slug) => find.byKey(ValueKey('auth-language-$slug'));
  final Finder logos = find.byWidgetPredicate((w) => w is Image && w.image is AssetImage);

  // As main() does: dates follow the language chosen.
  setUpAll(() => initializeDateFormatting());

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    Get.locale = null;
    AppLanguage.startLocale = LocalizationService.locale;
    // Signed out: the security rules refuse what a signed-in user may read.
    FireStoreUtils.fireStore = FakeFirebaseFirestore(securityRules: refuseAll);
  });

  tearDown(() {
    Get.reset();
    Get.locale = null;
    Intl.defaultLocale = null;
    AppLanguage.startLocale = LocalizationService.locale;
  });

  void useScreen(WidgetTester tester, Size size, {double textScale = 1}) {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// [screen] as the first screen, or opened from another one ([pushed]:
  /// with its back button).
  Future<void> pump(WidgetTester tester, Widget Function() screen, {bool pushed = false}) async {
    await tester.pumpWidget(
      GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        translations: LocalizationService(),
        locale: AppLanguage.startLocale,
        fallbackLocale: LocalizationService.locale,
        builder: EasyLoading.init(),
        home: pushed ? const Scaffold(body: SizedBox()) : screen(),
      ),
    );
    if (pushed) Get.to(screen);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String slug) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(row(slug));
    await tester.pumpAndSettle();
  }

  test('the languages with real words: English, French and Arabic, not the files a fifth translated', () {
    expect(LanguageOffer.withWords(LocalizationService().keys), {'en', 'fr', 'ar'});
    expect(LanguageOffer.offered(withWords: LanguageOffer.withWords(LocalizationService().keys), inUse: 'en'), ['en', 'fr', 'ar']);
  });

  for (final (String name, Widget Function() screen, String title, bool reads) in [
    ('Login', () => const LoginScreen(), 'Welcome Back! 👋', false),
    ('Sign Up', () => const SignupScreen(), 'Create an Account', false),
  ]) {
    group(name, () {
      setUp(() {
        if (reads) FireStoreUtils.fireStore = FakeFirebaseFirestore();
      });

      testWidgets('shows the button with the language in use, at the top end, labelled for screen readers', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen);
        expect(button, findsOneWidget);
        expect(find.descendant(of: button, matching: find.text('EN')), findsOneWidget);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        expect(find.bySemanticsLabel('App language'), findsOneWidget);
        final Rect rect = tester.getRect(button);
        expect(rect.top, lessThan(80));
        expect(rect.right, greaterThan(390 - 80));
      });

      testWidgets('the sheet lists the languages with words, the one in use marked', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('App language'), findsOneWidget);
        expect(row('en'), findsOneWidget);
        expect(row('fr'), findsOneWidget);
        expect(row('ar'), findsOneWidget);
        expect(row('de'), findsNothing);
        expect(find.text('Français'), findsOneWidget);
        expect(find.text('العربية'), findsOneWidget);
        expect(find.descendant(of: row('en'), matching: find.byIcon(Icons.check_circle_rounded)), findsOneWidget);
        expect(tester.getSemantics(row('en')), isSemantics(label: 'English', isButton: true, isSelected: true, hasTapAction: true));
      });

      testWidgets('French: the screen in French, the choice kept for the language screen and the next start', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen);
        expect(find.text(title), findsOneWidget);
        await choose(tester, 'fr');

        expect(Get.locale?.languageCode, 'fr');
        expect(find.descendant(of: button, matching: find.text('FR')), findsOneWidget);
        expect(find.text(trFR[title]!), findsWidgets);
        expect(find.text(title), findsNothing);
        expect(DefaultLanguage.chosen(Preferences.getString(Preferences.languageCodeKey)), 'fr');
        expect((jsonDecode(Preferences.getString(Preferences.languageCodeKey)) as Map)['isActive'], isTrue);
        // Dates follow, as from the language screen.
        expect(Intl.defaultLocale, 'fr');

        // The language screen marks it.
        FireStoreUtils.fireStore = FakeFirebaseFirestore();
        await FireStoreUtils.fireStore.collection('settings').doc('languages').set({
          'list': [
            {'slug': 'en', 'title': 'English', 'isActive': true, 'is_rtl': false},
            {'slug': 'fr', 'title': 'Français', 'isActive': true, 'is_rtl': false},
          ],
        });
        final ChangeLanguageController profile = ChangeLanguageController();
        await tester.runAsync(() => profile.getLanguage());
        expect(profile.selectedLanguage.value.slug, 'fr');

        // The next start opens in French.
        Get.locale = null;
        await AppLanguage.prepare(read: () async => throw StateError('permission-denied'));
        expect(AppLanguage.startLocale.languageCode, 'fr');
      });

      testWidgets('Arabic turns the layout right to left; the button moves to the top left', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen);
        await choose(tester, 'ar');

        expect(Get.locale?.languageCode, 'ar');
        expect(Directionality.of(tester.element(find.text(lnAr[title]!).first)), TextDirection.rtl);
        expect(tester.getRect(button).left, lessThan(80));
        expect(tester.takeException(), isNull);
      });

      for (final String slug in ['en', 'fr', 'ar']) {
        testWidgets('in $slug at 320 dp and 1.3x text: no overflow, clear of the back button and the logo', (tester) async {
          AppLanguage.startLocale = Locale(slug);
          useScreen(tester, const Size(320, 640), textScale: 1.3);
          await pump(tester, screen, pushed: true);
          expect(tester.takeException(), isNull);
          final Rect rect = tester.getRect(button);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(320));
          expect(rect.overlaps(tester.getRect(find.byType(DsBackButton))), isFalse);
          for (final Element logo in logos.evaluate()) {
            expect(rect.overlaps(tester.getRect(find.byElementPredicate((e) => e == logo))), isFalse);
          }
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(row('fr'), findsOneWidget);
        });
      }

      for (final String slug in ['en', 'ar']) {
        testWidgets('tablet in $slug: at the top end, clear of the back button, the brand panel and its logo', (tester) async {
          AppLanguage.startLocale = Locale(slug);
          useScreen(tester, const Size(1180, 820));
          await pump(tester, screen, pushed: true);
          expect(tester.takeException(), isNull);
          final Rect rect = tester.getRect(button);
          // The top end: the right, the left in Arabic.
          if (slug == 'ar') {
            expect(rect.left, lessThan(80));
          } else {
            expect(rect.right, greaterThan(1180 - 80));
          }
          expect(rect.top, lessThan(80));
          expect(rect.overlaps(tester.getRect(find.byType(DsBackButton))), isFalse);
          expect(logos, findsWidgets);
          for (final Element logo in logos.evaluate()) {
            expect(rect.overlaps(tester.getRect(find.byElementPredicate((e) => e == logo))), isFalse);
          }
        });
      }
    });
  }

  testWidgets('signed out, Firestore refused: the languages as last read, no wait, no message', (tester) async {
    // A start before kept the admin's list: Arabic switched off.
    await Preferences.setString(Preferences.languageSettingsKey, const DefaultLanguage(languages: {'en': true, 'fr': true, 'ar': false}).encode());
    // This start's read is refused by the rules.
    await tester.runAsync(() => AppLanguage.prepare());
    useScreen(tester, const Size(390, 844));
    await pump(tester, () => const LoginScreen());

    await tester.tap(button);
    await tester.pump();
    // Listed at once: nothing loads.
    expect(row('en'), findsOneWidget);
    expect(row('fr'), findsOneWidget);
    expect(row('ar'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();
    await tester.tap(row('fr'));
    await tester.pumpAndSettle();
    expect(Get.locale?.languageCode, 'fr');
    expect(EasyLoading.isShow, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one language only: no button', (tester) async {
    await Preferences.setString(Preferences.languageSettingsKey, const DefaultLanguage(languages: {'en': true}).encode());
    useScreen(tester, const Size(390, 844));
    await pump(tester, () => const LoginScreen());
    expect(button, findsNothing);
  });
}
