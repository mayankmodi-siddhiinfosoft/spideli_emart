import 'package:cached_network_image/cached_network_image.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/services/localization_service.dart';
import 'package:driver/utils/network_image_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 23 Dec 2026, late emulator check, things seen on the Driver app:
/// - The language screen's flags (no picture in the data, empty placeholder
///   setting) showed Flutter's red error box "No host specified in URI
///   file:///".
/// - The French order history PDF headed its summary "Synthese d'activité".
void main() {
  setUpAll(() {
    Get.addTranslations(LocalizationService().keys);
    Get.fallbackLocale = LocalizationService.locale;
  });
  tearDown(() {
    Get.locale = LocalizationService.locale;
    Constant.placeHolderImage = '';
  });

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

  testWidgets('no picture and no placeholder: a grey box with a picture icon, no failed load', (tester) async {
    Constant.placeHolderImage = '';
    for (final String url in ['', 'null', 'file:///', '  ']) {
      await tester.pumpWidget(host(NetworkImageWidget(imageUrl: url, width: 60, height: 60)));
      expect(find.byIcon(Icons.image_outlined), findsOneWidget, reason: 'url "$url"');
      expect(find.byType(CachedNetworkImage), findsNothing, reason: 'url "$url"');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('no picture: the caller\'s errorWidget still wins', (tester) async {
    await tester.pumpWidget(host(const NetworkImageWidget(imageUrl: '', width: 60, height: 60, errorWidget: Text('mine'))));
    expect(find.text('mine'), findsOneWidget);
    expect(find.byIcon(Icons.image_outlined), findsNothing);
  });

  testWidgets('a web link still loads through the cache', (tester) async {
    await tester.pumpWidget(host(const NetworkImageWidget(imageUrl: 'https://example.com/flag.png', width: 60, height: 60)));
    expect(find.byType(CachedNetworkImage), findsOneWidget);
  });

  test('French: the PDF summary heading has its accent', () {
    Get.locale = const Locale('fr');
    expect('Summary'.tr, 'Synthèse d’activité');
  });
}
