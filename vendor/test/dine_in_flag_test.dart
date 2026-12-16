import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/app/special_discount_screen/special_discount_screen.dart';
import 'package:vendor/app/subscription_plan_screen/subscription_plan_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/special_discount_controller.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/subscription_plan_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/fire_store_utils.dart';

/// Sections as the admin saves them.
final SectionModel _restaurants = SectionModel(id: 'resto', name: 'Restaurants', dineInActive: true);

/// The same section, renamed by the admin: dine-in is still on.
final SectionModel _renamed = SectionModel(id: 'resto', name: 'Fast Food & Grill', dineInActive: true);

/// "Restaurant" in its name, dine-in off.
final SectionModel _supplies = SectionModel(id: 'supplies', name: 'Restaurant Supplies', dineInActive: false);

final SectionModel _grocery = SectionModel(id: 'grocery', name: 'Food Grocery', dineInActive: false);

/// A plan with the DineIn feature among the others. The app's own
/// [Features] does not read `dineIn` (so no card lists it today); this one
/// carries it, to see which section the card asks.
class _WithDineIn extends Features {
  _WithDineIn() : super(chat: true, qrCodeGenerate: false, ownerMobileApp: true);

  @override
  Map<String, dynamic> toJson() => {...super.toJson(), 'dineIn': true};
}

/// Dine-in is decided by the section's dine-in switch (`dine_in_active`,
/// set by the admin), not by the section's name, which the admin can change:
/// a section named "Restaurant ..." without dine-in was offered a dine-in
/// discount it could not use. The plan cards ask the section whose plans
/// they show, not the store's current section (a new store has none).
void main() {
  tearDown(() => Constant.selectedSection = null);

  group('a special discount\'s kind (Special Discounts screen)', () {
    late FakeFirebaseFirestore db;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.userModel = UserModel(id: 'u1', vendorID: 'v1');
    });

    tearDown(() {
      Get.reset();
      Constant.userModel = null;
    });

    /// The kinds the screen offers for Monday's slot, stored as [stored], in
    /// a store of [section].
    Future<List<String?>> offered(WidgetTester tester, SectionModel? section, {String stored = 'delivery'}) async {
      Constant.selectedSection = section;
      await db.doc('vendors/v1').set({
        'id': 'v1',
        'title': 'Store',
        'specialDiscount': [
          for (final String day in ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'])
            {
              'day': day,
              'timeslot': [
                if (day == 'Monday') {'from': '12:00', 'to': '15:00', 'discount': '10', 'type': 'percentage', 'discount_type': stored},
              ],
            },
        ],
      });
      // Read first, so the loading skeleton is not what is drawn.
      final SpecialDiscountController controller = Get.put(SpecialDiscountController());
      await tester.pump();
      expect(controller.isLoading.value, isFalse);
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const SpecialDiscountScreen()));
      await tester.pumpAndSettle();
      final DropdownButton<String> kind = tester.widget(find.descendant(of: find.byKey(ValueKey('kind_0_0_$stored')), matching: find.byType(DropdownButton<String>)));
      return [for (final DropdownMenuItem<String> item in kind.items!) item.value];
    }

    testWidgets('a section named "Restaurant ..." without dine-in: delivery only (dine-in was offered)', (tester) async {
      expect(await offered(tester, _supplies), [SpecialDiscountController.deliveryDiscountOption]);
    });

    testWidgets('the dine-in section, also once the admin renamed it', (tester) async {
      expect(await offered(tester, _renamed), SpecialDiscountController.discountTypeOptions);
    });

    testWidgets('Restaurants with dine-in on, as before', (tester) async {
      expect(await offered(tester, _restaurants), SpecialDiscountController.discountTypeOptions);
    });

    testWidgets('a section without dine-in, and a store whose section is not known, as before', (tester) async {
      expect(await offered(tester, _grocery), [SpecialDiscountController.deliveryDiscountOption]);
      await tester.pumpWidget(const SizedBox());
      Get.reset();
      expect(await offered(tester, null), [SpecialDiscountController.deliveryDiscountOption]);
    });

    testWidgets('a section saved without the switch has dine-in off, as in the rest of the app', (tester) async {
      final SectionModel saved = SectionModel.fromJson({'id': 'old', 'name': 'Restaurants'});
      expect(saved.dineInActive, isFalse);
      expect(await offered(tester, saved), [SpecialDiscountController.deliveryDiscountOption]);
    });

    testWidgets('a slot already saved as a dine-in discount keeps its kind', (tester) async {
      expect(await offered(tester, _supplies, stored: 'dinein'), SpecialDiscountController.discountTypeOptions);
    });
  });

  group('the plan cards\' features (Subscription Plan screen)', () {
    List<String> listed(SectionModel shown, {Features? features}) => [
      for (final MapEntry<String, dynamic> entry in SubscriptionPlanWidget.listedFeatures(SubscriptionPlanModel(id: 'gold', name: 'Gold', features: features ?? _WithDineIn()), shown)) entry.key,
    ];

    test('DineIn is listed for a section with dine-in, also once renamed', () {
      expect(listed(_restaurants), ['chat', 'qrCodeGenerate', 'ownerMobileApp', 'dineIn']);
      expect(listed(_renamed), contains('dineIn'));
    });

    test('not for a section without dine-in, whatever its name', () {
      expect(listed(_supplies), ['chat', 'qrCodeGenerate', 'ownerMobileApp']);
      expect(listed(_grocery), isNot(contains('dineIn')));
      expect(listed(SectionModel()), isNot(contains('dineIn')), reason: 'no section chosen yet');
    });

    test('the section whose plans are shown decides, not the store\'s current one', () {
      Constant.selectedSection = _restaurants;
      expect(listed(_grocery), isNot(contains('dineIn')));
      // A new store has no section yet, and is choosing Restaurants.
      Constant.selectedSection = null;
      expect(listed(_restaurants), contains('dineIn'));
    });

    test('the other features are listed everywhere, as before', () {
      expect(listed(_grocery, features: Features(chat: true, qrCodeGenerate: true, ownerMobileApp: false)), ['chat', 'qrCodeGenerate', 'ownerMobileApp']);
      expect(SubscriptionPlanWidget.listedFeatures(SubscriptionPlanModel(id: 'free'), _restaurants), isEmpty);
    });

    test('the card asks it for the section whose plans it shows, never by a name', () {
      final String screen = File('lib/app/subscription_plan_screen/subscription_plan_screen.dart').readAsStringSync();
      expect(screen, contains('listedFeatures(subscriptionPlanModel, controller.selectedSectionModel.value)'));
      expect(screen, isNot(contains('SectionWords')));
    });
  });
}
