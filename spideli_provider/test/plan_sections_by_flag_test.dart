import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/subscription_controller.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/utils/service_names.dart';

/// The sections of the plan screen are told apart by their `serviceTypeFlag`,
/// never by their name, which the admin can change: an on-demand section the
/// admin named "Banner" was left out of the plan picker (and the screen never
/// loaded when it was the only one). A section saved without a flag keeps the
/// old "Banner" test.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    ServiceNames.reset();
    isSubscriptionModelApplied = false;
  });

  tearDown(() => MyAppState.currentUser = null);

  Future<void> section(String id, String name, {String? flag}) => db.collection(SECTION).doc(id).set({
        'id': id,
        'name': name,
        'isActive': true,
        if (flag != null) 'serviceTypeFlag': flag,
      });

  Future<List<String?>> sections() async => [for (final s in await FireStoreUtils.getSections()) s.id];

  /// The plan screen's section picker, for a provider without a section yet.
  Future<SubscriptionController> planScreen() async {
    MyAppState.currentUser = User(id: 'p1');
    final SubscriptionController controller = SubscriptionController();
    await controller.getInitPlanSettings();
    return controller;
  }

  group('FireStoreUtils.getSections', () {
    test('an on-demand section the admin named "Banner" is kept', () async {
      await section('od', 'Banner', flag: 'ondemand-service');
      expect(await sections(), ['od']);
    });

    test('a section with a flag is kept whatever its name', () async {
      await section('od', 'Services à domicile', flag: 'ondemand-service');
      await section('food', 'Banner', flag: 'delivery-service');
      expect(await sections(), unorderedEquals(['od', 'food']));
    });

    test('old data: a section saved without a flag is still left out when named "Banner"', () async {
      await section('old', 'Banner');
      await section('blank', 'Banner', flag: ' ');
      await section('od', 'Home services', flag: 'ondemand-service');
      expect(await sections(), ['od']);
    });

    test('old data: a section saved without a flag under another name is kept, as before', () async {
      await section('old', 'Bannière');
      expect(await sections(), ['old']);
    });
  });

  group('the plan screen', () {
    test('offers the on-demand section named "Banner" and opens on it', () async {
      await section('od', 'Banner', flag: 'ondemand-service');
      final SubscriptionController controller = await planScreen();
      expect([for (final s in controller.sectionsVal) s.id], ['od']);
      expect(controller.selectedSectionModeldata.value.id, 'od');
      expect(controller.isLoading.value, isFalse);
    });

    test('still offers only the on-demand sections, whatever their names', () async {
      await section('od', 'Banner', flag: 'ondemand-service');
      await section('od2', 'Services à domicile', flag: 'ondemand-service');
      await section('banner', 'Bannière', flag: 'delivery-service');
      await section('cab', 'Taxi', flag: 'cab-service');
      final SubscriptionController controller = await planScreen();
      expect([for (final s in controller.sectionsVal) s.id], unorderedEquals(['od', 'od2']));
    });

    test('old data: sections saved without a flag never reach it, named "Banner" or not', () async {
      await section('old', 'Banner');
      await section('old2', 'Bannière');
      await section('od', 'Home services', flag: 'ondemand-service');
      final SubscriptionController controller = await planScreen();
      expect([for (final s in controller.sectionsVal) s.id], ['od']);
      expect(controller.selectedSectionModeldata.value.id, 'od');
    });
  });
}
