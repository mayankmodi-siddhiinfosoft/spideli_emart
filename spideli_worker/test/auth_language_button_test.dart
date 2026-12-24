import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliworker/controller/language_controller.dart';
import 'package:spideliworker/lang/app_fr.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/localization_service.dart';
import 'package:spideliworker/services/preferences.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/ui/login/login_screen.dart';
import 'package:spideliworker/utils/app_language.dart';
import 'package:spideliworker/utils/dark_theme_provider.dart';
import 'package:spideliworker/utils/default_language.dart';
import 'package:spideliworker/utils/language_offer.dart';

/// The language button of the Login screen (the Worker app has no Sign Up:
/// providers add their workers): a worker picks the app's language before
/// signing in, and the choice is the language screen's (same saved entry,
/// words), signed out and with every Firestore read refused. The app has
/// English and French words only: its Arabic file is not registered.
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    Get.locale = null;
    AppLanguage.startLocale = LocalizationService.locale;
    // Signed out: the security rules refuse what a signed-in user may read.
    FireStoreUtils.firestore = FakeFirebaseFirestore(securityRules: refuseAll);
  });

  tearDown(() {
    Get.reset();
    Get.locale = null;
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
      ChangeNotifierProvider(
        create: (_) => DarkThemeProvider(),
        child: GetMaterialApp(
          debugShowCheckedModeBanner: false,
          theme: DsTheme.light(),
          translations: LocalizationService(),
          locale: AppLanguage.startLocale,
          fallbackLocale: LocalizationService.locale,
          builder: EasyLoading.init(),
          home: pushed ? const Scaffold(body: SizedBox()) : screen(),
        ),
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

  test('the languages with real words: English and French', () {
    expect(LanguageOffer.withWords(LocalizationService().keys), {'en', 'fr'});
    expect(LanguageOffer.offered(withWords: LanguageOffer.withWords(LocalizationService().keys), inUse: 'en'), ['en', 'fr']);
  });

  for (final (String name, Widget Function() screen, String title, bool back) in [('Login', () => const LoginScreen(), 'Sign in to see the jobs assigned to you.', false)]) {
    group(name, () {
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
        expect(row('ar'), findsNothing);
        expect(find.text('Français'), findsOneWidget);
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
        expect(find.text(frFR[title]!), findsWidgets);
        expect(find.text(title), findsNothing);
        // What the language screen saves: the slug.
        expect(Preferences.getString(Preferences.languageKey), 'fr');

        // The language screen marks it.
        final FakeFirebaseFirestore db = FakeFirebaseFirestore();
        await db.collection('settings').doc('languages').set({
          'list': [
            {'slug': 'en', 'title': 'English', 'isActive': true, 'is_rtl': false},
            {'slug': 'fr', 'title': 'Français', 'isActive': true, 'is_rtl': false},
          ],
        });
        FireStoreUtils.firestore = db;
        final LanguageController profile = LanguageController();
        await tester.runAsync(() => profile.getLightDarkMode());
        expect(profile.selectedLanguage.value, 'fr');

        // The next start opens in French.
        Get.locale = null;
        await AppLanguage.prepare(read: () async => throw StateError('permission-denied'));
        expect(AppLanguage.startLocale.languageCode, 'fr');
      });

      testWidgets('no Arabic: the app has no Arabic words', (tester) async {
        useScreen(tester, const Size(390, 844));
        await pump(tester, screen);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(row('ar'), findsNothing);
      });

      for (final String slug in ['en', 'fr']) {
        testWidgets('in $slug at 320 dp and 1.3x text: no overflow, clear of the back button and the logo', (tester) async {
          AppLanguage.startLocale = Locale(slug);
          useScreen(tester, const Size(320, 640), textScale: 1.3);
          await pump(tester, screen, pushed: back);
          expect(tester.takeException(), isNull);
          final Rect rect = tester.getRect(button);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(320));
          if (back) expect(rect.overlaps(tester.getRect(find.byType(DsBackButton))), isFalse);
          for (final Element logo in logos.evaluate()) {
            expect(rect.overlaps(tester.getRect(find.byElementPredicate((e) => e == logo))), isFalse);
          }
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(row('fr'), findsOneWidget);
        });
      }

      for (final String slug in ['en', 'fr']) {
        testWidgets('tablet in $slug: at the top end, clear of the back button, the brand panel and its logo', (tester) async {
          AppLanguage.startLocale = Locale(slug);
          useScreen(tester, const Size(1180, 820));
          await pump(tester, screen, pushed: back);
          expect(tester.takeException(), isNull);
          final Rect rect = tester.getRect(button);
          // The top end: the right, the left in Arabic.
          if (slug == 'ar') {
            expect(rect.left, lessThan(80));
          } else {
            expect(rect.right, greaterThan(1180 - 80));
          }
          expect(rect.top, lessThan(80));
          if (back) expect(rect.overlaps(tester.getRect(find.byType(DsBackButton))), isFalse);
          for (final Element logo in logos.evaluate()) {
            expect(rect.overlaps(tester.getRect(find.byElementPredicate((e) => e == logo))), isFalse);
          }
        });
      }
    });
  }

  testWidgets('signed out, Firestore refused: the languages as last read, no wait, no message', (tester) async {
    // A start before kept the admin's list: French on.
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
