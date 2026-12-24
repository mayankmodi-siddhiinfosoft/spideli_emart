import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/lang/app_fr.dart';
import 'package:spideliworker/model/currency_model.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/model/provider_service_model.dart';
import 'package:spideliworker/services/localization_service.dart';
import 'package:spideliworker/utils/orders_history_export.dart';
import 'package:spideliworker/utils/orders_history_pdf.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// The Worker in French (emulator, 22 Dec 2026): Flutter's own words (date
/// picker, buttons, tooltips, the tabs' "Tab 1 of 3" that TalkBack reads) and
/// every date were English, and so was the "/hr" of an hourly price.
void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    Get.addTranslations(LocalizationService().keys);
    Get.fallbackLocale = LocalizationService.locale;
  });
  tearDown(() {
    Intl.defaultLocale = null;
    Get.locale = LocalizationService.locale;
  });

  final DateTime day = DateTime(2026, 12, 14, 9, 30);

  testWidgets('dates follow the language chosen, and switch back, on the screen too', (tester) async {
    await tester.pumpWidget(GetMaterialApp(
      translations: LocalizationService(),
      locale: LocalizationService.locale,
      fallbackLocale: LocalizationService.locale,
      localizationsDelegates: LocalizationService.flutterDelegates,
      supportedLocales: LocalizationService.locales,
      home: Builder(builder: (_) => Scaffold(body: Text(DateFormat('dd MMM yyyy').format(day)))),
    ));
    expect(find.text('14 Dec 2026'), findsOneWidget);

    // As the language screen and the sign-in screens' button switch it.
    LocalizationService().changeLocale('fr');
    await tester.pumpAndSettle();
    expect(find.text('14 déc. 2026'), findsOneWidget);
    expect(DateFormat('EEEE, dd MMM yyyy').format(day), 'lundi, 14 déc. 2026');

    LocalizationService().changeLocale('en');
    await tester.pumpAndSettle();
    expect(find.text('14 Dec 2026'), findsOneWidget);
  });

  test('the app starts with dates in its language', () {
    final String main = File('lib/main.dart').readAsStringSync();
    final int prepared = main.indexOf('await AppLanguage.prepare();');
    final int follows = main.indexOf('LocalizationService.followInIntl(AppLanguage.startLocale);');
    expect(prepared, greaterThan(0));
    expect(follows, greaterThan(prepared), reason: 'after the language of this start is known');
    expect(main.indexOf('await initializeDateFormatting();'), inInclusiveRange(0, follows), reason: "intl's date words are loaded first");
    // Flutter's own words, in the app's languages.
    expect(main, contains('localizationsDelegates: LocalizationService.flutterDelegates,'));
    expect(main, contains('supportedLocales: LocalizationService.locales,'));
  });

  testWidgets("Flutter's own words (date picker, buttons) are French in French", (tester) async {
    late BuildContext context;
    await tester.pumpWidget(GetMaterialApp(
      translations: LocalizationService(),
      locale: const Locale('fr'),
      fallbackLocale: LocalizationService.locale,
      localizationsDelegates: LocalizationService.flutterDelegates,
      supportedLocales: LocalizationService.locales,
      home: Builder(builder: (c) {
        context = c;
        return const Scaffold();
      }),
    ));
    await tester.pumpAndSettle();
    final MaterialLocalizations words = MaterialLocalizations.of(context);
    expect(words.cancelButtonLabel, 'Annuler');
    expect(words.datePickerHelpText, isNot('Select date'));
    expect(words.backButtonTooltip, 'Retour');
    // What TalkBack reads for the jobs' tabs.
    expect(words.tabLabel(tabIndex: 1, tabCount: 3), isNot(contains('Tab')));
  });

  test('PDF dates stay English, as before, while the app shows French dates', () {
    LocalizationService.followInIntl(const Locale('fr'));
    expect(DateFormat('dd MMM yyyy').format(day), '14 déc. 2026');
    final List<int> bytes = OrdersHistoryPdf.build(OrdersHistoryPdfData(
      appName: 'Spideli Worker',
      ownerName: 'Jane Worker',
      period: ExportPeriod(DateTime(2026, 9, 1), DateTime(2026, 9, 30)),
      status: JobStatusFilter.completed,
      generatedAt: DateTime(2026, 10, 7, 10),
      rows: OrdersHistoryExport.buildRows([
        OnProviderOrderModel(
          id: 'booking-0001',
          status: ORDER_STATUS_COMPLETED,
          createdAt: Timestamp.fromDate(DateTime(2026, 9, 3, 9, 30)),
          provider: ProviderServiceModel(title: 'Deep cleaning', price: '100', disPrice: '0'),
          quantity: 1,
        ),
      ], currencyFor: (_) => null, fallback: CurrencyModel(code: 'USD', symbol: r'$', decimal: 2, id: 'usd')),
    ));
    final PdfDocument doc = PdfDocument(inputBytes: bytes);
    final String text = PdfTextExtractor(doc).extractText();
    doc.dispose();
    expect(text, contains('01 Sep 2026 - 30 Sep 2026'));
    expect(text, contains('03 Sep 2026'));
    expect(text, isNot(contains('sept.')));
  });

  test('the jobs tabs and an hourly price are French in French', () {
    // The tabs' own words were French already.
    final String list = File('lib/ui/booking_list/booking_list.dart').readAsStringSync();
    final Match? tabs = RegExp(r'_tabLabels = \[([^\]]*)\]').firstMatch(list);
    expect(tabs, isNotNull);
    final List<String> labels = RegExp(r'"([^"]+)"').allMatches(tabs![1]!).map((m) => m[1]!).toList();
    expect(labels, ['Assigned', 'In progress', 'Completed']);
    expect([for (final String l in labels) frFR[l]], ['Attribué', 'En cours', 'Terminé']);

    Get.locale = const Locale('fr');
    expect('@amount/hr'.trParams({'amount': '5000 FCFA'}), '5000 FCFA/h');
    for (final String path in const ['lib/ui/booking_list/booking_list.dart', 'lib/ui/booking_list/booking_details_screen.dart']) {
      expect(File(path).readAsStringSync(), isNot(contains(r'$amount/hr')), reason: path);
    }
  });
}
