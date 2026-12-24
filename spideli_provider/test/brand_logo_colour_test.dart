// The brand is the blue of the Providers logo (Dec 2026 logos): the client
// wants each app's theme to match its logo, so the admin's colour setting
// (`settings/globalSettings.provider_app_color`) is no longer applied. Words
// on the blue and blue words on a surface must read (>= 4.5:1) in light and
// dark.

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/themes/app_colors.dart';
import 'package:spideliprovider/themes/ds/ds.dart';

const Color logoBlue = Color(0xFF0066FF);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the brand is the logo blue', () {
    expect(AppColors.logoBrand, logoBlue);
    expect(AppColors.colorPrimary, logoBlue);
    expect(DsColors.light.brand, logoBlue);
    expect(DsColors.dark.brand, logoBlue);
    expect(DsTheme.build(false).colorScheme.primary, logoBlue);
    expect(DsTheme.build(true).colorScheme.primary, logoBlue);
  });

  test('loading the settings at start-up does not apply the admin colour', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    final settings = db.collection(Setting);
    // The live panel still holds the older green.
    await settings.doc('globalSettings').set({'provider_app_color': '#00B761'});
    await settings.doc('vendor').set({'subscription_model': false});
    await settings.doc('ContactUs').set({'Email': 'admin@example.com'});
    await settings.doc('Version').set({'app_version': '1.0.0', 'providerUrl': ''});
    await settings.doc('googleMapKey').set({'key': 'k'});
    await settings.doc('DriverNearBy').set({'selectedMapType': 'osm'});
    selectedMapType = '';

    MyAppState().initializeFlutterFire();
    for (var i = 0; i < 200 && selectedMapType != 'osm'; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(selectedMapType, 'osm', reason: 'the reads after the old colour read ran');
    expect(AppColors.colorPrimary, logoBlue);
    expect(DsColors.light.brand, logoBlue);
  });

  for (final DsColors c in [DsColors.light, DsColors.dark]) {
    test('readable on and around the blue (${c.isDark ? 'dark' : 'light'})', () {
      expect(c.onBrand, Colors.white);
      expect(DsColors.contrast(c.onBrand, c.brand), greaterThanOrEqualTo(4.5), reason: 'words on a blue fill');
      for (final Color page in [c.surface, c.background, c.brandSoft]) {
        expect(DsColors.contrast(c.brandStrong, page), greaterThanOrEqualTo(4.5), reason: 'blue words on $page');
      }
    });
  }

  testWidgets('the hero gradient keeps its white words readable', (tester) async {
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
    }
  });
}
