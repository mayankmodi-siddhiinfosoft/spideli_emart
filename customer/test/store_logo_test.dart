// Client point 46: "Each store should be given the option to upload its
// company logo. Additionally, the logo should be displayed on the company's
// profile page."
//
// The store chooses its logo in the Store app (`vendors/{id}.logo`, an image
// address). The Customer app reads it and shows it on the store's page, in
// beside the store's name on its page and before its name in the store
// lists (spec F46); a store without a logo looks as before.
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/dine_in_screeen/dine_in_details_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/store_logo_badge.dart';
import 'package:customer/widget/verified_badge.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

const String _logo = 'https://firebasestorage.example/profileImage/owner/logo_a.png';
const String _photo = 'https://firebasestorage.example/profileImage/owner/photo.jpg';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the logo on a store', () {
    test('is read from the store, and a store without one has none', () {
      expect(VendorModel.fromJson({'id': 's', 'logo': _logo}).logo, _logo);
      expect(VendorModel.fromJson({'id': 's', 'logo': ' $_logo '}).logo, _logo, reason: 'spaces around it');
      expect(VendorModel.fromJson({'id': 's', 'logo': _logo}).hasLogo, isTrue);
      for (final Object? none in [null, '', '   ', 0, false, <String>[]]) {
        final VendorModel store = VendorModel.fromJson({'id': 's', 'logo': none});
        expect(store.logo, isNull, reason: '$none');
        expect(store.hasLogo, isFalse, reason: '$none');
      }
      expect(VendorModel.fromJson(const {'id': 's'}).hasLogo, isFalse);
    });

    test('a store\'s photos are not its logo', () {
      final VendorModel store = VendorModel.fromJson({
        'id': 's',
        'photo': _photo,
        'photos': [_photo],
      });
      expect(store.hasLogo, isFalse);
    });

    test('is not kept in the copy of the store an order carries', () {
      expect(VendorModel.fromJson({'id': 's', 'logo': _logo}).toJson().containsKey('logo'), isFalse);
    });
  });

  group('the logo on the store\'s page', () {
    Future<void> show(WidgetTester tester, VendorModel store, {Map<String, String> words = enUS, Locale locale = const Locale('en', 'US')}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      Get.clearTranslations();
      Get.locale = locale;
      await tester.pumpWidget(GetMaterialApp(
        translationsKeys: {'${locale.languageCode}_${locale.countryCode}': words},
        locale: locale,
        theme: DsTheme.light(),
        home: Scaffold(body: Center(child: StoreLogoBadge(vendor: store))),
      ));
      await tester.pump();
    }

    testWidgets('a store with a logo shows it, whole, in a square of about 72', (tester) async {
      await show(tester, VendorModel.fromJson({'id': 's', 'logo': _logo, 'photo': _photo}));
      final Image image = tester.widget<Image>(find.byType(Image));
      expect((image.image as NetworkImage).url, _logo, reason: 'the logo, not the photo');
      expect(image.fit, BoxFit.contain, reason: 'never cropped');
      expect([image.width, image.height], [72, 72]);
      expect(find.bySemanticsLabel('Store logo'), findsOneWidget);
    });

    testWidgets('a store without a logo shows nothing there', (tester) async {
      await show(tester, VendorModel.fromJson({'id': 's', 'photo': _photo}));
      expect(find.byType(Image), findsNothing);
      expect(tester.getSize(find.byType(StoreLogoBadge)), Size.zero);
    });

    testWidgets('only an https address is shown', (tester) async {
      for (final String address in ['http://example.com/logo.png', 'gs://bucket/logo.png', 'logo.png']) {
        final VendorModel store = VendorModel.fromJson({'id': 's', 'logo': address});
        expect(store.hasLogo, isFalse, reason: address);
        await show(tester, store);
        expect(find.byType(Image), findsNothing, reason: address);
      }
    });

    testWidgets('a logo that does not load is hidden, with the space after it', (tester) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: StoreLogoBadge(vendor: VendorModel.fromJson({'id': 's', 'logo': _logo}), gap: 16),
      ));
      final Image image = tester.widget<Image>(find.byType(Image));
      final Widget failed = image.errorBuilder!(tester.element(find.byType(Image)), Exception('404'), null);
      expect(failed, isA<SizedBox>());
      expect([(failed as SizedBox).width, failed.height], [0, 0]);
    });

    testWidgets('it is named in the customer\'s language', (tester) async {
      await show(tester, VendorModel.fromJson({'id': 's', 'logo': _logo}), words: frFR, locale: const Locale('fr', 'FR'));
      expect(find.bySemanticsLabel('Logo du magasin'), findsOneWidget);
    });
  });

  group('the logo on the store\'s dine-in page', () {
    Future<void> open(WidgetTester tester, VendorModel store) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      // The page shows the cost for two in the app's currency.
      final CurrencyModel? before = Constant.currencyModel;
      Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
      addTearDown(() => Constant.currencyModel = before);
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      await tester.pumpWidget(const SizedBox.shrink());
      Get.clearTranslations();
      Get.locale = const Locale('en', 'US');
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const Scaffold(body: SizedBox())));
      Get.to<void>(() => const DineInDetailsScreen(), arguments: {'vendorModel': store});
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('a store with a logo shows it beside its name, as on its own page', (tester) async {
      await open(tester, VendorModel.fromJson({'id': 's', 'title': 'Chez Awa', 'logo': _logo, 'photo': _photo}));
      final Finder logo = find.descendant(of: find.byType(StoreLogoBadge), matching: find.byType(Image));
      expect((tester.widget<Image>(logo).image as NetworkImage).url, _logo);
      // On the name's line, before it.
      final Rect name = tester.getRect(find.text('Chez Awa').first);
      final Rect mark = tester.getRect(logo);
      expect(mark.right, lessThanOrEqualTo(name.left));
      expect(mark.top, lessThan(name.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a store without a logo shows its name as before', (tester) async {
      await open(tester, VendorModel.fromJson({'id': 's', 'title': 'Chez Awa', 'photo': _photo}));
      expect(find.byType(DineInDetailsScreen), findsOneWidget);
      expect(find.descendant(of: find.byType(StoreLogoBadge), matching: find.byType(Image)), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('the small logo in the store lists', () {
    Future<void> list(WidgetTester tester, VendorModel store, {bool logo = true}) async {
      await tester.pumpWidget(MaterialApp(
        theme: DsTheme.light(),
        home: Scaffold(body: SizedBox(width: 300, child: StoreAccountName(vendor: store, logo: logo, child: Text(store.title ?? '')))),
      ));
    }

    testWidgets('before the store\'s name, about 24', (tester) async {
      await list(tester, VendorModel.fromJson({'id': 's', 'title': 'Chez Awa', 'logo': _logo}));
      final Image image = tester.widget<Image>(find.byType(Image));
      expect([image.width, image.height, image.fit], [24, 24, BoxFit.contain]);
      expect(tester.getRect(find.byType(Image)).right, lessThanOrEqualTo(tester.getRect(find.text('Chez Awa')).left));
    });

    testWidgets('a store without a logo: its name alone, as before', (tester) async {
      await list(tester, VendorModel.fromJson({'id': 's', 'title': 'Chez Awa'}));
      expect(find.byType(Image), findsNothing);
      expect(find.byType(StoreLogoBadge), findsNothing);
      await list(tester, VendorModel.fromJson({'id': 's', 'title': 'Chez Awa', 'logo': _logo}), logo: false);
      expect(find.byType(StoreLogoBadge), findsNothing);
    });
  });

  test('the logo\'s name is in every language of the Customer app', () {
    expect(enUS['Store logo'], 'Store logo');
    expect(frFR['Store logo'], 'Logo du magasin');
    expect(arAR['Store logo'], isNotNull);
    expect(arAR['Store logo'], isNot('Store logo'));
  });
}
