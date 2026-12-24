import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/services/localization_service.dart';
import 'package:spideliprovider/utils/booking_receipt_pdf.dart';
import 'package:spideliprovider/utils/booking_tasks_receipt.dart';
import 'package:spideliprovider/utils/bookings_export.dart';
import 'package:spideliprovider/utils/bookings_history_pdf.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// The Provider never set the date language: in French and Arabic every date
/// on its screens was English (emulator, 22-23 Dec 2026). Its PDFs keep their
/// English dates.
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

  final DateTime day = DateTime(2026, 12, 14, 21, 5);

  testWidgets('dates on screen follow the language chosen, and switch back', (tester) async {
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

    LocalizationService().changeLocale('ar');
    await tester.pumpAndSettle();
    // Arabic month, and Arabic digits once Flutter's own Arabic words loaded.
    expect(find.textContaining('ديسمبر'), findsOneWidget);

    LocalizationService().changeLocale('en');
    await tester.pumpAndSettle();
    expect(find.text('14 Dec 2026'), findsOneWidget);
  });

  testWidgets('times and days kept as data keep Western digits in Arabic', (tester) async {
    // As in the app: Flutter's own Arabic words load intl's Arabic dates, which
    // write ٢١:٠٥ for 21:05.
    await tester.pumpWidget(GetMaterialApp(
      translations: LocalizationService(),
      locale: const Locale('ar'),
      fallbackLocale: LocalizationService.locale,
      localizationsDelegates: LocalizationService.flutterDelegates,
      supportedLocales: LocalizationService.locales,
      home: const Scaffold(),
    ));
    await tester.pumpAndSettle();
    LocalizationService.followInIntl(const Locale('ar'));
    expect(DateFormat('HH:mm').format(day), '٢١:٠٥', reason: 'dates on screen in Arabic');

    // A coupon's expiry is read back with DateTime.parse.
    expect(dateFormatYYYYMMDD(day.toString()), '2026-12-14');
    expect(DateTime.parse(dateFormatYYYYMMDD(day.toString())!), DateTime(2026, 12, 14));
    // The export's file name.
    expect(bookingsExportFileName(ExportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 15)), 'All'), 'orders_all_2026-12-01_2026-12-15.pdf');
    // A service's hours are saved as "HH:mm"; the coupon form's field and the
    // payout e-mail's {date} are written the same way.
    final String form = File('lib/ui/add_service/add_or_update_service.dart').readAsStringSync();
    expect(RegExp(r"DateFormat\('HH:mm'\)").hasMatch(form), isFalse);
    expect(RegExp(r"DateFormat\('HH:mm', 'en_US'\)").allMatches(form).length, 6);
    expect(File('lib/controller/add_or_update_coupon_controller.dart').readAsStringSync(), contains('DateFormat("yyyy-MM-dd", \'en_US\')'));
    expect(File('lib/services/firebase_helper.dart').readAsStringSync(), contains("DateFormat('dd-MM-yyyy', 'en_US')"));
  });

  test('the app starts with dates in its language', () {
    final String main = File('lib/main.dart').readAsStringSync();
    final int prepared = main.indexOf('await AppLanguage.prepare();');
    final int follows = main.indexOf('LocalizationService.followInIntl(AppLanguage.startLocale);');
    expect(prepared, greaterThan(0));
    expect(follows, greaterThan(prepared), reason: 'after the language of this start is known');
    expect(main.indexOf('await initializeDateFormatting();'), inInclusiveRange(0, follows), reason: "intl's date words are loaded first");
  });

  group('PDFs keep their English dates while the app shows French ones', () {
    String textOf(List<int> bytes) {
      final PdfDocument read = PdfDocument(inputBytes: bytes);
      final String text = PdfTextExtractor(read).extractText();
      read.dispose();
      return text.replaceAll(RegExp(r'\s+'), ' ');
    }

    setUp(() {
      Get.locale = const Locale('fr');
      LocalizationService.followInIntl(const Locale('fr'));
      expect(DateFormat('dd MMM yyyy').format(day), '14 déc. 2026');
    });

    test('the booking receipt, its tasks too', () {
      final OnProviderOrderModel booking = OnProviderOrderModel.fromJson({
        'id': 'odqa_dates',
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 14, 10, 30)),
        'scheduleDateTime': Timestamp.fromDate(DateTime(2026, 12, 15, 9)),
        'status': ORDER_STATUS_ONGOING,
        'quantity': 1,
        'discountType': '',
        'discountLabel': '0',
        'taxSetting': [],
        'payment_method': 'cod',
        'paymentStatus': false,
        'author': {'id': 'customer-1', 'firstName': 'Awa', 'lastName': 'Ngono'},
        'provider': {'title': 'Home painting', 'price': '10000', 'disPrice': '', 'priceUnit': 'Fixed', 'author': 'p1'},
        'hasTasks': true,
        'tasksCount': 1,
        'tasksDone': 0,
        'tasksTotal': 4000,
        'tasksPaid': 0,
        'taskPayment': 'per_task',
      });
      final BookingTasksReceipt tasks = BookingTasksReceipt(
        tasks: [BookingTask(id: 't1', title: 'Paint the hallway', price: 4000, date: Timestamp.fromDate(DateTime(2026, 12, 18)))],
        workerNames: const {},
      );
      final String text = textOf(BookingReceiptPdf.build(booking, null, const [], tasks: tasks));
      expect(text, contains('Reçu'), reason: 'the words are French');
      expect(text, contains('Dec 14, 2026'));
      expect(text, contains('Dec 18, 2026'), reason: "the task's day");
      expect(text, isNot(contains('déc.')));
      expect(DateFormat('dd MMM yyyy').format(day), '14 déc. 2026', reason: 'the screens keep French dates');
    });

    test('the booking history', () {
      final ExportRange range = ExportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 15));
      final List<BookingExportRow> rows = buildBookingExportRows([
        OnProviderOrderModel.fromJson({
          'id': 'booking-0001',
          'createdAt': Timestamp.fromDate(DateTime(2026, 12, 2, 10)),
          'status': ORDER_STATUS_COMPLETED,
          'quantity': 1,
          'discountType': '',
          'discountLabel': '0',
          'taxSetting': [],
          'provider': {'title': 'Plumbing', 'price': '10000', 'disPrice': '', 'priceUnit': 'Fixed', 'author': 'p1'},
        }),
      ], range, currencyFor: (_) => CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true));
      final String text = textOf(BookingsHistoryPdf.build(range: range, rows: rows, generatedAt: DateTime(2026, 12, 16, 9, 30)));
      expect(text, contains('Historique des réservations'));
      expect(text, contains('01 Dec 2026 - 15 Dec 2026'));
      expect(text, contains('16 Dec 2026, 09:30'));
      expect(text, contains('02 Dec 2026'));
      expect(text, isNot(contains('déc.')));
    });
  });
}
