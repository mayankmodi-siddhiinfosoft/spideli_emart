import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/on_demand_home_controller.dart';
import 'package:customer/models/category_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/screen_ui/on_demand_service/on_demand_home_screen.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Every On Demand service card is one height, whatever its photo, title or
/// category, and as tall as its text needs. Cards used to take their photo's
/// shape; a fixed height then left the favourite button too little room.
void main() {
  late OnDemandHomeController controller;

  setUp(() {
    Constant.currencyModel = CurrencyModel(id: 'xaf', code: 'XAF', symbol: 'FCFA', symbolatright: true, decimal: 0);
    // Not registered with Get, so it loads nothing: its cached category
    // answers the cards, and any other category is still loading.
    controller = OnDemandHomeController()..categories.add(CategoryModel(id: 'cleaning', title: 'Cleaning'));
  });

  Widget host(Widget child, {double textScale = 1}) => GetMaterialApp(
    theme: DsTheme.light(),
    builder: (context, page) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: page!),
    home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [child])),
  );

  ProviderServiceModel service(String title, {String? disPrice = '199', String categoryId = 'cleaning'}) => ProviderServiceModel(
    id: title,
    title: title,
    categoryId: categoryId,
    price: '229',
    disPrice: disPrice,
    priceUnit: 'Hourly',
    days: const ['Monday'],
    startTime: '08:00',
    endTime: '18:00',
  );

  final List<ProviderServiceModel> services = [
    service('Home Painting'),
    service('Nettoyage de voiture à domicile et au lieu de service, avec produits'),
    service('Lavage habit', disPrice: '0'),
    service('Washing machine repairing and service', categoryId: 'not-loaded-yet'),
  ];

  /// The card's row of photo and text: the card less its border and margin.
  double rowHeight(WidgetTester tester) => tester.getSize(find.descendant(of: find.byType(ServiceView), matching: find.byType(Row)).first).height;

  Future<double> pumpCard(WidgetTester tester, ProviderServiceModel s, {double textScale = 1}) async {
    await tester.pumpWidget(host(ServiceView(provider: s, controller: controller), textScale: textScale));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: '${s.title} at text size $textScale');
    return rowHeight(tester);
  }

  testWidgets('the height the Home Painting card had: the favourite button, the category and the price', (tester) async {
    expect(await pumpCard(tester, services.first), closeTo(12 + 48 + 2 + 18 + 8 + 22 + 12, 0.5));
  });

  for (final double textScale in [1.0, 1.3]) {
    testWidgets('one height for every card, without overflowing, at text size $textScale', (tester) async {
      final Set<String> heights = {};
      for (final ProviderServiceModel s in services) {
        heights.add((await pumpCard(tester, s, textScale: textScale)).toStringAsFixed(1));
      }
      expect(heights, hasLength(1));
    });
  }

  testWidgets('a narrow phone with large text shortens the title rather than overflowing', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpCard(tester, services[1], textScale: 1.3);
  });
}
