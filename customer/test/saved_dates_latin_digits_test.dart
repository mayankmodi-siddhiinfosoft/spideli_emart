import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/book_parcel_controller.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/models/vendor_subscription_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

/// Dates and times the app saves, sends or reads back are written in Latin
/// digits whatever the app's language (23 Dec 2026). The app sets
/// Intl.defaultLocale to its language; a DateFormat with no locale follows
/// it. intl writes 'ar' with Latin digits today, but a locale with its own
/// digits ('ar_EG': ٢٠٢٦) must never reach saved data: those formats name
/// 'en_US'. Shown dates stay in the app's language.
void main() {
  final RegExp latin = RegExp(r'^[0-9: /-]+$');
  String? before;

  setUpAll(() async => initializeDateFormatting());
  setUp(() => before = Intl.defaultLocale);
  tearDown(() => Intl.defaultLocale = before);

  for (final String locale in ['ar', 'ar_EG']) {
    group('the app\'s date language "$locale"', () {
      test('a store subscription\'s skipped day: "2026-12-23", the same as the saved skippedDates', () {
        Intl.defaultLocale = locale;
        final String day = VendorSubscriptionModel.dayFormat.format(DateTime(2026, 12, 23));
        expect(day, '2026-12-23');
        expect(day, matches(latin));
      });

      test('a store open now by its working hours ("00:00" to "23:59" today) shows open', () {
        Intl.defaultLocale = locale;
        final String today = DateFormat('EEEE', 'en_US').format(DateTime.now());
        final VendorModel store = VendorModel(workingHours: [
          WorkingHours(day: today, timeslot: [Timeslot(from: '00:00', to: '23:59')]),
        ]);
        // Skipped in the last minute of the day, where "now" is past 23:59.
        final DateTime now = DateTime.now();
        if (now.hour == 23 && now.minute == 59) return;
        expect(Constant.statusCheckOpenORClose(vendorModel: store), isTrue);
      });
    });
  }

  group('a scheduled parcel\'s pickup time (picked in the time picker)', () {
    Future<BuildContext> app(WidgetTester tester, Locale locale) async {
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en', 'US'), Locale('fr', 'FR'), Locale('ar', 'AR')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: const Scaffold(body: Text('parcel')),
      ));
      return tester.element(find.text('parcel'));
    }

    for (final (String name, Locale locale) in [
      ('Arabic', const Locale('ar', 'AR')),
      ('French', const Locale('fr', 'FR')),
      ('English', const Locale('en', 'US')),
    ]) {
      testWidgets('$name: 21:05 is booked for 21:05, the time shown as the language writes it', (tester) async {
        final BuildContext context = await app(tester, locale);
        final BookParcelController c = BookParcelController();
        addTearDown(Get.reset);
        c.scheduledDate.value = '23/12/2026';
        c.setScheduledTime(context, const TimeOfDay(hour: 21, minute: 5));
        expect(c.scheduledTime.value, '21:05');
        expect(c.scheduledTimeController.value.text, const TimeOfDay(hour: 21, minute: 5).format(context));
        expect(c.parseScheduledDateTime(c.scheduledDate.value, c.scheduledTime.value), DateTime(2026, 12, 23, 21, 5));
      });
    }

    testWidgets('a morning time stays in the morning: 09:30', (tester) async {
      final BuildContext context = await app(tester, const Locale('ar', 'AR'));
      final BookParcelController c = BookParcelController();
      addTearDown(Get.reset);
      c.setScheduledTime(context, const TimeOfDay(hour: 9, minute: 30));
      expect(c.parseScheduledDateTime('23/12/2026', c.scheduledTime.value), DateTime(2026, 12, 23, 9, 30));
    });
  });
}
