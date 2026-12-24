import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:driver/controllers/change_language_controller.dart';
import 'package:driver/models/language_model.dart';
import 'package:driver/services/localization_service.dart';
import 'package:driver/utils/app_language.dart';
import 'package:driver/utils/default_language.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/preferences.dart';

/// Spec F26: the app opens in the language the user chose while it is active,
/// else in the admin's default (`settings/languages.defaultLanguage`), else as
/// it always did. The default is never saved as a choice.
void main() {
  const Map<String, bool?> allOn = {'en': true, 'fr': true, 'ar': true};
  const Set<String> words = {'en', 'fr', 'ar'};

  Map<String, dynamic> entry(String slug, {Object? isActive = true}) => {'title': slug == 'en' ? 'English' : slug, 'slug': slug, 'flag': '$slug.png', 'is_rtl': slug == 'ar', 'isActive': isActive};

  /// The document as the admin panel writes it.
  Map<String, dynamic> document({String? defaultLanguage, Set<String> off = const {}}) => {
    'list': [for (final String slug in allOn.keys) entry(slug, isActive: !off.contains(slug))],
    'defaultLanguage': ?defaultLanguage,
  };

  /// What the app's language screen saves.
  String screenSaves(String slug) => jsonEncode(LanguageModel.fromJson(entry(slug)));

  /// What the driver app saved by itself at the first start (main.dart before F26).
  const String automaticEnglish = '{"isActive":null,"slug":"en","title":"English","is_rtl":false,"flag":null}';

  group('the rule', () {
    String? resolve({String? chosen, DefaultLanguage? settings, Set<String> texts = words}) => DefaultLanguage.resolve(chosen: chosen, settings: settings, texts: texts);

    test('the choice comes first, the default next, else what the app always did', () {
      const DefaultLanguage french = DefaultLanguage(slug: 'fr', languages: allOn);
      expect(resolve(chosen: 'en', settings: french), 'en');
      expect(resolve(settings: french), 'fr');
      expect(resolve(settings: const DefaultLanguage(languages: allOn)), isNull);
      expect(resolve(), isNull);
    });

    test('a choice switched off or removed in the admin panel falls back', () {
      const Map<String, bool?> noArabic = {'en': true, 'fr': true, 'ar': false};
      expect(resolve(chosen: 'ar', settings: const DefaultLanguage(slug: 'fr', languages: noArabic)), 'fr');
      expect(resolve(chosen: 'ar', settings: const DefaultLanguage(languages: noArabic)), isNull);
      expect(resolve(chosen: 'ar', settings: const DefaultLanguage(slug: 'fr', languages: {'en': true, 'fr': true})), 'fr');
    });

    test('a list that is not known takes no choice away', () {
      expect(resolve(chosen: 'ar'), 'ar');
      expect(resolve(chosen: 'ar', settings: const DefaultLanguage(slug: 'fr')), 'ar');
      expect(resolve(chosen: 'ar', settings: const DefaultLanguage(slug: 'fr', languages: {'fr': true, 'ar': null})), 'ar', reason: 'nothing says it is off');
    });

    test('a default counts only when listed and active', () {
      expect(resolve(settings: const DefaultLanguage(slug: 'fr')), isNull, reason: 'no list');
      expect(resolve(settings: const DefaultLanguage(slug: 'fr', languages: {'en': true})), isNull, reason: 'not listed');
      expect(resolve(settings: const DefaultLanguage(slug: 'fr', languages: {'en': true, 'fr': false})), isNull);
      expect(resolve(settings: const DefaultLanguage(slug: 'fr', languages: {'en': true, 'fr': null})), isNull);
    });

    test('a language the app has no words for is skipped', () {
      expect(resolve(chosen: 'ar', settings: const DefaultLanguage(slug: 'fr', languages: allOn), texts: {'en', 'fr'}), 'fr');
      expect(resolve(settings: const DefaultLanguage(slug: 'ar', languages: allOn), texts: {'en', 'fr'}), isNull);
    });

    test('odd data counts as not set', () {
      for (final Object? data in [null, 'fr', 3, const [], const {}, {'list': 'fr', 'defaultLanguage': 7}, {'list': [null, 'fr', 4, {'slug': 9, 'isActive': true}, {'slug': ' '}], 'defaultLanguage': ' '}]) {
        final DefaultLanguage settings = DefaultLanguage.fromData(data);
        expect(settings.slug, isNull, reason: '$data');
        expect(settings.languages, isNull, reason: '$data');
        expect(resolve(chosen: 'fr', settings: settings), 'fr', reason: '$data');
      }
      final DefaultLanguage odd = DefaultLanguage.fromData({'defaultLanguage': 'fr', 'list': [{'slug': 'fr', 'isActive': 'true'}]});
      expect(resolve(settings: odd), isNull);
      expect(resolve(chosen: 'fr', settings: odd), 'fr');
    });

    test('what is kept on the device reads back the same', () {
      final DefaultLanguage settings = DefaultLanguage.fromData(document(defaultLanguage: 'fr', off: {'ar'}));
      expect(settings.slug, 'fr');
      expect(settings.languages, {'en': true, 'fr': true, 'ar': false});
      final DefaultLanguage kept = DefaultLanguage.decode(settings.encode())!;
      expect(kept.slug, 'fr');
      expect(kept.languages, settings.languages);
      for (final String saved in ['', 'x', 'null', '[]', '"fr"']) {
        expect(DefaultLanguage.decode(saved), isNull, reason: saved);
      }
      expect(DefaultLanguage.decode('{"default":1,"languages":2}')!.languages, isNull);
    });
  });

  group('what counts as a choice', () {
    test('a language saved by the language screen does', () {
      expect(DefaultLanguage.chosen(screenSaves('fr')), 'fr');
      expect(DefaultLanguage.chosen(screenSaves('en')), 'en');
      expect(DefaultLanguage.chosen('fr'), 'fr');
      expect(DefaultLanguage.chosen(jsonEncode(entry('en'))), 'en');
    });

    test('the English an install saved by itself does not', () {
      expect(DefaultLanguage.chosen(automaticEnglish), isNull);
      expect(DefaultLanguage.chosen(jsonEncode(LanguageModel(slug: 'en', isRtl: false, title: 'English').toJson())), isNull);
      // English picked in the language screen: an entry of the active list.
      expect(DefaultLanguage.chosen('{"isActive":true,"slug":"en","title":"English","is_rtl":false,"flag":null}'), 'en');
      expect(DefaultLanguage.chosen('{"isActive":true,"slug":"en","title":"English","is_rtl":false,"flag":"en.png"}'), 'en');
    });

    test('nothing readable is no choice', () {
      for (final String saved in ['', ' ', 'null', '3', '[]', '{}', '{"slug":null}', '{"slug":5}']) {
        expect(DefaultLanguage.chosen(saved), isNull, reason: saved);
      }
    });
  });

  group('a start', () {
    Future<void> start(Object? data) => AppLanguage.prepare(read: () async => data);
    Future<void> startOffline() => AppLanguage.prepare(read: () async => throw const SocketException('offline'));
    String slug() => AppLanguage.startLocale.languageCode;
    String savedChoice() => Preferences.getString(Preferences.languageCodeKey);
    Future<void> choose(String slug) => Preferences.setString(Preferences.languageCodeKey, screenSaves(slug));

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      Get.locale = null;
      AppLanguage.startLocale = LocalizationService.locale;
    });

    tearDown(() {
      Get.locale = null;
      AppLanguage.startLocale = LocalizationService.locale;
    });

    test('a fresh install opens in the default, and it is not saved as a choice', () async {
      await start(document(defaultLanguage: 'fr'));
      expect(slug(), 'fr');
      expect(savedChoice(), '');
    });

    test('a default changed later is followed by who never chose', () async {
      await start(document(defaultLanguage: 'fr'));
      await start(document(defaultLanguage: 'en'));
      expect(slug(), 'en');
    });

    test('a default taken away: as before', () async {
      await start(document(defaultLanguage: 'fr'));
      await start(document());
      expect(AppLanguage.startLocale, LocalizationService.locale);
      await startOffline();
      expect(AppLanguage.startLocale, LocalizationService.locale);
    });

    test('no default, no document, no connection: as before', () async {
      for (final Object? data in [document(), null]) {
        await start(data);
        expect(AppLanguage.startLocale, LocalizationService.locale);
      }
      await startOffline();
      expect(AppLanguage.startLocale, LocalizationService.locale);
      expect(savedChoice(), '');
    });

    test('offline, the last default read is used, then refreshed', () async {
      await start(document(defaultLanguage: 'fr'));
      await startOffline();
      expect(slug(), 'fr');
      await start(document(defaultLanguage: 'en'));
      await startOffline();
      expect(slug(), 'en');
    });

    test('a choice wins from then on, and comes back at each start', () async {
      await start(document(defaultLanguage: 'fr'));
      await choose('en');
      await start(document(defaultLanguage: 'fr'));
      expect(slug(), 'en');
      await startOffline();
      expect(slug(), 'en');
      expect(savedChoice(), screenSaves('en'));
    });

    test('a choice made inactive falls back, offline too, and is kept for when it is active again', () async {
      await choose('en');
      await start(document(defaultLanguage: 'fr', off: {'en'}));
      expect(slug(), 'fr');
      await startOffline();
      expect(slug(), 'fr');
      await start(document(defaultLanguage: 'fr'));
      expect(slug(), 'en');
    });

    test('a saved choice is kept when the list was never read', () async {
      await choose('fr');
      await startOffline();
      expect(slug(), 'fr');
    });

    test('an existing install with the automatic English follows the default', () async {
      await Preferences.setString(Preferences.languageCodeKey, automaticEnglish);
      await start(document(defaultLanguage: 'fr'));
      expect(slug(), 'fr');
      await startOffline();
      expect(slug(), 'fr');
      await choose('en');
      await start(document(defaultLanguage: 'fr'));
      expect(slug(), 'en');
    });

    test('a slow read does not hold the first screen, and counts at the next start', () async {
      final Completer<Object?> read = Completer();
      await AppLanguage.prepare(read: () => read.future, limit: const Duration(milliseconds: 20));
      expect(AppLanguage.startLocale, LocalizationService.locale);
      read.complete(document(defaultLanguage: 'fr'));
      await pumpEventQueue();
      expect(AppLanguage.startLocale, LocalizationService.locale, reason: 'never under an open screen');
      await startOffline();
      expect(slug(), 'fr');
    });

    test('a choice active at the last start waits for the settings too, and falls back at once when made inactive', () async {
      await choose('en');
      await start(document(defaultLanguage: 'fr'));
      expect(slug(), 'en');
      final Completer<Object?> read = Completer();
      bool ready = false;
      final Future<void> starting = AppLanguage.prepare(read: () => read.future, limit: const Duration(hours: 1)).then((_) {
        ready = true;
      });
      await pumpEventQueue();
      expect(ready, isFalse);
      read.complete(document(defaultLanguage: 'fr', off: {'en'}));
      await starting;
      expect(slug(), 'fr');
      expect(savedChoice(), screenSaves('en'));
    });

    test('with a choice and no connection, the last list read decides', () async {
      await choose('en');
      await start(document(defaultLanguage: 'fr'));
      await startOffline();
      expect(slug(), 'en');
      await start(document(defaultLanguage: 'fr', off: {'en'}));
      await startOffline();
      expect(slug(), 'fr');
    });

    test('with a choice, a list read too late counts at the next start only', () async {
      await choose('en');
      await start(document(defaultLanguage: 'fr'));
      final Completer<Object?> read = Completer();
      await AppLanguage.prepare(read: () => read.future, limit: const Duration(milliseconds: 20));
      expect(slug(), 'en', reason: 'the last list read');
      read.complete(document(defaultLanguage: 'fr', off: {'en'}));
      await pumpEventQueue();
      expect(slug(), 'en', reason: 'never under an open screen');
      await startOffline();
      expect(slug(), 'fr');
    });

    test('odd data on the device never stops the start', () async {
      await Preferences.setString(Preferences.languageCodeKey, '{"slug"');
      await Preferences.setString(Preferences.languageSettingsKey, '{"default"');
      await start(document(defaultLanguage: 'fr'));
      expect(slug(), 'fr');
    });

    test('the words of this app', () async {
      expect(AppLanguage.texts, {'en', 'fr', 'zh', 'ja', 'hi', 'de', 'pt', 'ru', 'ar'});
    });

    test('the settings come from settings/languages', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('settings').doc('languages').set(document(defaultLanguage: 'fr'));
      await AppLanguage.prepare();
      expect(slug(), 'fr');
    });

    test('the language screen selects the language in use', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.collection('settings').doc('languages').set(document(defaultLanguage: 'fr'));
      await AppLanguage.prepare();
      final ChangeLanguageController controller = ChangeLanguageController();
      await controller.getLanguage();
      expect(controller.selectedLanguage.value.slug, 'fr');
      // Changed since.
      Get.locale = const Locale('en');
      final ChangeLanguageController again = ChangeLanguageController();
      await again.getLanguage();
      expect(again.selectedLanguage.value.slug, 'en');
      expect(savedChoice(), '', reason: 'showing it is not choosing it');
    });

    testWidgets('the first frame is already in the default', (tester) async {
      await tester.runAsync(() => start(document(defaultLanguage: 'fr')));
      await tester.pumpWidget(GetMaterialApp(translations: LocalizationService(), locale: AppLanguage.startLocale, fallbackLocale: LocalizationService.locale, home: Builder(builder: (_) => Text('Cancel'.tr))));
      expect(find.text('Annuler'), findsOneWidget);
    });

    testWidgets('the phone changing its language while the app runs changes nothing', (tester) async {
      await tester.runAsync(() => start(document(defaultLanguage: 'fr')));
      // GetX's root controller registers once: a new one, as in a new process.
      Get.resetRootNavigator();
      bool? removed;
      await tester.pumpWidget(
        GetMaterialApp(
          translations: LocalizationService(),
          locale: AppLanguage.startLocale,
          fallbackLocale: LocalizationService.locale,
          onReady: () => removed = WidgetsBinding.instance.removeObserver(Get.rootController),
          home: Builder(builder: (_) => Text('Cancel'.tr)),
        ),
      );
      expect(removed, isTrue, reason: 'GetX was listening to the phone');
      expect(Get.deviceLocale?.languageCode, isNot('fr'), reason: 'what GetX would change to');
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
      // GetX would change it on a zero timer.
      await tester.pump(const Duration(seconds: 1));
      expect(Get.locale, const Locale('fr'));
      expect(find.text('Annuler'), findsOneWidget);
    });

    testWidgets('an Arabic default reads from the right', (tester) async {
      await tester.runAsync(() => start(document(defaultLanguage: 'ar')));
      late TextDirection direction;
      await tester.pumpWidget(
        GetMaterialApp(
          translations: LocalizationService(),
          locale: AppLanguage.startLocale,
          fallbackLocale: LocalizationService.locale,
          home: Builder(
            builder: (context) {
              direction = Directionality.of(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(direction, TextDirection.rtl);
    });
  });

  group('the app', () {
    // The language screen and the sign-in screens' language button both
    // save through LanguageChoice.apply, nothing else.
    test('only LanguageChoice (the language screen, the sign-in language button) saves a choice', () {
      final RegExp saves = RegExp(r'set\w*\(\s*Preferences\.languageCodeKey\b');
      final List<String> found = [
        for (final File file in Directory('lib').listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('.dart') && saves.hasMatch(file.readAsStringSync())) file.path,
      ];
      expect(found, ['lib/utils/language_choice.dart']);
    });

    test('the language is settled before the first screen', () {
      final String main = File('lib/main.dart').readAsStringSync();
      final int prepared = main.indexOf('await AppLanguage.prepare();');
      expect(prepared, greaterThan(main.indexOf('Preferences.initPref()')));
      expect(prepared, greaterThan(main.indexOf('FireStoreUtils.instance.init(')));
      expect(prepared, lessThan(main.indexOf('\n  runApp(')));
      expect(main, contains(RegExp(r'[^k]locale: AppLanguage\.startLocale,')));
      expect(main, contains('onReady: () => WidgetsBinding.instance.removeObserver(Get.rootController),'), reason: 'the phone changing its language changes nothing');
    });
  });
}
