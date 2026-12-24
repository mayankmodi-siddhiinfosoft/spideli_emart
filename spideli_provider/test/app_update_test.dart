import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';
import 'package:spideliprovider/ui/update_required/update_required_screen.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/app_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:in_app_update/in_app_update.dart';

/// Client point 81: users must update once a newer version is in the store.
/// Android asks Google Play (in-app update, the full-screen one at once);
/// iOS asks the App Store's lookup. Nothing that cannot be read ever blocks.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppUpdateInfo info(UpdateAvailability a, {bool immediate = true}) => AppUpdateInfo(
        updateAvailability: a,
        immediateUpdateAllowed: immediate,
        immediateAllowedPreconditions: null,
        flexibleUpdateAllowed: true,
        flexibleAllowedPreconditions: null,
        availableVersionCode: 13,
        installStatus: InstallStatus.unknown,
        packageName: 'com.app.spideli.customer.services',
        clientVersionStalenessDays: 2,
        updatePriority: 0,
      );

  late List<Uri> opened;
  late int playUpdates;

  setUp(() {
    AppUpdate.reset();
    opened = [];
    playUpdates = 0;
    AppUpdate.installedSource = () async => const InstalledApp(version: '1.0.7', build: '12', id: 'com.app.spideli.customer.services');
    AppUpdate.open = (uri) async {
      opened.add(uri);
      return true;
    };
  });

  tearDown(AppUpdate.reset);

  group('versions', () {
    test('compares number by number, builds and text left out', () {
      expect(AppUpdate.compare('1.0.10', '1.0.9'), 1);
      expect(AppUpdate.compare('1.1', '1.1.0'), 0);
      expect(AppUpdate.compare('1.0.7+12', '1.0.7'), 0);
      expect(AppUpdate.compare('2.0', '10.0'), -1);
      expect(AppUpdate.compare('1.0.8-beta', '1.0.7'), 1);
    });

    test('an update is needed only for a newer store version this iOS can run', () {
      expect(AppUpdate.needsUpdate(installed: '1.0.7', store: '1.0.8'), isTrue);
      expect(AppUpdate.needsUpdate(installed: '1.0.7', store: '1.0.7'), isFalse);
      expect(AppUpdate.needsUpdate(installed: '1.0.8', store: '1.0.7'), isFalse, reason: 'a build ahead of the store (testers) is never blocked');
      expect(AppUpdate.needsUpdate(installed: '1.0.7', store: '1.0.8', minimumOs: '17.0', os: '16.7'), isFalse, reason: 'an iPhone too old for the new version keeps its version');
      expect(AppUpdate.needsUpdate(installed: '1.0.7', store: '1.0.8', minimumOs: '15.0', os: '17.4'), isTrue);
      expect(AppUpdate.needsUpdate(installed: '', store: '1.0.8'), isFalse);
    });

    test('the installed version as the profile shows it', () async {
      expect(await AppUpdate.installedLabel(), '1.0.7 (12)');
      expect(const InstalledApp(version: '1.0.7').label, '1.0.7');
      AppUpdate.reset();
      AppUpdate.installedSource = () async => throw MissingPluginException();
      expect(await AppUpdate.installedLabel(), '', reason: 'never the admin\'s "app_version" (6.8) again');
    });
  });

  group('Android: Google Play', () {
    setUp(() {
      AppUpdate.isAndroid = () => true;
      AppUpdate.isIOS = () => false;
      AppUpdate.playUpdate = () async {
        playUpdates++;
        return AppUpdateResult.userDeniedUpdate;
      };
    });

    test('a newer version on Play: the full-screen update at once; left, the app stays blocked', () async {
      AppUpdate.playCheck = () async => info(UpdateAvailability.updateAvailable);
      expect(await AppUpdate.check(), UpdateNeed.required);
      expect(playUpdates, 1);
    });

    test('updated through Play: the app opens', () async {
      AppUpdate.playCheck = () async => info(UpdateAvailability.updateAvailable);
      AppUpdate.playUpdate = () async => AppUpdateResult.success;
      expect(await AppUpdate.check(), UpdateNeed.none);
    });

    test('an update started before the app was closed is resumed', () async {
      AppUpdate.playCheck = () async => info(UpdateAvailability.developerTriggeredUpdateInProgress, immediate: false);
      expect(await AppUpdate.check(), UpdateNeed.required);
      expect(playUpdates, 1);
    });

    test('a newer version Play will not install in-app still blocks (the button opens Play)', () async {
      AppUpdate.playCheck = () async => info(UpdateAvailability.updateAvailable, immediate: false);
      expect(await AppUpdate.check(), UpdateNeed.required);
      expect(playUpdates, 0);
    });

    test('no update, or Play cannot be asked (test APK, no Play, offline, slow): the app opens', () async {
      AppUpdate.playCheck = () async => info(UpdateAvailability.updateNotAvailable);
      expect(await AppUpdate.check(), UpdateNeed.none);
      AppUpdate.playCheck = () async => throw PlatformException(code: 'TASK_FAILURE', message: 'Install Error(-10): The app is not owned by any user on this device.');
      expect(await AppUpdate.check(), UpdateNeed.none);
      AppUpdate.playCheck = () => Future<AppUpdateInfo>.delayed(const Duration(seconds: 1), () => info(UpdateAvailability.updateAvailable));
      expect(await AppUpdate.check(limit: const Duration(milliseconds: 10)), UpdateNeed.none);
      expect(playUpdates, 0);
    });

    test('a Play update that throws keeps the app blocked', () async {
      AppUpdate.playCheck = () async => info(UpdateAvailability.updateAvailable);
      AppUpdate.playUpdate = () async => throw PlatformException(code: 'TASK_FAILURE');
      expect(await AppUpdate.check(), UpdateNeed.required);
    });

    test('"Update now": Play\'s update again, else Play\'s page in the Play app, else on the web', () async {
      AppUpdate.playCheck = () async => info(UpdateAvailability.updateAvailable);
      AppUpdate.playUpdate = () async => AppUpdateResult.success;
      expect(await AppUpdate.update(), isTrue);
      AppUpdate.playUpdate = () async => AppUpdateResult.userDeniedUpdate;
      expect(await AppUpdate.update(), isTrue);
      expect(opened, isEmpty, reason: 'left Play\'s screen: no second store screen, this one stays');
      AppUpdate.playUpdate = () async => AppUpdateResult.inAppUpdateFailed;
      expect(await AppUpdate.update(), isTrue);
      expect(opened.single.toString(), 'market://details?id=com.app.spideli.customer.services');
      opened.clear();
      AppUpdate.open = (uri) async {
        opened.add(uri);
        return uri.scheme == 'https';
      };
      expect(await AppUpdate.update(), isTrue);
      expect(opened.last.toString(), 'https://play.google.com/store/apps/details?id=com.app.spideli.customer.services');
    });
  });

  group('iOS: App Store', () {
    String? asked;
    setUp(() {
      asked = null;
      AppUpdate.isAndroid = () => false;
      AppUpdate.isIOS = () => true;
      AppUpdate.iosVersion = () => '17.4';
      AppUpdate.installedSource = () async => const InstalledApp(version: '1.0.7', build: '12', id: 'com.app.spideli.customer.services');
    });

    test('a newer version in the App Store blocks; "Update now" opens its page', () async {
      AppUpdate.appStoreRelease = (id) async {
        asked = id;
        return const StoreRelease(version: '1.0.8', url: 'https://apps.apple.com/cm/app/spideli/id123', minimumOs: '15.0');
      };
      expect(await AppUpdate.check(), UpdateNeed.required);
      expect(asked, 'com.app.spideli.customer.services');
      expect(await AppUpdate.update(), isTrue);
      expect(opened.single.toString(), 'https://apps.apple.com/cm/app/spideli/id123');
    });

    test('the same version, no listing, or a slow lookup: the app opens', () async {
      AppUpdate.appStoreRelease = (id) async => const StoreRelease(version: '1.0.7');
      expect(await AppUpdate.check(), UpdateNeed.none);
      AppUpdate.appStoreRelease = (id) async => null;
      expect(await AppUpdate.check(), UpdateNeed.none);
      AppUpdate.appStoreRelease = (id) => Future<StoreRelease?>.delayed(const Duration(seconds: 1), () => const StoreRelease(version: '9.9'));
      expect(await AppUpdate.check(limit: const Duration(milliseconds: 10)), UpdateNeed.none);
    });

    test('Apple\'s lookup is read: version, page, oldest iOS', () {
      final StoreRelease? r = AppUpdate.parseLookup('{"resultCount":1,"results":[{"version":"1.0.8","trackViewUrl":"https://apps.apple.com/app/id1","minimumOsVersion":"15.0"}]}');
      expect([r?.version, r?.url, r?.minimumOs], ['1.0.8', 'https://apps.apple.com/app/id1', '15.0']);
      expect(AppUpdate.parseLookup('{"resultCount":0,"results":[]}'), isNull);
      expect(AppUpdate.parseLookup('<html>'), isNull);
    });
  });

  test('desktop and tests never block', () async {
    AppUpdate.isAndroid = () => false;
    AppUpdate.isIOS = () => false;
    expect(await AppUpdate.check(), UpdateNeed.none);
  });

  test('asked again when the app comes back to the front hours later', () async {
    AppUpdate.isAndroid = () => true;
    AppUpdate.isIOS = () => false;
    DateTime t = DateTime(2026, 12, 22, 9);
    AppUpdate.now = () => t;
    int asks = 0;
    AppUpdate.playCheck = () async {
      asks++;
      return info(asks == 1 ? UpdateAvailability.updateNotAvailable : UpdateAvailability.updateAvailable, immediate: false);
    };
    expect(await AppUpdate.check(), UpdateNeed.none);
    int shown = 0;
    AppUpdate.watch(() => shown++);
    t = t.add(const Duration(hours: 1));
    AppUpdate.resumedForTest();
    await Future<void>.delayed(Duration.zero);
    expect(asks, 1, reason: 'not again within ${AppUpdate.recheckAfter.inHours} h');
    t = t.add(const Duration(hours: 6));
    AppUpdate.resumedForTest();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(asks, 2);
    expect(shown, 1);
  });

  group('the first screen trying again (offline, profile not read)', () {
    late int asks;
    setUp(() {
      asks = 0;
      AppUpdate.isAndroid = () => true;
      AppUpdate.isIOS = () => false;
      AppUpdate.playUpdate = () async {
        playUpdates++;
        return AppUpdateResult.userDeniedUpdate;
      };
    });

    test('keeps the store\'s answer: no second wait, no second Play screen', () async {
      AppUpdate.playCheck = () async {
        asks++;
        return info(UpdateAvailability.updateAvailable);
      };
      expect(await AppUpdate.atStart(), UpdateNeed.required);
      expect(await AppUpdate.atStart(), UpdateNeed.required);
      expect([asks, playUpdates], [1, 1]);
      AppUpdate.reset();
      AppUpdate.isAndroid = () => true;
      AppUpdate.isIOS = () => false;
      AppUpdate.playCheck = () async {
        asks++;
        return info(UpdateAvailability.updateNotAvailable);
      };
      expect(await AppUpdate.atStart(), UpdateNeed.none);
      expect(await AppUpdate.atStart(), UpdateNeed.none);
      expect(asks, 2);
    });

    test('an error or a time-out is no answer: asked again on the next try', () async {
      AppUpdate.playCheck = () async {
        asks++;
        throw PlatformException(code: 'TASK_FAILURE');
      };
      expect(await AppUpdate.atStart(), UpdateNeed.none);
      AppUpdate.playCheck = () async {
        asks++;
        return info(UpdateAvailability.unknown);
      };
      expect(await AppUpdate.atStart(), UpdateNeed.none);
      AppUpdate.playCheck = () async {
        asks++;
        return info(UpdateAvailability.updateAvailable);
      };
      expect(await AppUpdate.atStart(), UpdateNeed.required);
      expect(asks, 3);
    });

    test('coming back from Play\'s screen, or a second caller, shares the running check', () async {
      AppUpdate.playCheck = () async {
        asks++;
        return info(UpdateAvailability.updateAvailable);
      };
      int shown = 0;
      AppUpdate.watch(() => shown++);
      final Future<UpdateNeed> first = AppUpdate.check();
      final Future<UpdateNeed> second = AppUpdate.check();
      AppUpdate.resumedForTest();
      expect(await first, UpdateNeed.required);
      expect(await second, UpdateNeed.required);
      AppUpdate.resumedForTest();
      await Future<void>.delayed(Duration.zero);
      expect([asks, playUpdates, shown], [1, 1, 0]);
    });
  });

  group('the "Update required" screen', () {
    Future<void> open(WidgetTester tester, {Locale locale = const Locale('en', 'US'), Size size = const Size(390, 844), double textScale = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': lnAr},
        locale: locale,
        fallbackLocale: const Locale('en', 'US'),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: child!),
        home: const UpdateRequiredScreen(),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('says why, shows this version and updates; a failure says so', (tester) async {
      AppUpdate.isAndroid = () => true;
      AppUpdate.isIOS = () => false;
      AppUpdate.playCheck = () async => throw PlatformException(code: 'x');
      AppUpdate.open = (uri) async {
        opened.add(uri);
        return false;
      };
      await open(tester);
      expect(find.text('Update required'), findsOneWidget);
      expect(AppUpdate.blocking, isTrue, reason: 'notification taps and offers open nothing over it');
      expect(find.text('Your version: 1.0.7 (12)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('update_now')));
      await tester.pumpAndSettle();
      expect(opened.length, 2, reason: 'Play app, then the web page');
      expect(find.byKey(const Key('update_failed')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(AppUpdate.blocking, isFalse);
    });

    testWidgets('Back does not reach the app behind it', (tester) async {
      final List<MethodCall> calls = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(UpdateRequiredScreen), findsOneWidget);
      expect(calls.map((c) => c.method), contains('SystemNavigator.pop'), reason: 'Back leaves the app');
    });

    for (final (String name, Locale locale, String title) in [
      ('French', const Locale('fr', 'FR'), 'Mise à jour requise'),
      ('Arabic', const Locale('ar', 'AR'), 'التحديث مطلوب'),
    ]) {
      testWidgets('$name, 320 dp at 1.3x text: translated, nothing overflows', (tester) async {
        await open(tester, locale: locale, size: const Size(320, 568), textScale: 1.3);
        expect(find.text(title), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
