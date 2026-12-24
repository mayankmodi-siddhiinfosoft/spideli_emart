import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/theme_controller.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/location_enable_screens/location_permission_screen.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/widget/osm_map/map_controller.dart';
import 'package:customer/widget/osm_map/map_picker_page.dart';
import 'package:customer/widget/place_picker/location_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A guest's "Set from map" (23 Dec 2026): the map asked for the location
/// permission before it opened, and a guest who declined could not set any
/// place. The map now opens without it, on the place last set or Yaoundé;
/// "Use current location" still asks, and a signed-in customer's "Set from
/// map" is unchanged.
class _Geo extends GeolocatorPlatform {
  _Geo(this.answer);
  LocationPermission answer;
  int asked = 0;
  int checked = 0;

  @override
  Future<LocationPermission> checkPermission() async {
    checked++;
    return answer;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    asked++;
    return answer;
  }

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) async => null;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async => throw const PermissionDeniedException('denied');
}

void main() {
  late _Geo geo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    Get.put(ThemeController());
    geo = _Geo(LocationPermission.denied);
    GeolocatorPlatform.instance = geo;
    Constant.userModel = null;
    Constant.selectedLocation = ShippingAddress();
    Constant.currentLocation = null;
    Constant.selectedMapType = 'osm';
  });

  tearDown(() {
    Get.reset();
    Constant.userModel = null;
    Constant.selectedLocation = ShippingAddress();
    Constant.selectedMapType = '';
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        translations: LocalizationService(),
        locale: LocalizationService.locale,
        fallbackLocale: LocalizationService.locale,
        builder: EasyLoading.init(),
        home: const LocationPermissionScreen(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> tapSetFromMap(WidgetTester tester) async {
    await tester.tap(find.text('Set from map'));
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('a guest: the map opens without asking for the location permission, on Yaoundé', (tester) async {
    await pump(tester);
    await tapSetFromMap(tester);

    expect(find.byType(MapPickerPage), findsOneWidget);
    expect(geo.asked, 0, reason: 'no permission prompt before the map');
    final OSMMapController map = Get.find<OSMMapController>();
    expect(map.askLocation, isFalse);
    expect(map.pickedPlace.value?.coordinates.latitude, LocationController.fallbackCenter.latitude);
    expect(map.pickedPlace.value?.coordinates.longitude, LocationController.fallbackCenter.longitude);
    // Back leaves the map: the guest can still choose "Use current location".
    Get.back();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Use current location'), findsOneWidget);
  });

  testWidgets('a guest with a place already set: the map opens there', (tester) async {
    Constant.selectedLocation = ShippingAddress(location: UserLocation(latitude: 4.0511, longitude: 9.7679));
    await pump(tester);
    await tapSetFromMap(tester);

    expect(find.byType(MapPickerPage), findsOneWidget);
    expect(geo.asked, 0);
    final OSMMapController map = Get.find<OSMMapController>();
    expect(map.pickedPlace.value?.coordinates.latitude, 4.0511);
    expect(map.pickedPlace.value?.coordinates.longitude, 9.7679);
  });

  testWidgets('a guest, Google map: the picker opens without the permission prompt', (tester) async {
    Constant.selectedMapType = 'google';
    await pump(tester);
    await tester.tap(find.text('Set from map'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(geo.asked, 0);
    expect(Get.isRegistered<LocationController>(), isTrue, reason: 'the Google picker opened');
    // Whatever the map widget does in a test, the picker itself starts on Yaoundé.
    expect(Get.find<LocationController>().selectedLocation.value, LocationController.fallbackCenter);
    tester.takeException();
  });

  testWidgets('"Use current location" still asks for the permission', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Use current location'));
    await tester.pump(const Duration(seconds: 1));
    expect(geo.asked, 1);
    expect(find.byType(MapPickerPage), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a signed-in customer: "Set from map" asks first, as before', (tester) async {
    Constant.userModel = UserModel(id: 'u1', role: 'customer');
    await pump(tester);
    await tester.tap(find.text('Set from map'));
    await tester.pump(const Duration(seconds: 1));
    expect(geo.asked, 1);
    expect(find.byType(MapPickerPage), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  test('the OSM picker opened by a signed-in flow still asks (default)', () {
    expect(OSMMapController().askLocation, isTrue);
  });
}
