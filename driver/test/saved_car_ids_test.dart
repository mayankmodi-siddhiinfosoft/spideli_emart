import 'dart:async';

import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/driver_create_controller.dart';
import 'package:driver/controllers/signup_controller.dart';
import 'package:driver/controllers/vehicle_information_controller.dart';
import 'package:driver/models/car_makes.dart';
import 'package:driver/models/car_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/saved_car.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Name sweep 26-30: the car make and model saved for a cab / rental section
/// (`users.vehicleDetails[sectionId]`) are found again by their ids
/// (`carMakeId`, `carModelId`, saved next to the `carBrand` / `carModel`
/// names), and a make's models by its id (`car_model.car_make_id`), not only
/// by names the admin may rename.
void main() {
  late FakeFirebaseFirestore db;

  // The admin renamed the make "Toyota" to "Toyota Motors" and its model
  // "Corolla" to "Corolla Cross". The models still carry the make's old name
  // (`car_make_name`): renaming a make does not touch them. Honda's are as
  // they were; "Jazz" is an older model saved without `car_make_id`.
  Future<void> seed() async {
    await db.collection('car_make').doc('mk_honda').set({'id': 'mk_honda', 'name': 'Honda', 'isActive': true});
    await db.collection('car_make').doc('mk_toyota').set({'id': 'mk_toyota', 'name': 'Toyota Motors', 'isActive': true});
    for (final Map<String, dynamic> model in const [
      {'id': 'md_auris', 'name': 'Auris', 'car_make_id': 'mk_toyota', 'car_make_name': 'Toyota', 'isActive': true},
      {'id': 'md_civic', 'name': 'Civic', 'car_make_id': 'mk_honda', 'car_make_name': 'Honda', 'isActive': true},
      {'id': 'md_corolla', 'name': 'Corolla Cross', 'car_make_id': 'mk_toyota', 'car_make_name': 'Toyota', 'isActive': true},
      {'id': 'md_jazz', 'name': 'Jazz', 'car_make_name': 'Honda', 'isActive': true},
      {'id': 'md_prius', 'name': 'Prius', 'car_make_id': 'mk_toyota', 'car_make_name': 'Toyota', 'isActive': false},
      {'id': 'md_yaris', 'name': 'Yaris', 'car_make_id': 'mk_toyota', 'car_make_name': 'Toyota', 'isActive': true},
    ]) {
      await db.collection('car_model').doc(model['id'] as String).set(model);
    }
    await db.collection('sections').doc('cab1').set({'id': 'cab1', 'name': 'Taxi Douala', 'serviceTypeFlag': 'cab-service', 'isActive': true});
    await db.collection('vehicle_type').doc('vt_sedan').set({'id': 'vt_sedan', 'name': 'Sedan', 'sectionId': 'cab1', 'isActive': true});
  }

  // Saved by this version, before the admin's renames.
  const Map<String, dynamic> savedWithIds = {
    'vehicleId': 'vt_sedan',
    'vehicleType': 'Sedan',
    'carBrand': 'Toyota',
    'carMakeId': 'mk_toyota',
    'carModel': 'Corolla',
    'carModelId': 'md_corolla',
    'carPlateNumber': 'LT 123 AB',
    'rideType': 'ride',
  };

  // Saved before the ids existed.
  const Map<String, dynamic> savedBefore = {
    'vehicleId': 'vt_sedan',
    'vehicleType': 'Sedan',
    'carBrand': 'Honda',
    'carModel': 'Civic',
    'carPlateNumber': 'LT 456 CD',
    'rideType': 'ride',
  };

  // Changed to a Honda Civic by an app version that does not save the ids:
  // the Toyota's ids stayed behind (a save writes field by field).
  final Map<String, dynamic> changedByOlderApp = {
    ...savedWithIds,
    'carBrand': 'Honda',
    'carModel': 'Civic',
  };

  List<String?> ids(Iterable<CarModel> models) => [for (final CarModel m in models) m.id];

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.userModel = null;
    await seed();
  });

  tearDown(() {
    Constant.userModel = null;
    VehicleInformationController.uidSource = FireStoreUtils.getCurrentUid;
    DriverCreateController.uidSource = FireStoreUtils.getCurrentUid;
  });

  group('SavedCar: the make and model a record names', () {
    final CarMakes toyota = CarMakes(id: 'mk_toyota', name: 'Toyota Motors');
    final CarMakes honda = CarMakes(id: 'mk_honda', name: 'Honda');
    final CarMakes otherHonda = CarMakes(id: 'mk_honda_2', name: 'Honda');
    final List<CarMakes> makes = [toyota, honda, otherHonda];

    test('the id finds a make the admin renamed', () {
      expect(SavedCar.make(makes, id: 'mk_toyota', name: 'Toyota'), same(toyota));
    });

    test('without an id, the name decides, as before', () {
      expect(SavedCar.make(makes, name: 'Honda'), same(honda));
      expect(SavedCar.make(makes, id: '', name: 'Honda'), same(honda));
      expect(SavedCar.make(makes, name: 'Toyota'), isNull, reason: 'renamed, and nothing else to find it by');
    });

    test('the id picks between two makes of the same name', () {
      expect(SavedCar.make(makes, id: 'mk_honda_2', name: 'Honda'), same(otherHonda));
    });

    test('a name an older app saved without its id decides over the id it left behind', () {
      expect(SavedCar.make(makes, id: 'mk_toyota', name: 'Honda'), same(honda));
    });

    test('an unknown id and name: none', () {
      expect(SavedCar.make(makes, id: 'mk_gone', name: 'Lada'), isNull);
    });

    test('a model the same way', () {
      final CarModel corolla = CarModel(id: 'md_corolla', name: 'Corolla Cross');
      final CarModel yaris = CarModel(id: 'md_yaris', name: 'Yaris');
      expect(SavedCar.model([yaris, corolla], id: 'md_corolla', name: 'Corolla'), same(corolla));
      expect(SavedCar.model([yaris, corolla], name: 'Yaris'), same(yaris));
      expect(SavedCar.model([yaris, corolla], name: 'Corolla'), isNull);
    });

    test('a save writes the names and their ids', () {
      expect(SavedCar.fields(toyota, CarModel(id: 'md_corolla', name: 'Corolla Cross')), {
        'carBrand': 'Toyota Motors',
        'carMakeId': 'mk_toyota',
        'carModel': 'Corolla Cross',
        'carModelId': 'md_corolla',
      });
      expect(SavedCar.fields(CarMakes(), null), {'carBrand': '', 'carMakeId': '', 'carModel': '', 'carModelId': ''});
    });
  });

  group("a make's models", () {
    test('are found by its id when they still carry its old name', () async {
      expect(ids(await FireStoreUtils.getCarModel('Toyota Motors', makeId: 'mk_toyota')), ['md_auris', 'md_corolla', 'md_yaris']);
    });

    test('by the name too: an older model without the id is kept, none twice', () async {
      expect(ids(await FireStoreUtils.getCarModel('Honda', makeId: 'mk_honda')), ['md_civic', 'md_jazz']);
    });

    test('without the id, by the name alone, as before', () async {
      expect(ids(await FireStoreUtils.getCarModel('Honda')), ['md_civic', 'md_jazz']);
      expect(await FireStoreUtils.getCarModel('Toyota Motors'), isEmpty);
    });
  });

  group("the driver's Vehicle Information screen", () {
    setUp(() => VehicleInformationController.uidSource = () => 'd1');

    Future<VehicleInformationController> open(Map<String, dynamic> saved) async {
      await db.collection('users').doc('d1').set({
        'id': 'd1',
        'role': 'driver',
        'firstName': 'Eric',
        'sectionIds': ['cab1'],
        'vehicleDetails': {'cab1': saved},
      });
      final VehicleInformationController controller = VehicleInformationController(initialServiceType: 'cab-service');
      await controller.loadUserData();
      return controller;
    }

    test('a make and a model the admin renamed stay selected (saved with their ids)', () async {
      final VehicleInformationController c = await open(savedWithIds);
      expect(c.selectedCarMakesPerSection['cab1']!.value.id, 'mk_toyota');
      expect(c.selectedCarMakesPerSection['cab1']!.value, same(c.carMakesList.firstWhere((m) => m.id == 'mk_toyota')), reason: 'one of the listed makes');
      expect(ids(c.carModelListPerSection['cab1']!), ['md_auris', 'md_corolla', 'md_yaris']);
      expect(c.selectedCarModelPerSection['cab1']!.value.id, 'md_corolla', reason: 'not the first model of the brand');
    });

    test('saved before the ids: found by name, as before', () async {
      final VehicleInformationController c = await open(savedBefore);
      expect(c.selectedCarMakesPerSection['cab1']!.value.id, 'mk_honda');
      expect(ids(c.carModelListPerSection['cab1']!), ['md_civic', 'md_jazz']);
      expect(c.selectedCarModelPerSection['cab1']!.value.id, 'md_civic');
    });

    test('saved before the ids and renamed since: as before, the brand is to pick again', () async {
      final VehicleInformationController c = await open({...savedBefore, 'carBrand': 'Toyota', 'carModel': 'Corolla'});
      expect(c.selectedCarMakesPerSection['cab1']!.value.id, isNull);
      expect(ids(c.carModelListPerSection['cab1']!), ['md_auris', 'md_corolla', 'md_yaris'], reason: 'by the saved name, as before');
    });

    test('changed by an older app version: the names it saved decide', () async {
      final VehicleInformationController c = await open(changedByOlderApp);
      expect(c.selectedCarMakesPerSection['cab1']!.value.id, 'mk_honda');
      expect(c.selectedCarModelPerSection['cab1']!.value.id, 'md_civic');
    });

    test('a brand picked on the screen lists its models, though they carry its old name', () async {
      final VehicleInformationController c = await open(savedBefore);
      c.selectedCarMakesPerSection['cab1']!.value = c.carMakesList.firstWhere((m) => m.id == 'mk_toyota');
      await c.getCarModelForSection('cab1');
      expect(ids(c.carModelListPerSection['cab1']!), ['md_auris', 'md_corolla', 'md_yaris']);
      expect(c.selectedCarModelPerSection['cab1']!.value.id, 'md_auris');
    });
  });

  // ── Screens with a loader (EasyLoading needs its overlay) ────────────────

  Future<void> start(WidgetTester tester) => tester.pumpWidget(GetMaterialApp(locale: const Locale('en'), builder: EasyLoading.init(), home: const Scaffold()));

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<T> run<T>(WidgetTester tester, Future<T> Function() work) async {
    final Future<T> future = work();
    await settle(tester);
    return future;
  }

  Future<void> finish(WidgetTester tester) async {
    await settle(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  }

  Future<Map<String, dynamic>> savedCar(String uid) async => Map<String, dynamic>.from((await db.collection('users').doc(uid).get()).data()!['vehicleDetails']['cab1'] as Map);

  group("the driver's Vehicle Information screen saves", () {
    setUp(() => VehicleInformationController.uidSource = () => 'd1');

    Future<VehicleInformationController> open(WidgetTester tester, Map<String, dynamic> saved) async {
      await db.collection('users').doc('d1').set({
        'id': 'd1',
        'role': 'driver',
        'firstName': 'Eric',
        'sectionIds': ['cab1'],
        'vehicleDetails': {'cab1': saved},
      });
      final VehicleInformationController controller = VehicleInformationController(initialServiceType: 'cab-service');
      await run(tester, controller.loadUserData);
      return controller;
    }

    testWidgets('the ids next to the names, renamed or not', (tester) async {
      await start(tester);
      final VehicleInformationController c = await open(tester, savedWithIds);
      await run(tester, c.saveVehicleInformation);
      expect(await savedCar('d1'), {
        'vehicleId': 'vt_sedan',
        'vehicleType': 'Sedan',
        'carBrand': 'Toyota Motors',
        'carMakeId': 'mk_toyota',
        'carModel': 'Corolla Cross',
        'carModelId': 'md_corolla',
        'carPlateNumber': 'LT 123 AB',
        'rideType': 'ride',
      });
      await finish(tester);
    });

    testWidgets('a record saved before, or changed by an older app, gets the right ids', (tester) async {
      await start(tester);
      for (final Map<String, dynamic> saved in [savedBefore, changedByOlderApp]) {
        final VehicleInformationController c = await open(tester, saved);
        await run(tester, c.saveVehicleInformation);
        final Map<String, dynamic> car = await savedCar('d1');
        expect([car['carBrand'], car['carMakeId'], car['carModel'], car['carModelId']], ['Honda', 'mk_honda', 'Civic', 'md_civic']);
      }
      await finish(tester);
    });
  });

  group("a company's edit-driver screen", () {
    setUp(() {
      Constant.userModel = UserModel(id: 'o1', role: 'driver', isOwner: true, sectionIds: ['cab1']);
      DriverCreateController.uidSource = () => 'o1';
    });

    Future<DriverCreateController> open(WidgetTester tester, Map<String, dynamic> saved) async {
      final Map<String, dynamic> profile = {
        'id': 'd2',
        'role': 'driver',
        'ownerId': 'o1',
        'firstName': 'Awa',
        'email': 'awa@spideli.test',
        'sectionIds': ['cab1'],
        'vehicleDetails': {'cab1': saved},
      };
      await db.collection('users').doc('d2').set(profile);
      unawaited(Get.to(() => const Scaffold(body: Text('Edit driver')), arguments: {'driverModel': UserModel.fromJson(profile)}));
      await settle(tester);
      final DriverCreateController controller = DriverCreateController();
      await run(tester, controller.getArguments);
      return controller;
    }

    testWidgets('a make and a model the admin renamed stay selected (saved with their ids)', (tester) async {
      await start(tester);
      final DriverCreateController c = await open(tester, savedWithIds);
      expect(c.selectedSections.map((s) => s.id), ['cab1']);
      expect(c.selectedCarMakesPerSection['cab1']!.value.id, 'mk_toyota');
      expect(ids(c.carModelListPerSection['cab1']!), ['md_auris', 'md_corolla', 'md_yaris']);
      expect(c.selectedCarModelPerSection['cab1']!.value.id, 'md_corolla', reason: 'not the first model of the brand');
      await finish(tester);
    });

    testWidgets('saved before the ids: found by name, as before', (tester) async {
      await start(tester);
      final DriverCreateController c = await open(tester, savedBefore);
      expect(c.selectedCarMakesPerSection['cab1']!.value.id, 'mk_honda');
      expect(c.selectedCarModelPerSection['cab1']!.value.id, 'md_civic');
      await finish(tester);
    });

    testWidgets("the company's save writes the ids next to the names", (tester) async {
      await start(tester);
      final DriverCreateController c = await open(tester, savedWithIds);
      await run(tester, c.updateDriver);
      final Map<String, dynamic> car = await savedCar('d2');
      expect([car['carBrand'], car['carMakeId'], car['carModel'], car['carModelId']], ['Toyota Motors', 'mk_toyota', 'Corolla Cross', 'md_corolla']);
      await finish(tester);
    });

    // The test above starts with the right ids already saved; these records
    // have none, or an older app's stale ones, so only the save can put them.
    testWidgets("the company's save gives a record saved before, or changed by an older app, the right ids", (tester) async {
      await start(tester);
      for (final Map<String, dynamic> saved in [savedBefore, changedByOlderApp]) {
        final DriverCreateController c = await open(tester, saved);
        await run(tester, c.updateDriver);
        final Map<String, dynamic> car = await savedCar('d2');
        expect([car['carBrand'], car['carMakeId'], car['carModel'], car['carModelId']], ['Honda', 'mk_honda', 'Civic', 'md_civic'],
            reason: identical(saved, savedBefore) ? 'saved before the ids' : 'changed by an older app');
      }
      await finish(tester);
    });

    testWidgets('a brand picked lists its models, though they carry its old name', (tester) async {
      await start(tester);
      final DriverCreateController c = await open(tester, savedBefore);
      c.selectedCarMakesPerSection['cab1']!.value = c.carMakesList.firstWhere((m) => m.id == 'mk_toyota');
      await run(tester, () => c.getCarModelForSection('cab1'));
      expect(ids(c.carModelListPerSection['cab1']!), ['md_auris', 'md_corolla', 'md_yaris']);
      await finish(tester);
    });
  });

  testWidgets('sign-up: a brand picked lists its models, though they carry its old name', (tester) async {
    await start(tester);
    final SignupController c = SignupController();
    c.selectedCarMakesPerSection['cab1'] = Rx<CarMakes>(CarMakes(id: 'mk_toyota', name: 'Toyota Motors'));
    c.carModelListPerSection['cab1'] = <CarModel>[].obs;
    c.selectedCarModelPerSection['cab1'] = Rx<CarModel>(CarModel());
    await run(tester, () => c.getCarModelForSection('cab1'));
    expect(ids(c.carModelListPerSection['cab1']!), ['md_auris', 'md_corolla', 'md_yaris']);
    await finish(tester);
  });
}
