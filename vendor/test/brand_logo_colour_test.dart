// The brand is the red of the Vendors logo (Dec 2026 logos): the client wants
// each app's theme to match its logo, so the admin's colour setting
// (`settings/globalSettings.app_store_color`) is no longer applied. Words on
// the red and red words on a surface must read (>= 4.5:1) in light and dark.

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/themes/app_them_data.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/app_links.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/preferences.dart';

const Color logoRed = Color(0xFFE51E23);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the brand is the logo red', () {
    expect(AppThemeData.logoBrand, logoRed);
    expect(AppThemeData.primary300, logoRed);
    expect(DsColors.light.brand, logoRed);
    expect(DsColors.dark.brand, logoRed);
    expect(DsTheme.light().colorScheme.primary, logoRed);
    expect(DsTheme.dark().colorScheme.primary, logoRed);
  });

  test('loading the settings does not apply the admin colour', () async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    AppLinks.db = () => db;
    final settings = db.collection('settings');
    // The live panel still holds the older blue.
    await settings.doc('globalSettings').set({'app_store_color': '#00A1F1', 'order_ringtone_url': '', 'taxScope': 'country'});
    await settings.doc('vendor').set({'auto_approve_vendor': true, 'auto_approve_store': true, 'subscription_model': false, 'isEmployeeManagement': false});
    await settings.doc('story').set({'isEnabled': false});
    await settings.doc('placeHolderImage').set({'image': 'https://example.com/p.png'});
    await settings.doc('document_verification_settings').set({'isStoreVerification': true});
    Constant.taxScope = '';
    Constant.isStoreVerification = false;

    await FireStoreUtils.getSettings();

    expect(Constant.taxScope, 'country', reason: 'globalSettings was read past where the colour was applied');
    expect(Constant.isStoreVerification, isTrue, reason: 'the reads after it ran too');
    expect(AppThemeData.primary300, logoRed);
    expect(DsColors.light.brand, logoRed);
  });

  for (final DsColors c in [DsColors.light, DsColors.dark]) {
    test('readable on and around the red (${c.isDark ? 'dark' : 'light'})', () {
      expect(c.onBrand, Colors.white);
      expect(DsColors.contrast(c.onBrand, c.brand), greaterThanOrEqualTo(4.5), reason: 'words on a red fill');
      for (final Color page in [c.surface, c.background, c.brandSoft]) {
        expect(DsColors.contrast(c.brandStrong, page), greaterThanOrEqualTo(4.5), reason: 'red words on $page');
      }
    });
  }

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
      expect(DsColors.contrast(Colors.white, g.colors.first), greaterThanOrEqualTo(3.0));
      expect(DsColors.contrast(Colors.white, g.colors.last), greaterThanOrEqualTo(4.5));
    }
  });
}
