// Client point 46: "Each store should be given the option to upload its
// company logo. Additionally, the logo should be displayed on the company's
// profile page."
//
// A store had photos only. It now has a logo of its own
// (`vendors/{id}.logo`, an image address): chosen in Store information,
// uploaded with the form's save, and shown at the top of that page and in the
// tiles that stand for the store. Only that form saves it.
import 'package:cloud_firestore/cloud_firestore.dart' show GeoPoint;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:vendor/app/add_restaurant_screen/widgets/store_logo_field.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/add_restaurant_controller.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_de.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/lang/app_hi.dart';
import 'package:vendor/lang/app_ja.dart';
import 'package:vendor/lang/app_pt.dart';
import 'package:vendor/lang/app_ru.dart';
import 'package:vendor/lang/app_zh.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_category_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/models/zone_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/widget/store_tile_image.dart';

const String _logo = 'https://firebasestorage.example/profileImage/owner/logo_a.png';
const String _newLogo = 'https://firebasestorage.example/profileImage/owner/logo_b.png';
const String _photo = 'https://firebasestorage.example/profileImage/owner/photo.jpg';

/// The texts this point uses (spec F46 §3.3, as the web panels).
const List<String> _texts = [
  'Store logo',
  'Upload logo',
  'Change logo',
  StoreLogo.title,
  StoreLogo.help,
  StoreLogo.none,
  StoreLogo.remove,
  StoreLogo.wrongType,
  StoreLogo.tooBig,
  StoreLogo.uploadFailed,
  'The photos could not be uploaded. Check your connection and try again.',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the logo on a store', () {
    test('is read from the store, and a store without one has none', () {
      expect(VendorModel.fromJson({'id': 's', 'logo': _logo}).logo, _logo);
      expect(VendorModel.fromJson({'id': 's', 'logo': '  $_logo '}).logo, _logo, reason: 'spaces around it');
      expect(VendorModel.fromJson({'id': 's', 'logo': _logo}).hasLogo, isTrue);
      for (final Object? none in [null, '', '   ', 0, false, <String>[]]) {
        final VendorModel store = VendorModel.fromJson({'id': 's', 'logo': none});
        expect(store.logo, isNull, reason: '$none');
        expect(store.hasLogo, isFalse, reason: '$none');
      }
      expect(VendorModel.fromJson(const {'id': 's'}).hasLogo, isFalse);
      // Only an https address is a logo the app shows (spec F46 §4).
      for (final String address in ['http://example.com/logo.png', 'gs://bucket/logo.png', 'logo.png']) {
        expect(VendorModel.fromJson({'id': 's', 'logo': address}).hasLogo, isFalse, reason: address);
      }
    });

    test('the store\'s photos are not its logo', () {
      final VendorModel store = VendorModel.fromJson({
        'id': 's',
        'photo': _photo,
        'photos': [_photo],
      });
      expect(store.hasLogo, isFalse);
      expect(store.photo, _photo);
    });

    test('a tile that stands for the store shows its logo, else its first photo', () {
      expect(VendorModel.fromJson({'id': 's', 'logo': _logo, 'photo': _photo}).logoOrPhoto, _logo);
      expect(VendorModel.fromJson({'id': 's', 'photo': _photo}).logoOrPhoto, _photo);
      expect(VendorModel.fromJson({'id': 's', 'logo': ' ', 'photo': _photo}).logoOrPhoto, _photo);
      expect(VendorModel.fromJson(const {'id': 's'}).logoOrPhoto, isNull);
    });

    test('is never part of the store\'s general copy (toJson)', () {
      // That copy is written by every screen that saves the store and is
      // kept inside orders: the logo is in neither.
      expect(VendorModel.fromJson({'id': 's', 'logo': _logo}).toJson().containsKey('logo'), isFalse);
      expect((VendorModel(id: 's')..logo = _logo).toJson().containsKey('logo'), isFalse);
    });
  });

  group('who saves the logo', () {
    late FakeFirebaseFirestore db;

    Future<Map<String, dynamic>> stored(String id) async => (await db.doc('vendors/$id').get()).data()!;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
    });

    tearDown(() => Constant.userModel = null);

    // The fake replaces the document where Firestore merges the fields that
    // are written, so what is in it after a save is exactly what was written.
    test('another screen\'s save never writes the logo, so the saved one stays', () async {
      await db.doc('vendors/s').set({'id': 's', 'title': 'Old', 'logo': _logo});
      // Working hours, Special discounts, Dine-in: a copy read before the
      // logo was added, or one that still holds the logo before it.
      await FireStoreUtils.updateVendor(VendorModel(id: 's', title: 'New'));
      expect((await stored('s'))['title'], 'New');
      expect((await stored('s')).containsKey('logo'), isFalse, reason: 'not written: Firestore keeps the stored one');

      await FireStoreUtils.updateVendor(VendorModel(id: 's', title: 'Newer')..logo = 'https://example.com/an-older-logo.png');
      expect((await stored('s'))['title'], 'Newer');
      expect((await stored('s')).containsKey('logo'), isFalse);
    });

    test('Store information saves it', () async {
      await db.doc('vendors/s').set({'id': 's', 'title': 'Old'});
      await FireStoreUtils.updateVendor(VendorModel(id: 's', title: 'New')..logo = ' $_logo ', withLogo: true);
      expect((await stored('s'))['logo'], _logo);
      expect((await stored('s'))['title'], 'New');
    });

    test('Store information takes it away: the field is written empty', () async {
      await db.doc('vendors/s').set({'id': 's', 'title': 'Old', 'logo': _logo});
      await FireStoreUtils.updateVendor(VendorModel(id: 's', title: 'New'), withLogo: true);
      final Map<String, dynamic> after = await stored('s');
      expect(after.containsKey('logo'), isTrue);
      expect(after['logo'], '', reason: 'as the web panels write a removed logo');
      expect(VendorModel.fromJson(after).hasLogo, isFalse);
    });

    test('a new store is created with the logo chosen on its form', () async {
      Constant.userModel = UserModel(id: 'owner', role: 'vendor', vendorID: 'first', fcmToken: 'token');
      final VendorModel created = await FireStoreUtils.firebaseCreateNewVendor(VendorModel(title: 'Second store', author: 'owner')..logo = _logo, selectAsCurrent: false);
      final Map<String, dynamic> doc = await stored(created.id!);
      expect(doc['logo'], _logo);
      expect(doc['title'], 'Second store');
      expect(VendorModel.fromJson(doc).logo, _logo, reason: 'the apps read it back');
    });

    test('a new store without a logo is created without the field', () async {
      Constant.userModel = UserModel(id: 'owner', role: 'vendor', vendorID: 'first', fcmToken: 'token');
      final VendorModel created = await FireStoreUtils.firebaseCreateNewVendor(VendorModel(title: 'Second store', author: 'owner'), selectAsCurrent: false);
      expect((await stored(created.id!)).containsKey('logo'), isFalse);
    });
  });

  group('the small rules of the form', () {
    test('only a saved address is a logo to save', () {
      expect(StoreLogo.address(_logo), _logo);
      expect(StoreLogo.address(' $_logo '), _logo);
      expect(StoreLogo.address(null), isNull);
      expect(StoreLogo.address(''), isNull);
      expect(StoreLogo.address('  '), isNull);
      // A picture chosen but not uploaded is not an address yet.
      expect(StoreLogo.address(XFile('/tmp/picked.png')), isNull);
    });

    test('a chosen logo is stored as the web panels store one: store_logo_{ms}_{rand}.{ext}', () {
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(1796467200000);
      final RegExp name = RegExp(r'^store_logo_1796467200000_[0-9a-z]+\.(jpg|png|webp)$');
      expect(StoreLogo.fileName('/data/cache/image_picker_123.png', at: at), allOf(matches(name), endsWith('.png')));
      expect(StoreLogo.fileName('scaled_photo.JPEG', at: at), allOf(matches(name), endsWith('.jpg')));
      expect(StoreLogo.fileName('/a/logo.webp', at: at), endsWith('.webp'));
      expect(StoreLogo.fileName('/a/no_ending', at: at, mimeType: 'image/png'), endsWith('.png'));
      // Never the name of one of the store's photos.
      expect(StoreLogo.isLogoFile(StoreLogo.fileName('/a/photo.jpg')), isTrue);
      expect(StoreLogo.isLogoFile(StoreLogo.photoName('/a/photo.jpg')), isFalse);
      expect(StoreLogo.isLogoFile('logo_1_old.png'), isTrue, reason: 'the logos this app stored before');
    });

    test('a JPG, PNG or WEBP of at most 2 MB; anything else is refused', () {
      const int mb = 1024 * 1024;
      expect(StoreLogo.refusal('/a/logo.png', mb), isNull);
      expect(StoreLogo.refusal('/a/logo.jpg', 2 * mb), isNull, reason: '2 MB is allowed');
      expect(StoreLogo.refusal('/a/logo.webp', 10), isNull);
      expect(StoreLogo.refusal('/a/no_ending', 10, mimeType: 'image/jpeg'), isNull);
      expect(StoreLogo.refusal('/a/logo.gif', 10), StoreLogo.wrongType);
      expect(StoreLogo.refusal('/a/logo.heic', 10), StoreLogo.wrongType);
      expect(StoreLogo.refusal('/a/no_ending', 10), StoreLogo.wrongType);
      expect(StoreLogo.refusal('/a/logo.png', 3 * mb), StoreLogo.tooBig);
      expect(StoreLogo.refusal('/a/logo.png', 2 * mb + 1), StoreLogo.tooBig);
    });

    test("two stores of one owner never share a stored logo, even picked from files of the same name", () {
      // Android names a resized pick after the gallery file, and the owner's
      // stores upload to one folder: the second would replace the first.
      const String pick = '/data/user/0/com.spideli.store/cache/scaled_logo.png';
      final String first = StoreLogo.fileName(pick, at: DateTime(2026, 12, 5, 10));
      final String second = StoreLogo.fileName(pick, at: DateTime(2026, 12, 5, 10, 0, 0, 0, 1));
      expect(first, isNot(second));
      expect(StoreLogo.uploadLimit, lessThan(const Duration(minutes: 10)), reason: 'the form answers before Firebase gives up by itself');
    });

    test('the form opens with the store\'s saved logo', () {
      final AddRestaurantController c = AddRestaurantController();
      c.loadLogo(VendorModel.fromJson({'id': 's', 'logo': _logo}));
      expect(c.logo.value, _logo);
      c.loadLogo(VendorModel.fromJson({'id': 's', 'photo': _photo}));
      expect(c.logo.value, isNull, reason: 'a photo is not a logo');
    });

    test('Remove logo takes it off the form', () {
      final AddRestaurantController c = AddRestaurantController()..loadLogo(VendorModel.fromJson({'id': 's', 'logo': _logo}));
      c.removeLogo();
      expect(c.logo.value, isNull);
    });
  });

  group('saving Store information', () {
    late FakeFirebaseFirestore db;
    late List<String> uploaded;
    late List<String> deleted;

    Future<Map<String, dynamic>> stored() async => (await db.doc('vendors/s1').get()).data()!;

    /// Store information, open on the store as it is saved, every other
    /// field filled in.
    Future<AddRestaurantController> form(WidgetTester tester, {String? logo}) async {
      await tester.pumpWidget(GetMaterialApp(
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        theme: DsTheme.light(),
        builder: (context, child) => DsBrandTheme(child: EasyLoading.init()(context, child)),
        home: const Scaffold(body: Center(child: Text('home'))),
      ));
      EasyLoading.instance
        ..animationDuration = Duration.zero
        ..displayDuration = const Duration(milliseconds: 60);
      await db.doc('vendors/s1').set({'id': 's1', 'title': 'Tech store', 'author': 'owner', 'photo': _photo, 'photos': [_photo], 'logo': ?logo});
      final AddRestaurantController c = AddRestaurantController();
      c.vendorModel.value = VendorModel.fromJson(await stored());
      c.loadLogo(c.vendorModel.value);
      c.images.assignAll(c.vendorModel.value.photos ?? []);
      c.restaurantNameController.value.text = 'Tech store';
      c.restaurantDescriptionController.value.text = 'Phones and laptops';
      c.mobileNumberController.value.text = '600000000';
      c.addressController.value.text = 'Bastos, Yaounde';
      c.selectedLocation.value = const LatLng(3.87, 11.52);
      c.selectedZone.value = ZoneModel(id: 'z1', name: 'Yaounde', area: const [GeoPoint(3.0, 11.0), GeoPoint(3.0, 12.0), GeoPoint(4.0, 12.0), GeoPoint(4.0, 11.0)]);
      c.selectedCategories.assignAll([VendorCategoryModel(id: 'c1', title: 'Phones')]);
      c.selectedSectionModel.value = SectionModel(id: 'electronics', name: 'Electronics', serviceTypeFlag: 'ecommerce-service');
      c.uploadLogo = (XFile picked) async {
        uploaded.add(picked.path);
        return _newLogo;
      };
      c.deleteLogo = (String url) async => deleted.add(url);
      c.uploadPhoto = (XFile picked) async {
        uploaded.add(picked.path);
        return 'https://firebasestorage.example/profileImage/owner/${picked.path.split('/').last}';
      };
      return c;
    }

    /// Runs the save, then lets its closing message run out. On the test's
    /// own clock: a loader shown from `runAsync` would stay up.
    Future<void> save(WidgetTester tester, AddRestaurantController c, {String says = 'Store details saved successfully'}) async {
      final Future<void> saving = c.saveDetails();
      // The loader, then the closing message for a moment: what the store is
      // told is on screen in one of these frames.
      bool told = false;
      for (int i = 0; i < 20 && !told; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        told = find.text(says).evaluate().isNotEmpty;
      }
      expect(told, isTrue, reason: 'the store is told: $says');
      await saving;
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
    }

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      uploaded = [];
      deleted = [];
      Constant.userModel = UserModel(id: 'owner', role: 'vendor', vendorID: 's1');
    });

    tearDown(() => Constant.userModel = null);

    testWidgets('a logo just chosen is uploaded, then saved on the store', (tester) async {
      final c = await form(tester);
      expect(c.logo.value, isNull);
      c.logo.value = XFile('/data/cache/image_picker_1.png');
      await save(tester, c);
      expect(uploaded, ['/data/cache/image_picker_1.png']);
      final Map<String, dynamic> after = await stored();
      expect(after['logo'], _newLogo);
      expect(after['title'], 'Tech store');
      // Its photos are untouched: the logo is not one of them.
      expect(after['photos'], [_photo]);
      expect(after['photo'], _photo);
      expect(c.logo.value, _newLogo, reason: 'the form now holds the saved address');
      expect(EasyLoading.isShow, isFalse);
    });

    testWidgets('a save that does not touch the logo keeps it, with no upload', (tester) async {
      final c = await form(tester, logo: _logo);
      expect(c.logo.value, _logo);
      c.restaurantDescriptionController.value.text = 'Phones, laptops and tablets';
      await save(tester, c);
      expect(uploaded, isEmpty);
      final Map<String, dynamic> after = await stored();
      expect(after['logo'], _logo);
      expect(after['description'], 'Phones, laptops and tablets');
      expect(deleted, isEmpty);
    });

    testWidgets('changing the logo replaces the saved one', (tester) async {
      final c = await form(tester, logo: _logo);
      c.logo.value = XFile('/data/cache/image_picker_2.png');
      await save(tester, c);
      expect(uploaded, ['/data/cache/image_picker_2.png']);
      expect((await stored())['logo'], _newLogo);
      expect(deleted, [_logo], reason: 'the old file goes once the store no longer points at it');
    });

    testWidgets('removing the logo saves the store without one', (tester) async {
      final c = await form(tester, logo: _logo);
      c.removeLogo();
      await save(tester, c);
      expect(uploaded, isEmpty);
      final Map<String, dynamic> after = await stored();
      expect(after['logo'], '');
      expect(VendorModel.fromJson(after).hasLogo, isFalse);
      expect(after['photos'], [_photo], reason: 'its photos stay');
      expect(deleted, [_logo]);
    });

    testWidgets('a logo that cannot be uploaded: nothing is saved, and the form keeps it to try again', (tester) async {
      final c = await form(tester, logo: _logo);
      final XFile picked = XFile('/data/cache/image_picker_3.png');
      c.logo.value = picked;
      c.restaurantNameController.value.text = 'Renamed store';
      c.uploadLogo = (XFile _) async => throw Exception('no connection');
      await save(tester, c, says: StoreLogo.uploadFailed);
      final Map<String, dynamic> after = await stored();
      expect(after['logo'], _logo, reason: 'the saved logo is still the old one');
      expect(after['title'], 'Tech store', reason: 'nothing else was saved either');
      expect(c.logo.value, same(picked));
      expect(deleted, isEmpty, reason: 'the saved logo is still in use');
      expect(EasyLoading.isShow, isFalse, reason: 'the loader is not left spinning');
    });

    testWidgets('a photo that cannot be uploaded: nothing is saved, the loader ends, and the photo already uploaded is not uploaded again', (tester) async {
      final c = await form(tester, logo: _logo);
      final XFile first = XFile('/data/cache/front.jpg');
      final XFile second = XFile('/data/cache/inside.jpg');
      c.images.addAll([first, second]);
      c.logo.value = XFile('/data/cache/logo.png');
      c.restaurantNameController.value.text = 'Renamed store';
      c.uploadPhoto = (XFile picked) async {
        if (picked == second) throw Exception('no connection');
        uploaded.add(picked.path);
        return 'https://firebasestorage.example/profileImage/owner/front.jpg';
      };
      await save(tester, c, says: 'The photos could not be uploaded. Check your connection and try again.');
      final Map<String, dynamic> after = await stored();
      expect((after['title'], after['logo']), ('Tech store', _logo), reason: 'nothing was saved');
      expect(after['photos'], [_photo]);
      expect(uploaded, ['/data/cache/front.jpg'], reason: 'the logo waits for the photos');
      expect(EasyLoading.isShow, isFalse, reason: 'the loader is not left spinning');
      expect(c.images, [_photo, 'https://firebasestorage.example/profileImage/owner/front.jpg', same(second)]);

      // Back online: only what is left is uploaded, then everything is saved.
      c.uploadPhoto = (XFile picked) async {
        uploaded.add(picked.path);
        return 'https://firebasestorage.example/profileImage/owner/inside.jpg';
      };
      await save(tester, c);
      expect(uploaded, ['/data/cache/front.jpg', '/data/cache/inside.jpg', '/data/cache/logo.png']);
      expect((await stored())['photos'], [_photo, 'https://firebasestorage.example/profileImage/owner/front.jpg', 'https://firebasestorage.example/profileImage/owner/inside.jpg']);
    });

    test('each photo is stored under its own name, with the moment of its upload', () {
      final DateTime at = DateTime.fromMicrosecondsSinceEpoch(1796467200000000);
      expect(StoreLogo.photoName('/data/cache/scaled_front.jpg', at: at), '1796467200000000_scaled_front.jpg');
      expect(StoreLogo.photoName('', at: at), '1796467200000000_image');
    });
  });

  group('the Store logo block', () {
    Future<void> show(WidgetTester tester, Object? logo, {VoidCallback? onChoose, VoidCallback? onRemove, Map<String, String> words = enUS, Locale locale = const Locale('en', 'US')}) async {
      // GetX keeps its words, its language and its navigator (so the page
      // before) between two apps of one test: start each from nothing.
      await tester.pumpWidget(const SizedBox.shrink());
      Get.clearTranslations();
      Get.locale = locale;
      await tester.pumpWidget(GetMaterialApp(
        translationsKeys: {'${locale.languageCode}_${locale.countryCode}': words},
        locale: locale,
        theme: DsTheme.light(),
        builder: (context, child) => DsBrandTheme(child: child!),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: StoreLogoField(logo: logo, onChoose: onChoose ?? () {}, onRemove: onRemove ?? () {}),
          ),
        ),
      ));
      await tester.pump();
    }

    testWidgets('a store without a logo is offered to upload one', (tester) async {
      int chosen = 0;
      await show(tester, null, onChoose: () => chosen++);
      expect(find.text('Upload logo'), findsOneWidget);
      expect(find.text('Change logo'), findsNothing);
      expect(find.text('Remove logo'), findsNothing);
      expect(find.byIcon(Icons.storefront_rounded), findsOneWidget, reason: 'the empty tile');
      await tester.tap(find.text('Upload logo'));
      expect(chosen, 1);
      // The empty tile opens the same choice.
      await tester.tap(find.byIcon(Icons.storefront_rounded));
      expect(chosen, 2);
    });

    testWidgets('a store with a logo can change it or remove it', (tester) async {
      int chosen = 0;
      int removed = 0;
      await show(tester, _logo, onChoose: () => chosen++, onRemove: () => removed++);
      expect(find.text('Change logo'), findsOneWidget);
      expect(find.text('Upload logo'), findsNothing);
      expect(find.byIcon(Icons.storefront_rounded), findsNothing);
      await tester.tap(find.text('Remove the logo'));
      expect(removed, 1);
      await tester.tap(find.text('Change logo'));
      expect(chosen, 1);
    });

    testWidgets('fits a narrow phone with large text, in every language', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const Map<String, (Map<String, String>, Locale)> languages = {
        'en': (enUS, Locale('en', 'US')),
        'fr': (trFR, Locale('fr', 'FR')),
        'ar': (lnAr, Locale('ar', 'AE')),
        'de': (deGR, Locale('de', 'DE')),
        'ru': (ruRU, Locale('ru', 'RU')),
      };
      for (final entry in languages.entries) {
        for (final Object? logo in [null, _logo]) {
          await show(tester, logo, words: entry.value.$1, locale: entry.value.$2);
          expect(tester.takeException(), isNull, reason: '${entry.key}, ${logo == null ? 'no logo' : 'a logo'}');
          expect(find.text(entry.value.$1[logo == null ? 'Upload logo' : 'Change logo']!), findsOneWidget, reason: entry.key);
        }
      }
    });
  });

  group('a store in a list', () {
    bool onWhite(WidgetTester tester, DsImage image) => find
        .ancestor(of: find.byWidget(image), matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == Colors.white))
        .evaluate()
        .isNotEmpty;

    for (final (String theme, ThemeData data) in [('light', DsTheme.light()), ('dark', DsTheme.dark())]) {
      testWidgets('$theme theme: its logo whole on white, else its photo filling the tile', (tester) async {
        await tester.pumpWidget(MaterialApp(
          theme: data,
          home: Scaffold(
            body: Row(children: [
              StoreTileImage.of(VendorModel.fromJson({'id': 'a', 'logo': _logo, 'photo': _photo}), size: 56),
              StoreTileImage.of(VendorModel.fromJson({'id': 'b', 'photo': _photo}), size: 56),
              const StoreTileImage(url: _logo, logo: true, size: 48),
            ]),
          ),
        ));
        await tester.pump();
        final List<DsImage> images = tester.widgetList<DsImage>(find.byType(DsImage)).toList();
        expect(images.map((i) => i.url), [_logo, _photo, _logo]);
        expect(images.map((i) => i.fit), [BoxFit.contain, BoxFit.cover, BoxFit.contain]);
        // A logo drawn for a light page (transparent around it) stays
        // readable on a dark card.
        expect(images.map((i) => onWhite(tester, i)), [true, false, true]);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('the texts', () {
    const Map<String, Map<String, String>> languages = {'en': enUS, 'fr': trFR, 'ar': lnAr, 'de': deGR, 'hi': hiIN, 'ja': jaJP, 'pt': ptPO, 'ru': ruRU, 'zh': zhCH};

    test('every new text is in every language of the Store app', () {
      for (final entry in languages.entries) {
        for (final String text in _texts) {
          expect(entry.value[text], isNotNull, reason: '${entry.key}: $text');
          expect(entry.value[text]!.trim(), isNotEmpty, reason: '${entry.key}: $text');
        }
      }
    });

    test('English shows them as written, the others are translated', () {
      for (final String text in _texts) {
        expect(enUS[text], text);
        for (final entry in languages.entries.where((e) => e.key != 'en')) {
          expect(entry.value[text], isNot(text), reason: '${entry.key}: $text');
        }
      }
    });
  });
}
