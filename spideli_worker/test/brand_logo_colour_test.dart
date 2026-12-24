// The brand is the yellow of the Workers logo (Dec 2026 logos): the client
// wants each app's theme to match its logo, so the admin's colour setting
// (`settings/globalSettings.worker_app_color`) is no longer applied. The
// yellow is light: words on it are dark, and yellow words on a surface are a
// darker amber; both must read (>= 4.5:1) in light and dark.

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/themes/app_colors.dart';
import 'package:spideliworker/themes/app_them_data.dart';
import 'package:spideliworker/themes/ds/ds.dart';

const Color logoYellow = Color(0xFFFFBC00);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the brand is the logo yellow', () {
    expect(AppColors.logoBrand, logoYellow);
    expect(AppColors.colorPrimary, logoYellow);
    expect(DsColors.light.brand, logoYellow);
    expect(DsColors.dark.brand, logoYellow);
    expect(DsTheme.build(false).colorScheme.primary, logoYellow);
    expect(DsTheme.build(true).colorScheme.primary, logoYellow);
  });

  test('loading the settings at start-up does not apply the admin colour', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    final settings = db.collection(Setting);
    // The live panel still holds the older green.
    await settings.doc('globalSettings').set({'worker_app_color': '#00B761'});
    await settings.doc('Version').set({'app_version': '1.0.0'});
    await settings.doc('googleMapKey').set({'key': 'brand-test-key'});
    GOOGLE_API_KEY = '';

    MyAppState().initializeFlutterFire();
    for (var i = 0; i < 200 && GOOGLE_API_KEY != 'brand-test-key'; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    // The colour used to be read right after the map key: give it time.
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(GOOGLE_API_KEY, 'brand-test-key', reason: 'the start-up reads ran');
    expect(AppColors.colorPrimary, logoYellow);
    expect(DsColors.light.brand, logoYellow);
  });

  for (final DsColors c in [DsColors.light, DsColors.dark]) {
    test('readable on and around the yellow (${c.isDark ? 'dark' : 'light'})', () {
      expect(c.onBrand, AppThemeData.grey900, reason: 'white is only 1.7:1 on the yellow');
      expect(DsColors.contrast(c.onBrand, c.brand), greaterThanOrEqualTo(4.5), reason: 'words on a yellow fill');
      for (final Color page in [c.surface, c.background, c.brandSoft]) {
        expect(DsColors.contrast(c.brandStrong, page), greaterThanOrEqualTo(4.5), reason: 'yellow words on $page');
      }
      expect(c.tone(DsTone.brand).onMain, c.onBrand);
    });
  }

  testWidgets('the hero gradient keeps its white words readable, and turns amber, not olive', (tester) async {
    for (final bool dark in [false, true]) {
      late LinearGradient g;
      await tester.pumpWidget(MaterialApp(
        theme: DsTheme.build(dark),
        home: Builder(builder: (context) {
          g = DsGradients.brand(context);
          return const SizedBox();
        }),
      ));
      expect(DsColors.contrast(Colors.white, g.colors.first), greaterThanOrEqualTo(3.0));
      expect(DsColors.contrast(Colors.white, g.colors.last), greaterThanOrEqualTo(4.5));
      final double hue = HSLColor.fromColor(g.colors.last).hue;
      expect(hue, inInclusiveRange(15, 45), reason: 'the dark end is an amber / orange');
    }
  });

  testWidgets('a filled DS button on the brand writes in dark ink', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: DsTheme.build(false),
      home: Scaffold(body: DsButton.primary(label: 'Accept', onPressed: () {})),
    ));
    final Text label = tester.widget<Text>(find.text('Accept'));
    expect(label.style?.color, AppThemeData.grey900);
  });
}
