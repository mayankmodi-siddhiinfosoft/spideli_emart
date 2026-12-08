// Spec F53: "Share app" and "Rate the app" with the store links the admin
// set for this app (settings/appLinks, apps.driver).
import 'dart:io';

import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/app_links.dart';
import 'package:driver/widget/app_link_actions.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

const String _app = AppLinks.driver;
const String _package = 'com.spideli.driver';
const String _play = 'https://play.google.com/store/apps/details?id=$_package';
const String _apple = 'https://apps.apple.com/cm/app/spideli/id6478123456';
const Map<String, Map<String, String>> _words = {'en_US': enUS, 'fr_FR': trFR, 'ar_AR': lnAr};
const String _notAvailableFr = 'Le lien du store n’est pas encore disponible.';

void main() {
  final Future<bool> Function(Uri) realOpen = AppLinks.open;
  final Future<void> Function(String, Rect?) realShare = AppLinks.shareMenu;
  late FakeFirebaseFirestore db;
  late List<Uri> opened;
  late List<String> shared;
  late List<Rect?> origins;

  Future<void> saveLinks({String play = _play, String apple = _apple}) => db.doc('settings/appLinks').set({
    'apps': {
      _app: {'playStore': play, 'appStore': apple},
      'provider': {'playStore': 'https://play.google.com/store/apps/details?id=other', 'appStore': ''},
    },
    'shareMessage': {'en': 'Check out Spideli!', 'fr': 'Découvrez Spideli !', 'ar': 'اكتشف Spideli!'},
  });

  setUp(() async {
    EasyLoading.instance.animationDuration = Duration.zero;
    db = FakeFirebaseFirestore();
    AppLinks.db = () => db;
    AppLinks.reset();
    opened = [];
    shared = [];
    origins = [];
    AppLinks.open = (Uri uri) async {
      opened.add(uri);
      return true;
    };
    AppLinks.shareMenu = (String text, Rect? origin) async {
      shared.add(text);
      origins.add(origin);
    };
    await saveLinks();
  });

  tearDown(() {
    AppLinks.open = realOpen;
    AppLinks.shareMenu = realShare;
    AppLinks.reset();
    Get.reset();
  });

  Future<void> pump(WidgetTester tester, {Locale locale = const Locale('fr', 'FR')}) async {
    await tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: _words,
        locale: locale,
        builder: EasyLoading.init(),
        home: Scaffold(
          body: Column(
            children: [
              TextButton(onPressed: AppLinkActions.share, child: const Text('share')),
              TextButton(onPressed: AppLinkActions.rate, child: const Text('rate')),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> tapAndSettle(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  testWidgets("Share app: the phone's share menu at once, with the admin's message in the app's language and both links", (tester) async {
    await pump(tester);
    await tapAndSettle(tester, 'share');
    expect(shared, ['Découvrez Spideli !\n\nGoogle Play : $_play\nApp Store : $_apple']);
    // No sheet of the app's own first; on an iPad the menu points from the
    // middle of the screen.
    expect(find.byType(BottomSheet), findsNothing);
    final Size screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(origins, [Rect.fromCenter(center: screen.center(Offset.zero), width: 1, height: 1)]);
  });

  testWidgets('Share app in English', (tester) async {
    await pump(tester, locale: const Locale('en', 'US'));
    await tapAndSettle(tester, 'share');
    expect(shared, ['Check out Spideli!\n\nGoogle Play: $_play\nApp Store: $_apple']);
  });

  testWidgets('Share app in Arabic', (tester) async {
    await pump(tester, locale: const Locale('ar', 'AR'));
    await tapAndSettle(tester, 'share');
    expect(shared, ['اكتشف Spideli!\n\n${lnAr[AppLinks.googlePlayLabel]} $_play\n${lnAr[AppLinks.appStoreLabel]} $_apple']);
  });

  testWidgets("no document yet: the app's own message, and no store line", (tester) async {
    await db.doc('settings/appLinks').delete();
    await pump(tester);
    await tapAndSettle(tester, 'share');
    expect(shared, ['Découvrez Spideli, la plateforme e-business multi-vendeurs tout-en-un ultime.']);
  });

  testWidgets('a store with no link is left out of the text', (tester) async {
    await saveLinks(apple: '');
    await pump(tester);
    await tapAndSettle(tester, 'share');
    expect(shared, ['Découvrez Spideli !\n\nGoogle Play : $_play']);
  });

  testWidgets('Rate the app on Android: the Play Store app on the app page', (tester) async {
    await pump(tester);
    await tapAndSettle(tester, 'rate');
    expect(opened, [Uri.parse('market://details?id=$_package')]);
  });

  testWidgets("Rate the app on an iPhone: the App Store's review page", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pump(tester);
      await tapAndSettle(tester, 'rate');
      expect(opened, [Uri.parse('itms-apps://apps.apple.com/app/id6478123456?action=write-review')]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("Rate the app with no link for this phone's store: says so, opens nothing", (tester) async {
    await saveLinks(play: '');
    await pump(tester);
    await tester.tap(find.text('rate'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(opened, isEmpty);
    expect(find.text(_notAvailableFr), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets("the listener's latest links are used", (tester) async {
    AppLinks.listen();
    await tester.pump();
    expect(AppLinks.heard, isTrue);
    await saveLinks(play: 'https://play.google.com/store/apps/details?id=com.spideli.new');
    await tester.pump();
    await pump(tester);
    await tapAndSettle(tester, 'rate');
    expect(opened, [Uri.parse('market://details?id=com.spideli.new')]);
  });

  test('its words in English, French and Arabic', () {
    for (final String key in const [
      AppLinks.notAvailable,
      AppLinks.googlePlayLabel,
      AppLinks.appStoreLabel,
      AppLinks.defaultMessage,
      AppLinks.shareSubject,
      'Please wait...',
    ]) {
      expect((enUS.containsKey(key), trFR.containsKey(key), lnAr.containsKey(key)), (true, true, true), reason: key);
    }
    expect((trFR[AppLinks.notAvailable], lnAr[AppLinks.notAvailable]), (_notAvailableFr, 'رابط المتجر غير متوفر بعد.'));
  });

  test("the menus' Share app and Rate the app, on every dashboard, and the links followed from the start", () {
    for (final String screen in const [
      'lib/app/dash_board_screen/dash_board_screen.dart',
      'lib/app/cab_screen/cab_dashboard_screen.dart',
      'lib/app/parcel_screen/parcel_dashboard_screen.dart',
      'lib/app/rental_service/rental_dashboard_screen.dart',
      'lib/app/owner_screen/owner_dashboard_screen.dart',
    ]) {
      final String source = File(screen).readAsStringSync();
      expect((source.contains('AppLinkActions.share();'), source.contains('AppLinkActions.rate();')), (true, true), reason: screen);
      expect((source.contains('InAppReview'), source.contains('Share.share(')), (false, false), reason: screen);
    }
    expect(File('lib/utils/fire_store_utils.dart').readAsStringSync(), contains('AppLinks.listen();'));
  });
}
