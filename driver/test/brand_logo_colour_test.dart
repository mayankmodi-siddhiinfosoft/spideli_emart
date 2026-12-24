// The brand is the green of the Drivers logo (Dec 2026 logos): the client
// wants each app's theme to match its logo, so the admin's colour setting
// (`settings/globalSettings.app_driver_color`) is no longer applied. The green
// is light, so words on it are dark and green words on a surface are a darker
// shade; both must read (>= 4.5:1).

import 'package:driver/constant/constant.dart';
import 'package:driver/themes/app_them_data.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/themes/round_button_fill.dart';
import 'package:driver/utils/app_links.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/preferences.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color logoGreen = Color(0xFF55D400);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the brand is the logo green', () {
    expect(AppThemeData.logoBrand, logoGreen);
    expect(AppThemeData.primary300, logoGreen);
    for (final DsColors c in [DsColors.light, DsColors.dark, DsColors.lightHighContrast, DsColors.darkHighContrast]) {
      expect(c.brand, logoGreen);
    }
    expect(DsTheme.light().colorScheme.primary, logoGreen);
    expect(DsTheme.dark().colorScheme.primary, logoGreen);
  });

  test('loading the settings does not apply the admin colour', () async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    AppLinks.db = () => db;
    final settings = db.collection('settings');
    // The live panel still holds an older brand colour.
    await settings.doc('globalSettings').set({'app_driver_color': '#1E955E', 'isSelfDelivery': true, 'order_ringtone_url': '', 'defaultCountryCode': '+237'});
    await settings.doc('placeHolderImage').set({'image': 'https://example.com/p.png'});
    await settings.doc('DriverNearBy').set({'selectedMapType': 'osm'});
    Constant.isSelfDeliveryFeature = false;
    Constant.selectedMapType = 'google';

    await FireStoreUtils.getSettings();

    expect(Constant.isSelfDeliveryFeature, isTrue, reason: 'globalSettings was read');
    expect(Constant.selectedMapType, 'osm', reason: 'every read after it ran too, so nothing threw on the way');
    expect(AppThemeData.primary300, logoGreen);
    expect(DsColors.light.brand, logoGreen);
  });

  group('readable on and around the green', () {
    final Map<String, DsColors> cases = {
      'light': DsColors.light,
      'dark': DsColors.dark,
      'light, high contrast': DsColors.lightHighContrast,
      'dark, high contrast': DsColors.darkHighContrast,
    };
    cases.forEach((String name, DsColors c) {
      test(name, () {
        final double min = c.highContrast ? 7.0 : 4.5;
        expect(c.onBrand, AppThemeData.grey900, reason: 'white is only 1.9:1 on the green');
        expect(DsColors.contrast(c.onBrand, c.brand), greaterThanOrEqualTo(4.5), reason: 'words on a green fill');
        for (final Color page in [c.surface, c.background, c.brandSoft]) {
          expect(DsColors.contrast(c.brandStrong, page), greaterThanOrEqualTo(min), reason: 'green words on $page');
        }
        expect(c.tone(DsTone.brand).onMain, c.onBrand);
      });
    });
  });

  testWidgets('the hero gradient keeps its white words readable', (tester) async {
    for (final ThemeData theme in [DsTheme.light(), DsTheme.dark()]) {
      late LinearGradient g;
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Builder(builder: (context) {
          g = DsGradients.brand(context);
          return const SizedBox();
        }),
      ));
      expect(DsColors.contrast(Colors.white, g.colors.first), greaterThanOrEqualTo(3.0), reason: '${theme.brightness}: light end');
      expect(DsColors.contrast(Colors.white, g.colors.last), greaterThanOrEqualTo(4.5), reason: '${theme.brightness}: dark end');
    }
  });

  testWidgets('a legacy button on the brand writes in dark ink, whatever light colour it was given', (tester) async {
    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      home: Scaffold(body: RoundedButtonFill(title: 'View Booking', color: AppThemeData.primary300, textColor: AppThemeData.grey50, onPress: () {})),
    ));
    final Text label = tester.widget<Text>(find.text('View Booking'));
    expect(label.style!.color, AppThemeData.grey900);
  });
}
