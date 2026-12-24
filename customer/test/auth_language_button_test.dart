import 'dart:convert';

import 'package:customer/controllers/change_language_controller.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/auth_screens/sign_up_screen.dart';
import 'package:customer/screen_ui/auth_screens/widgets/auth_shell.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/app_language.dart';
import 'package:customer/utils/default_language.dart';
import 'package:customer/utils/language_offer.dart';
import 'package:customer/utils/preferences.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:shared_preferences/shared_preferences.dart';

/// The language button of the Login and Sign Up screens: a user picks the
/// app's language before signing in, and the choice is the language screen's
/// (same saved entry, words, right to left for Arabic, dates), signed out
/// and with every Firestore read refused.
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

  Future<void> pump(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        translations: LocalizationService(),
        locale: AppLanguage.startLocale,
        fallbackLocale: LocalizationService.locale,
        builder: EasyLoading.init(),
        home: screen,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String slug) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(row(slug));
    await tester.pumpAndSettle();
  }

  group('the languages', () {
    test('only those with real words: English and each language translating half of it', () {
      final Map<String, String> english = {for (int i = 0; i < 10; i++) 'k$i': 'word $i'};
      final Set<String> slugs = LanguageOffer.withWords({
        'en_US': english,
        'fr': {for (int i = 0; i < 10; i++) 'k$i': 'mot $i'},
        'de': {for (int i = 0; i < 10; i++) 'k$i': i < 2 ? 'Wort $i' : 'word $i'}, // a fifth: English
        'ar': {for (int i = 0; i < 5; i++) 'k$i': 'كلمة $i'},
      });
      expect(slugs, {'en', 'fr', 'ar'});
      expect(LanguageOffer.withWords(LocalizationService().keys), {'en', 'fr', 'ar'});
    });

    test('English first; what the admin switched off is left out, never the one in use', () {
      const DefaultLanguage settings = DefaultLanguage(languages: {'en': true, 'fr': true, 'ar': false});
      expect(LanguageOffer.offered(withWords: {'ar', 'fr', 'en'}, inUse: 'en'), ['en', 'fr', 'ar']);
      expect(LanguageOffer.offered(withWords: {'ar', 'fr', 'en'}, settings: settings, inUse: 'en'), ['en', 'fr']);
      expect(LanguageOffer.offered(withWords: {'ar', 'fr', 'en'}, settings: settings, inUse: 'ar'), ['en', 'fr', 'ar']);
      // Not in the admin's list at all: not offered, as at the next start.
      expect(
        LanguageOffer.offered(
          withWords: {'ar', 'fr', 'en'},
          settings: const DefaultLanguage(languages: {'en': true, 'fr': true}),
          inUse: 'fr',
        ),
        ['en', 'fr'],
      );
      expect(LanguageOffer.nameOf('fr'), 'Français');
      expect(LanguageOffer.isRtl('ar'), isTrue);
    });
  });

  for (final (String name, Widget Function() screen) in [('Login', () => const LoginScreen()), ('Sign Up', () => const SignUpScreen())]) {
    group(name, () {
      testWidgets('shows the button with the language in use, labelled for screen readers', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen());
        expect(button, findsOneWidget);
        expect(find.descendant(of: button, matching: find.text('EN')), findsOneWidget);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        expect(find.bySemanticsLabel('App language'), findsOneWidget);
        // At the top end, before Skip.
        expect(tester.getRect(button).right, lessThanOrEqualTo(tester.getRect(find.byType(AuthSkipButton)).left));
        expect(tester.getRect(button).top, lessThan(80));
      });

      testWidgets('the sheet lists the languages with words, the one in use marked', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen());
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('App language'), findsOneWidget);
        expect(row('en'), findsOneWidget);
        expect(row('fr'), findsOneWidget);
        expect(row('ar'), findsOneWidget);
        expect(find.text('Français'), findsOneWidget);
        expect(find.text('العربية'), findsOneWidget);
        expect(find.descendant(of: row('en'), matching: find.byIcon(Icons.check_circle_rounded)), findsOneWidget);
        expect(find.descendant(of: row('fr'), matching: find.byIcon(Icons.check_circle_rounded)), findsNothing);
        expect(tester.getSemantics(row('en')), isSemantics(label: 'English', isButton: true, hasSelectedState: true, isSelected: true, isInMutuallyExclusiveGroup: true, hasTapAction: true));
      });

      testWidgets('French: the screen in French, the choice kept for the language screen and the next start', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen());
        await choose(tester, 'fr');

        expect(Get.locale?.languageCode, 'fr');
        expect(find.descendant(of: button, matching: find.text('FR')), findsOneWidget);
        expect(find.text(frFR['Skip']!), findsOneWidget);
        expect(find.text('Skip'), findsNothing);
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
        await pump(tester, screen());
        await choose(tester, 'ar');

        expect(Get.locale?.languageCode, 'ar');
        expect(Directionality.of(tester.element(find.byType(AuthSkipButton))), TextDirection.rtl);
        expect(find.text(arAR['Skip']!), findsOneWidget);
        expect(tester.getRect(button).left, lessThan(195));
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('signed out, Firestore refused: the languages as last read, no wait, no message', (tester) async {
    // A start before kept the admin's list: Arabic switched off.
    await Preferences.setString(Preferences.languageSettingsKey, const DefaultLanguage(languages: {'en': true, 'fr': true, 'ar': false}).encode());
    // This start's read is refused by the rules.
    await tester.runAsync(() => AppLanguage.prepare());
    useScreen(tester, const Size(390, 844));
    await pump(tester, const LoginScreen());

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
    await pump(tester, const LoginScreen());
    expect(button, findsNothing);
  });

  for (final String slug in ['en', 'fr', 'ar']) {
    for (final (String name, Widget Function() screen) in [('Login', () => const LoginScreen()), ('Sign Up', () => const SignUpScreen())]) {
      testWidgets('$name in $slug at 320 dp and 1.3x text: no overflow, nothing covered', (tester) async {
        AppLanguage.startLocale = Locale(slug);
        useScreen(tester, const Size(320, 640), textScale: 1.3);
        await pump(tester, screen());
        expect(tester.takeException(), isNull);
        final Rect rect = tester.getRect(button);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
        expect(rect.overlaps(tester.getRect(find.byType(AuthSkipButton))), isFalse);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(row('fr'), findsOneWidget);
      });
    }
  }

  for (final String slug in ['en', 'ar']) {
    testWidgets('tablet in $slug: the button at the top end of the form, clear of the brand panel and its logo', (tester) async {
      AppLanguage.startLocale = Locale(slug);
      useScreen(tester, const Size(1180, 820));
      await pump(tester, const LoginScreen());
      expect(tester.takeException(), isNull);
      final Rect rect = tester.getRect(button);
      final Rect panel = tester.getRect(find.byType(AuthBrandPanel));
      expect(rect.overlaps(panel), isFalse);
      // The top end of the form: the right, the left in Arabic (the panel moves right).
      if (slug == 'ar') {
        expect(rect.left, lessThan(200));
      } else {
        expect(rect.right, greaterThan(1180 - 200));
      }
      expect(rect.top, lessThan(80));
    });
  }
}
