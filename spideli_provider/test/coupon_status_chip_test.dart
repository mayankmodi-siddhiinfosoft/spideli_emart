import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/coupon_controller.dart';
import 'package:spideliprovider/model/coupon_model.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/services/localization_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/coupon/coupon_list.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';

/// The coupon list's status chip. A coupon saved with "Activer" off
/// (isEnabled false) showed the green "Active" ("نشط") chip as long as it had
/// not expired: seen on the emulator, 23 Dec 2026 (eve 2). It now reads
/// "Disabled"; an expired coupon still reads "Expired".
class _ListedCoupons extends CouponController {
  _ListedCoupons(List<CouponModel> coupons) {
    couponModel.value = coupons;
  }

  @override
  getCouponData() async {}
}

void main() {
  final Timestamp later = Timestamp.fromDate(DateTime.now().add(const Duration(days: 30)));
  final Timestamp earlier = Timestamp.fromDate(DateTime.now().subtract(const Duration(days: 2)));

  Widget host(Locale locale) => ChangeNotifierProvider(
        create: (_) => DarkThemeProvider(),
        child: GetMaterialApp(
          debugShowCheckedModeBanner: false,
          theme: DsTheme.light(),
          translationsKeys: LocalizationService().keys,
          locale: locale,
          builder: EasyLoading.init(),
          home: const CouponList(),
        ),
      );

  Future<void> show(WidgetTester tester, List<CouponModel> coupons, {Locale locale = const Locale('en', 'US')}) async {
    tester.view.physicalSize = const Size(460, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    currencyData = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
    addTearDown(() => currencyData = null);
    Get.put<CouponController>(_ListedCoupons(coupons));
    await tester.pumpWidget(host(locale));
    for (int i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  CouponModel coupon(String code, {required bool? enabled, required Timestamp expiresAt}) =>
      CouponModel(id: code, code: code, discount: '500', discountType: 'Fix Price', expiresAt: expiresAt, isEnabled: enabled, image: '');

  testWidgets('a coupon saved disabled reads Disabled, not Active', (tester) async {
    await show(tester, [coupon('QAOFF', enabled: false, expiresAt: later)]);
    expect(find.text('Disabled'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
  });

  testWidgets('an enabled coupon reads Active; an expired one Expired, enabled or not', (tester) async {
    await show(tester, [
      coupon('QAON', enabled: true, expiresAt: later),
      coupon('QAOLD', enabled: true, expiresAt: earlier),
      coupon('QAOLDOFF', enabled: false, expiresAt: earlier),
    ]);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Expired'), findsNWidgets(2));
    expect(find.text('Disabled'), findsNothing);
  });

  testWidgets('a coupon without the field (older data) still reads Active', (tester) async {
    await show(tester, [coupon('QAOLDDATA', enabled: null, expiresAt: later)]);
    expect(find.text('Active'), findsOneWidget);
  });

  testWidgets('French', (tester) async {
    await show(tester, [coupon('QAOFF', enabled: false, expiresAt: later)], locale: const Locale('fr'));
    expect(find.text('Désactivée'), findsOneWidget);
    expect(find.text('Actif'), findsNothing);
  });

  testWidgets('Arabic', (tester) async {
    await show(tester, [coupon('QAOFF', enabled: false, expiresAt: later)], locale: const Locale('ar'));
    expect(find.text('معطّلة'), findsOneWidget);
    expect(find.text('نشط'), findsNothing);
  });
}
