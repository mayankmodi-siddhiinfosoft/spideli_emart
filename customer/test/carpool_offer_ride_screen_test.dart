import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/offer_ride_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Client point 68 (16 Dec 2026): "Publish the ride" said "Spideli does not
/// serve the place where the ride starts yet." for every ride from Yaoundé
/// or Douala. On live each city zone serves two regions (Cameroun and the
/// city's), and a ride took its region only from a zone of one region; the
/// customer, standing in such a zone, has no region of their own either. A
/// ride now takes the city's region, as the parcel flow orders them
/// (CpRules.rideRegion; its cases are in carpool_rules_test.dart).
void main() {
  late FakeFirebaseFirestore db;
  const Map<String, dynamic> yaounde = {'name': 'Yaoundé', 'address': 'Gare routière de Mvan, Yaoundé', 'latitude': 3.848, 'longitude': 11.5021};
  const Map<String, dynamic> douala = {'name': 'Douala', 'address': 'Gare routière de Bonabéri, Douala', 'latitude': 4.0511, 'longitude': 9.7679};

  /// A square zone of ±0.3 degrees around [lat], [lng] serving [regionIds].
  Map<String, dynamic> zoneDoc(String name, double lat, double lng, List<String> regionIds) => {
    'name': name,
    'publish': true,
    'regionIds': regionIds,
    'latitude': lat,
    'longitude': lng,
    'area': [GeoPoint(lat - 0.3, lng - 0.3), GeoPoint(lat - 0.3, lng + 0.3), GeoPoint(lat + 0.3, lng + 0.3), GeoPoint(lat + 0.3, lng - 0.3)],
  };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    CarpoolService.uidSource = () => 'driver_1';
    // The form checks the departure against the phone's clock.
    CarpoolService.now = DateTime.now;
    CarpoolService.routeSource = (_) async => null;
    // No geocoder (client point 68).
    CarpoolService.countrySource = (_, _) async => null;
    CarpoolService.clearCaches();
    CpRouteMap.enabled = false;
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    // The live shape: Cameroon's three regions in XAF; the Yaoundé and
    // Douala zones each serve Cameroun and the city's region.
    for (final (String id, String name) in const [('cm', 'Cameroun'), ('cm_yde', 'Yaounde-Cameroun'), ('cm_dla', 'Douala-Cameroun')]) {
      await db.doc('regions/$id').set({'name': name, 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    }
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('zone/z_yde').set(zoneDoc('Yaounde', 3.848, 11.5021, ['cm', 'cm_yde']));
    await db.doc('zone/z_dla').set(zoneDoc('Douala', 4.0511, 9.7679, ['cm', 'cm_dla']));
    await RegionService.ensureLoaded(force: true);
    // The customer stands in Bonanjo, Douala: a zone of two regions.
    Constant.selectedLocation = ShippingAddress(location: UserLocation(latitude: 4.0483, longitude: 9.7043));
    // The section (every region), the driver and their car, the car's type,
    // and bob's published ride, whose places the form offers.
    await db.doc('sections/sec_cp').set({
      'serviceTypeFlag': 'carpool-service',
      'carpoolSettings': {'publishNeedsVerification': false},
    });
    await db.doc('users/driver_1').set({'firstName': 'Eric'});
    await db.doc('carpool_vehicles/cpv_1').set({'userId': 'driver_1', 'vehicleTypeId': 'vt_car', 'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 123 AB', 'color': 'Grey', 'seats': 5});
    await db.doc('carpool_vehicle_types/vt_car').set({'name': 'Car', 'active': true, 'pricePerKm': 20});
    await db.doc('carpool_rides/cpr_bob').set({
      'id': 'cpr_bob',
      'driverId': 'bob',
      'sectionId': 'sec_cp',
      'regionId': 'cm_yde',
      'currency': 'XAF',
      'from': yaounde,
      'stopOvers': [],
      'to': douala,
      'legs': [
        {'from': yaounde, 'to': douala, 'distanceKm': 240, 'price': 5000},
      ],
      'pricePerSeat': 5000,
      'distanceKm': 240,
      'durationMin': 230,
      'departureAt': Timestamp.fromDate(DateTime.now().add(const Duration(days: 3))),
      'totalSeats': 3,
      'bookedSeats': 0,
      'womenOnly': false,
      'luggage': 1,
      'notes': '',
      'vehicleId': 'cpv_bob',
      'vehicle': {'makeName': 'Hyundai', 'modelName': 'Elantra', 'plateNumber': 'CE 456 CD', 'color': 'Blue', 'seats': 5},
      'status': 'published',
    });
  });

  tearDown(() async {
    Constant.selectedLocation = ShippingAddress();
    FireStoreUtils.fireStore = FakeFirebaseFirestore();
    await RegionService.ensureLoaded(force: true);
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: home));
    await frames(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final Finder f = find.byKey(Key(key));
    if (f.evaluate().isEmpty) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 4000));
      await frames(tester, 3);
    }
    await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(f);
    await frames(tester, 6);
  }

  /// The place [name] of the published rides, for the field [field].
  Future<void> choosePlace(WidgetTester tester, String field, String name) async {
    await tapKey(tester, field);
    await tester.tap(find.byKey(Key('cp_place_$name')));
    await frames(tester, 8);
  }

  /// The problem the form shows under its last section (scrolled to).
  Future<String?> problem(WidgetTester tester) async {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -4000));
    await frames(tester, 3);
    final Finder f = find.descendant(of: find.byKey(const Key('cp_offer_problem')), matching: find.byType(Text));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f.first).data;
  }

  test('a ride from Yaoundé or Douala has the city\'s region, in XAF', () {
    expect(RegionService.customerRegionId, isNull, reason: 'the customer stands in a zone of two regions');
    expect(CarpoolService.regionOf(CpPoint.fromJson(yaounde)), (regionId: 'cm_yde', currency: 'XAF'));
    expect(CarpoolService.regionOf(CpPoint.fromJson(douala)), (regionId: 'cm_dla', currency: 'XAF'));
    expect(CarpoolService.regionOf(const CpPoint(name: 'Edéa', latitude: 3.8, longitude: 10.1333)), isNull, reason: 'outside every zone, and no region of the customer');
  });

  testWidgets('publishing a ride from Yaoundé: no longer refused; written in Yaounde-Cameroun, in XAF', (tester) async {
    await open(tester, OfferRideScreen(section: SectionModel(id: 'sec_cp')));
    await choosePlace(tester, 'cp_offer_from', 'Yaoundé');
    await choosePlace(tester, 'cp_offer_to', 'Douala');

    // It said "Spideli does not serve the place where the ride starts yet."
    await tapKey(tester, 'cp_publish');
    expect(await problem(tester), "Choose the departure date and time.", reason: 'the place is served; the next check speaks');
    // The seat's price is suggested, in the region's currency.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 4000));
    await frames(tester, 3);
    await tester.scrollUntilVisible(find.byKey(const Key('cp_offer_price_0')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.descendant(of: find.byKey(const Key('cp_offer_price_0')), matching: find.text('XAF')), findsOneWidget);

    // Tomorrow at 08:00, typed in the date picker; the time picker's 08:00.
    final DateTime tomorrow = DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1));
    await tapKey(tester, 'cp_offer_day');
    await tester.tap(find.byTooltip('Switch to input'));
    await frames(tester, 3);
    await tester.enterText(find.byType(TextField).last, '${tomorrow.month.toString().padLeft(2, '0')}/${tomorrow.day.toString().padLeft(2, '0')}/${tomorrow.year}');
    await tester.tap(find.text('OK'));
    await frames(tester, 6);
    await tester.tap(find.text('OK'));
    await frames(tester, 6);

    await tapKey(tester, 'cp_publish');
    await frames(tester, 10);
    final rides = (await db.collection('carpool_rides').where('driverId', isEqualTo: 'driver_1').get()).docs;
    expect(rides.length, 1, reason: rides.isEmpty ? await problem(tester) : null);
    final Map<String, dynamic> ride = rides.single.data();
    expect([ride['regionId'], ride['currency'], ride['status']], ['cm_yde', 'XAF', 'published']);
    expect((ride['from'] as Map)['name'], 'Yaoundé');
    expect(ride['departureAt'], Timestamp.fromDate(DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 8)));

    // The last toast runs out.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a +91 number publishing from Yaoundé (a published ride\'s place): the start\'s country, geocoded, decides: Yaounde-Cameroun, in XAF', (tester) async {
    // India is served too. 17 Dec 2026 kept only the regions of the phone
    // number's country: "Spideli does not serve the place where the ride starts yet."
    await tester.runAsync(() async {
      await db.doc('regions/in').set({'name': 'India', 'countryCode': 'IN', 'currencyId': 'inr', 'publish': true});
      await db.doc('currencies/inr').set({'id': 'inr', 'code': 'INR', 'symbol': '₹', 'decimal_degits': 2, 'isActive': true});
      await RegionService.ensureLoaded(force: true);
    });
    Constant.userModel = UserModel(countryISOCode: 'IN');
    addTearDown(() => Constant.userModel = null);
    final List<double> asked = [];
    CarpoolService.countrySource = (latitude, _) async {
      asked.add(latitude);
      return 'CM';
    };
    await open(tester, OfferRideScreen(section: SectionModel(id: 'sec_cp')));
    await choosePlace(tester, 'cp_offer_from', 'Yaoundé');
    await choosePlace(tester, 'cp_offer_to', 'Douala');
    expect(asked, [3.848], reason: 'the start\'s position, geocoded once it was chosen');

    await tapKey(tester, 'cp_publish');
    expect(await problem(tester), "Choose the departure date and time.", reason: 'the place is served; the next check speaks');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 4000));
    await frames(tester, 3);
    await tester.scrollUntilVisible(find.byKey(const Key('cp_offer_price_0')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.descendant(of: find.byKey(const Key('cp_offer_price_0')), matching: find.text('XAF')), findsOneWidget);

    // Tomorrow at 08:00.
    final DateTime tomorrow = DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1));
    await tapKey(tester, 'cp_offer_day');
    await tester.tap(find.byTooltip('Switch to input'));
    await frames(tester, 3);
    await tester.enterText(find.byType(TextField).last, '${tomorrow.month.toString().padLeft(2, '0')}/${tomorrow.day.toString().padLeft(2, '0')}/${tomorrow.year}');
    await tester.tap(find.text('OK'));
    await frames(tester, 6);
    await tester.tap(find.text('OK'));
    await frames(tester, 6);

    await tapKey(tester, 'cp_publish');
    await frames(tester, 10);
    final rides = (await db.collection('carpool_rides').where('driverId', isEqualTo: 'driver_1').get()).docs;
    expect(rides.length, 1, reason: rides.isEmpty ? await problem(tester) : null);
    final Map<String, dynamic> ride = rides.single.data();
    expect([ride['regionId'], ride['currency']], ['cm_yde', 'XAF']);
    expect(ride['from'], yaounde, reason: 'the country is never written');
    expect(asked, [3.848], reason: 'the service checks with the country the form found');

    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
    expect(tester.takeException(), isNull);
  });
}
