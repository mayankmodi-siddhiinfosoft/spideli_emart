// The Customer logo is a white "Spideli" on black (Dec 2026 logos): the
// client wants the app to match it, so the admin's colour setting
// (`settings/globalSettings.app_customer_color`) is no longer applied. With no
// service section open the brand is the logo's black in light mode and its
// white (a near-white) in dark mode, where black would vanish. A service
// section keeps its own colour.

import 'package:customer/constant/constant.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/app_links.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const Color logoBlack = Color(0xFF000000);
const Color logoWhite = Color(0xFFF5F5F5);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Color start = AppThemeData.primary300;
  tearDown(() => AppThemeData.primary300 = start);

  test('with no section the brand is the logo: black, near-white in dark mode', () {
    expect(AppThemeData.logoBrand, logoBlack);
    expect(AppThemeData.primary300, logoBlack);
    expect(DsColors.light.brand, logoBlack);
    expect(DsColors.dark.brand, logoWhite);
    expect(DsTheme.light().colorScheme.primary, logoBlack);
    expect(DsTheme.dark().colorScheme.primary, logoWhite);
    expect(DsColors.light.sectionAccent(DsSection.none).main, logoBlack);
    expect(DsColors.dark.sectionAccent(DsSection.none).main, logoWhite);
  });

  test('the words on the brand flip with it, and everything reads', () {
    expect(DsColors.light.onBrand, Colors.white);
    expect(DsColors.dark.onBrand, AppThemeData.grey900);
    for (final DsColors c in [DsColors.light, DsColors.dark]) {
      final String mode = c.isDark ? 'dark' : 'light';
      expect(DsColors.contrast(c.onBrand, c.brand), greaterThanOrEqualTo(4.5), reason: '$mode: words on a brand fill');
      for (final Color page in [c.surface, c.background, c.brandSoft]) {
        expect(DsColors.contrast(c.brandStrong, page), greaterThanOrEqualTo(4.5), reason: '$mode: brand words on $page');
        expect(DsColors.contrast(c.brand, page), greaterThanOrEqualTo(4.5), reason: '$mode: the brand itself on $page');
      }
    }
  });

  test('an open section keeps its own colour in both modes', () {
    const Color cabAmber = Color(0xFFFFB32C);
    AppThemeData.primary300 = cabAmber;
    expect(DsColors.light.brand, cabAmber);
    expect(DsColors.dark.brand, cabAmber);
    expect(AppThemeData.brandFor(true), cabAmber);
  });

  test('loading the settings does not apply the admin colour', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    AppLinks.db = () => db;
    final settings = db.collection('settings');
    // The live panel still holds the older orange.
    await settings.doc('globalSettings').set({'app_customer_color': '#FF6839', 'taxScope': 'country'});
    await settings.doc('story').set({'isEnabled': true});
    Constant.taxScope = '';
    Constant.storyEnable = false;

    await FireStoreUtils.getSettings();

    expect(Constant.taxScope, 'country', reason: 'globalSettings was read');
    expect(Constant.storyEnable, isTrue, reason: 'the reads after it ran too');
    expect(AppThemeData.primary300, logoBlack);
    expect(DsColors.light.brand, logoBlack);
    expect(DsColors.dark.brand, logoWhite);
  });

  testWidgets('hero gradients keep their white words readable; in dark mode they stay a charcoal, not grey', (tester) async {
    for (final ThemeData theme in [DsTheme.light(), DsTheme.dark()]) {
      late LinearGradient g;
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Builder(builder: (context) {
          g = DsGradients.brand(context);
          return const SizedBox();
        }),
      ));
      for (final Color stop in g.colors) {
        expect(DsColors.contrast(Colors.white, stop), greaterThanOrEqualTo(7.0), reason: '${theme.brightness}: $stop');
      }
    }
  });
}
