import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/app/add_restaurant_screen/add_restaurant_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/add_restaurant_controller.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/subscription_plan_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/ds/ds.dart';

/// Store Details: the profile (with the selected store's plan) arrives when
/// the test says.
class _Profile extends AddRestaurantController {
  final Completer<UserModel> profile = Completer<UserModel>();

  @override
  Future<void> getRestaurant() async {
    userModel.value = await profile.future;
    isLoading.value = false;
  }
}

UserModel _owner({required bool qr}) => UserModel(
      id: 'owner',
      role: 'vendor',
      vendorID: 's1',
      subscriptionPlan: SubscriptionPlanModel(id: 'p1', features: Features(qrCodeGenerate: qr)),
    );

/// The "Generate QR Code" button of Store Details shows when the store's plan
/// allows QR codes. It was checked once, 3 s after the page opened: a slower
/// profile load hid it until the page was opened again (emulator, 22 Dec 2026).
void main() {
  late _Profile controller;

  Future<void> open(WidgetTester tester) async {
    Constant.selectedSection = SectionModel(id: 'food', name: 'Food', serviceTypeFlag: 'delivery-service');
    Constant.currencyModel = CurrencyModel(symbol: 'FCFA', code: 'XAF', decimalDigits: 0, symbolAtRight: true);
    addTearDown(() {
      Constant.selectedSection = null;
      Constant.currencyModel = null;
    });
    addTearDown(Get.reset);
    await tester.pumpWidget(GetMaterialApp(
      translationsKeys: const {'en_US': enUS},
      locale: const Locale('en', 'US'),
      theme: DsTheme.light(),
      builder: (context, child) => DsBrandTheme(child: EasyLoading.init()(context, child)),
      home: const Scaffold(body: Center(child: Text('home'))),
    ));
    controller = Get.put<AddRestaurantController>(_Profile()) as _Profile;
    Get.to(() => const AddRestaurantScreen());
    // The form's skeleton shimmers while it loads: no settling.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  final Finder button = find.text('Generate QR Code');

  testWidgets('a profile that arrives after 3 s still shows the button', (tester) async {
    await open(tester);
    expect(button, findsNothing, reason: 'no plan read yet');
    await tester.pump(const Duration(seconds: 4));
    expect(button, findsNothing);

    controller.profile.complete(_owner(qr: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(button, findsOneWidget);
  });

  testWidgets('a plan without QR codes shows no button', (tester) async {
    await open(tester);
    controller.profile.complete(_owner(qr: false));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(button, findsNothing);
  });

  testWidgets('the button follows the plan of the profile as loaded again', (tester) async {
    await open(tester);
    controller.profile.complete(_owner(qr: false));
    await tester.pump(const Duration(seconds: 4));
    expect(button, findsNothing);
    controller.userModel.value = _owner(qr: true);
    await tester.pump();
    expect(button, findsOneWidget);
    // The form's entrance animation runs out.
    await tester.pump(const Duration(seconds: 2));
  });
}
