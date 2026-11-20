import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:driver/app/rental_service/widget/rental_by_day_info.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/rental_order_details_controller.dart';
import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_de.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/lang/app_hi.dart';
import 'package:driver/lang/app_ja.dart';
import 'package:driver/lang/app_pt.dart';
import 'package:driver/lang/app_ru.dart';
import 'package:driver/lang/app_zh.dart';
import 'package:driver/models/rental_order_model.dart';
import 'package:driver/services/order_history_export_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/rental_by_day.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _Fr extends Translations {
  @override
  Map<String, Map<String, String>> get keys => {'fr_FR': trFR};
}

/// Client point 112 (APP-SPEC-112 §3.2, §4.2): a rental booked by the day on
/// the Driver app. The bill reads only the booking's own copy of its package
/// and its `subTotal` (no Firebase app runs here, so nothing could be read
/// from `rental_packages`); the cards show "By the day", the days, the return
/// date and the customer's note; older bookings read and look as before.
void main() {
  final DateTime start = DateTime(2026, 11, 20, 8);
  Timestamp at(Duration after) => Timestamp.fromDate(start.add(after));

  /// The spec's example: 15,000 per day, 200 km per day, extra km 150, late
  /// minute 20, booked for 3 days, as the website and the Customer app write
  /// it (the package copy holds the totals for the three days).
  Map<String, dynamic> dailyBooking({Map<String, dynamic> extra = const {}}) => {
        'id': 'r-daily',
        'status': 'In Transit',
        'rentalType': 'daily',
        'rentalDays': 3,
        'bookingDateTime': at(Duration.zero),
        'returnDateTime': at(const Duration(hours: 72)),
        'bookingNote': '  Please bring a child seat.  ',
        'subTotal': '45000',
        'discount': '0',
        'adminCommission': '',
        'rentalPackageModel': {
          'id': 'p-day',
          'name': 'Sedan by the day',
          'packageType': 'daily',
          'baseFare': '45000',
          'includedHours': '72',
          'includedDistance': '600',
          'extraKmFare': '150',
          'extraMinuteFare': '20',
          'dayFare': '15000',
          'kmPerDay': '200',
        },
        ...extra,
      };

  /// A booking made before 19 Nov 2026: by the hour, none of the new fields.
  Map<String, dynamic> hourlyBooking({Map<String, dynamic> extra = const {}}) => {
        'id': 'r-hourly',
        'status': 'In Transit',
        'bookingDateTime': at(Duration.zero),
        'subTotal': '5000',
        'discount': '0',
        'adminCommission': '',
        'rentalPackageModel': {
          'id': 'p-4h',
          'name': '4 hours',
          'baseFare': '5000',
          'includedHours': '4',
          'includedDistance': '40',
          'extraKmFare': '100',
          'extraMinuteFare': '10',
        },
        ...extra,
      };

  /// The bill of the order details screen (and of the order-history PDF).
  RentalOrderDetailsController bill(Map<String, dynamic> json) => RentalOrderDetailsController()
    ..order.value = RentalOrderModel.fromJson(json)
    ..computeTotalAmount();

  group("the final bill reads the booking's own package copy and subTotal (spec §3.2)", () {
    test('the spec example: 3 days, 650 km and 73 h come to 53,700 before tax, discount and fees', () {
      final RentalOrderDetailsController c = bill(dailyBooking(extra: {
        'startKitoMetersReading': '1000',
        'endKitoMetersReading': '1650',
        'startTime': at(Duration.zero),
        'endTime': at(const Duration(hours: 73)),
      }));
      // 50 km over the 600 of the three days, 60 minutes over their 72 hours:
      // the per-day values (200 km, 24 h) are never used.
      expect(c.extraKilometerCharge.value, 50 * 150);
      expect(c.extraMinutesCharge.value, 60 * 20);
      expect(c.subTotal.value, 53700);
      expect(c.totalAmount.value, 53700);
    });

    test('the discount, the taxes and the admin commission then apply as before', () {
      final Map<String, dynamic> json = dailyBooking(extra: {
        'startKitoMetersReading': '1000',
        'endKitoMetersReading': '1650',
        'startTime': at(Duration.zero),
        'endTime': at(const Duration(hours: 73)),
        'discount': '700',
        'taxSetting': [
          {'title': 'VAT', 'tax': '10', 'type': 'percentage', 'enable': true},
        ],
        'adminCommission': '10',
        'adminCommissionType': 'Percentage',
      });
      final RentalOrderDetailsController c = bill(json);
      expect(c.subTotal.value, 53700);
      expect(c.discount.value, 700);
      // 10% of 53,700 - 700.
      expect(c.taxAmount.value, closeTo(5300, 1e-9));
      expect(c.totalAmount.value, closeTo(58300, 1e-9));
      expect(c.adminCommission.value, closeTo(5300, 1e-9));
      // The order-history PDF prices it the same way.
      expect(OrderHistoryExportService.rentalTotal(RentalOrderModel.fromJson(json)), closeTo(58300, 1e-9));
    });

    test('an hourly booking is priced exactly as before', () {
      final RentalOrderDetailsController c = bill(hourlyBooking(extra: {
        'startKitoMetersReading': '200',
        'endKitoMetersReading': '250',
        'startTime': at(Duration.zero),
        'endTime': at(const Duration(hours: 4, minutes: 30)),
      }));
      expect(c.extraKilometerCharge.value, 10 * 100);
      expect(c.extraMinutesCharge.value, 30 * 10);
      expect(c.subTotal.value, 6300);
      expect(c.totalAmount.value, 6300);

      // Within the package: nothing extra.
      final RentalOrderDetailsController within = bill(hourlyBooking(extra: {
        'rentalType': 'hourly',
        'startKitoMetersReading': '200',
        'endKitoMetersReading': '230',
        'startTime': at(Duration.zero),
        'endTime': at(const Duration(hours: 3)),
      }));
      expect(within.extraKilometerCharge.value, 0);
      expect(within.extraMinutesCharge.value, 0);
      expect(within.subTotal.value, 5000);
      expect(within.totalAmount.value, 5000);
    });
  });

  group('late return is counted in minutes everywhere (RentalByDay.lateCharge)', () {
    DateTime t(Duration d) => DateTime(2026, 11, 20, 9).add(d);

    test('the spec example: 73 h on a 72 h booking at 20 a minute is 1,200', () {
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: t(const Duration(hours: 73)), includedHours: '72', extraMinuteFare: '20'), 1200);
    });

    test('20 minutes more is billed, not dropped as part of an hour: 73 h 20 is 1,600', () {
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: t(const Duration(hours: 73, minutes: 20)), includedHours: '72', extraMinuteFare: '20'), 80 * 20);
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: t(const Duration(hours: 72, minutes: 30)), includedHours: '72', extraMinuteFare: '20'), 30 * 20,
          reason: 'under an hour late was free when counted in whole hours');
    });

    test('within the hours, or without times or a package: nothing', () {
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: t(const Duration(hours: 72)), includedHours: '72', extraMinuteFare: '20'), 0);
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: t(const Duration(hours: 2)), includedHours: '4', extraMinuteFare: '10'), 0);
      expect(RentalByDay.lateCharge(start: null, end: t(Duration.zero), includedHours: '4', extraMinuteFare: '10'), 0);
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: null, includedHours: '4', extraMinuteFare: '10'), 0);
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: t(const Duration(hours: 9)), includedHours: null, extraMinuteFare: '10'), 0);
      expect(RentalByDay.lateCharge(start: t(Duration.zero), end: t(const Duration(hours: 9)), includedHours: '4', extraMinuteFare: null), 0);
    });

    test('the wallet credit now agrees with the order details for 73 h 20', () {
      final RentalOrderDetailsController c = bill(dailyBooking(extra: {
        'startKitoMetersReading': '1000',
        'endKitoMetersReading': '1650',
        'startTime': at(Duration.zero),
        'endTime': at(const Duration(hours: 73, minutes: 20)),
      }));
      final RentalOrderModel order = RentalOrderModel.fromJson(dailyBooking(extra: {
        'startTime': at(Duration.zero),
        'endTime': at(const Duration(hours: 73, minutes: 20)),
      }));
      final double credit = RentalByDay.lateCharge(
          start: order.startTime?.toDate(),
          end: order.endTime?.toDate(),
          includedHours: order.rentalPackageModel?.includedHours,
          extraMinuteFare: order.rentalPackageModel?.extraMinuteFare);
      expect(credit, c.extraMinutesCharge.value);
      expect(c.subTotal.value, 45000 + 50 * 150 + 80 * 20);
    });
  });

  group('reading old and new bookings', () {
    test('a booking made before 19 Nov 2026 reads as before: hourly, no days, no note', () {
      final RentalOrderModel order = RentalOrderModel.fromJson(hourlyBooking());
      expect(order.rentalType, isNull);
      expect(order.rentalDays, isNull);
      expect(order.returnDateTime, isNull);
      expect(order.bookingNote, isNull);
      expect(order.rentalPackageModel!.packageType, isNull);
      expect(order.rentalPackageModel!.dayFare, isNull);
      expect(order.rentalPackageModel!.kmPerDay, isNull);
      expect(order.rentalPackageModel!.includedHours, '4');
      expect(order.subTotal, '5000');
      expect(order.byDay.isDaily, isFalse);
      expect(order.byDay.isEmpty, isTrue);
    });

    test('a booking by the day reads its days, return date, note and per-day values', () {
      final RentalOrderModel order = RentalOrderModel.fromJson(dailyBooking());
      expect(order.rentalType, 'daily');
      expect(order.rentalDays, 3);
      expect(order.returnDateTime, at(const Duration(hours: 72)));
      expect(order.bookingNote, 'Please bring a child seat.');
      expect(order.rentalPackageModel!.packageType, 'daily');
      expect(order.rentalPackageModel!.dayFare, '15000');
      expect(order.rentalPackageModel!.kmPerDay, '200');
      // The totals for the three days, as booked.
      expect(order.rentalPackageModel!.baseFare, '45000');
      expect(order.rentalPackageModel!.includedHours, '72');
      expect(order.rentalPackageModel!.includedDistance, '600');
      expect(order.subTotal, '45000');
    });

    test('the number of days is read from a number or a text', () {
      for (final dynamic days in [3, 3.0, '3', ' 3 ', '3.0']) {
        expect(RentalOrderModel.fromJson(dailyBooking(extra: {'rentalDays': days})).rentalDays, 3, reason: '$days');
      }
      for (final dynamic days in [null, 0, -2, 2.5, '', 'three', true, const {'n': 3}, double.nan, double.infinity]) {
        expect(RentalOrderModel.fromJson(dailyBooking(extra: {'rentalDays': days})).rentalDays, isNull, reason: '$days');
      }
    });

    test('the return date is read from a Timestamp, or the other shapes a writer may send', () {
      final Timestamp due = at(const Duration(hours: 72));
      for (final dynamic value in [
        due,
        due.toDate(),
        {'_seconds': due.seconds, '_nanoseconds': 0},
        {'seconds': due.seconds},
        due.millisecondsSinceEpoch,
        due.seconds,
        due.toDate().toUtc().toIso8601String(),
      ]) {
        expect(RentalByDay.readTime(value), due, reason: '$value');
      }
      for (final dynamic value in [null, '', 'soon', 0, -5, 1e300, true, const ['x']]) {
        expect(RentalByDay.readTime(value), isNull, reason: '$value');
      }
    });

    test('the note is trimmed; blank or not a text, there is none', () {
      expect(RentalOrderModel.fromJson(dailyBooking()).bookingNote, 'Please bring a child seat.');
      for (final dynamic note in [null, '', '   ', 42, const {'text': 'hi'}]) {
        expect(RentalOrderModel.fromJson(hourlyBooking(extra: {'bookingNote': note})).bookingNote, isNull, reason: '$note');
      }
    });

    test("the package's new values are read from a text or a number", () {
      final RentalOrderModel order = RentalOrderModel.fromJson(dailyBooking(extra: {
        'rentalPackageModel': {
          'name': 'Sedan by the day',
          'packageType': ' Daily ',
          'baseFare': '45000',
          'includedHours': '72',
          'includedDistance': '600',
          'extraKmFare': '150',
          'extraMinuteFare': '20',
          'dayFare': 15000,
          'kmPerDay': 'two hundred',
        },
      }));
      expect(order.rentalPackageModel!.packageType, 'daily');
      expect(order.rentalPackageModel!.dayFare, '15000');
      expect(order.rentalPackageModel!.kmPerDay, isNull);
      expect(order.rentalPackageModel!.baseFare, '45000');
    });

    test('an odd value in a new field hides that value, never the booking', () {
      final RentalOrderModel order = RentalOrderModel.fromJson(dailyBooking(extra: {
        'rentalType': 42,
        'rentalDays': const ['3'],
        'returnDateTime': 'next week',
        'bookingNote': false,
      }));
      expect(order.id, 'r-daily');
      expect(order.subTotal, '45000');
      expect(order.rentalType, isNull);
      expect(order.rentalDays, isNull);
      expect(order.returnDateTime, isNull);
      expect(order.bookingNote, isNull);
      // Its package copy still says "daily".
      expect(order.byDay.isDaily, isTrue);
    });

    test('a save from the Driver app never writes the new fields: the merge keeps them as booked', () {
      final Map<String, dynamic> saved = RentalOrderModel.fromJson(dailyBooking()).toJson();
      for (final String key in ['rentalType', 'rentalDays', 'returnDateTime', 'bookingNote']) {
        expect(saved.containsKey(key), isFalse, reason: key);
      }
      final Map<String, dynamic> package = saved['rentalPackageModel'] as Map<String, dynamic>;
      for (final String key in ['packageType', 'dayFare', 'kmPerDay']) {
        expect(package.containsKey(key), isFalse, reason: key);
      }
      // The package copy's totals and the subTotal go back as they were read.
      expect(package['baseFare'], '45000');
      expect(package['includedHours'], '72');
      expect(package['includedDistance'], '600');
      expect(saved['subTotal'], '45000');
    });
  });

  group('what the rental cards show (RentalByDay)', () {
    test('a booking by the day: By the day, the days, the return date and the note', () {
      final RentalByDay info = RentalOrderModel.fromJson(dailyBooking()).byDay;
      expect(info.isDaily, isTrue);
      expect(info.days, 3);
      expect(info.returnAt, at(const Duration(hours: 72)));
      expect(info.note, 'Please bring a child seat.');
      expect(info.isEmpty, isFalse);
    });

    test('without a return date it is the booking date + days × 24 h; without days, "By the day" alone', () {
      final RentalByDay info = RentalOrderModel.fromJson(dailyBooking(extra: {'returnDateTime': null, 'rentalDays': '2'})).byDay;
      expect(info.days, 2);
      expect(info.returnAt, at(const Duration(hours: 48)));

      final RentalByDay bare = RentalOrderModel.fromJson(dailyBooking(extra: {'returnDateTime': null, 'rentalDays': null, 'bookingNote': null})).byDay;
      expect(bare.isDaily, isTrue);
      expect(bare.days, isNull);
      expect(bare.returnAt, isNull);
      expect(bare.note, isNull);
      expect(bare.isEmpty, isFalse);
    });

    test('an hourly booking shows its note only, and nothing without one', () {
      final RentalByDay withNote = RentalOrderModel.fromJson(hourlyBooking(extra: {'rentalType': 'hourly', 'bookingNote': 'Gate B, 2nd floor'})).byDay;
      expect(withNote.isDaily, isFalse);
      expect(withNote.days, isNull);
      expect(withNote.returnAt, isNull);
      expect(withNote.note, 'Gate B, 2nd floor');
      expect(withNote.isEmpty, isFalse);

      // Days or a return date written on an hourly booking are not shown.
      final RentalByDay stray =
          RentalOrderModel.fromJson(hourlyBooking(extra: {'rentalType': 'hourly', 'rentalDays': 3, 'returnDateTime': at(const Duration(hours: 72))})).byDay;
      expect(stray.days, isNull);
      expect(stray.returnAt, isNull);
      expect(stray.isEmpty, isTrue);

      expect(RentalOrderModel.fromJson(hourlyBooking()).byDay.isEmpty, isTrue);
      expect(const RentalByDay().isEmpty, isTrue);
    });

    test('rentalType decides; a booking without one follows its package copy', () {
      expect(RentalByDay.isDailyType('daily'), isTrue);
      expect(RentalByDay.isDailyType(' DAILY '), isTrue);
      expect(RentalByDay.isDailyType('hourly', 'daily'), isFalse);
      expect(RentalByDay.isDailyType(null, 'daily'), isTrue);
      expect(RentalByDay.isDailyType('', 'daily'), isTrue);
      expect(RentalByDay.isDailyType(null), isFalse);
      expect(RentalByDay.isDailyType(null, 'hourly'), isFalse);
      expect(RentalByDay.isDailyType('weekly'), isFalse);
    });

    test('the incoming offer reads the same from the live document', () {
      final Map<String, dynamic> json = dailyBooking();
      final RentalByDay fromMap = RentalByDay.fromJson(json);
      final RentalByDay fromModel = RentalOrderModel.fromJson(json).byDay;
      expect(fromMap.isDaily, fromModel.isDaily);
      expect(fromMap.days, fromModel.days);
      expect(fromMap.returnAt, fromModel.returnAt);
      expect(fromMap.note, fromModel.note);
      expect(RentalByDay.fromJson(hourlyBooking()).isEmpty, isTrue);
      expect(RentalByDay.fromJson(null).isEmpty, isTrue);
      expect(RentalByDay.fromJson(const {}).isEmpty, isTrue);
    });
  });

  group('RentalByDayInfo on a rental card', () {
    Widget host(Widget child, {Locale locale = const Locale('en', 'US')}) => GetMaterialApp(
          debugShowCheckedModeBanner: false,
          theme: DsTheme.light(),
          translations: _Fr(),
          locale: locale,
          fallbackLocale: const Locale('en', 'US'),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        );
    Finder inInfo(Finder finder) => find.descendant(of: find.byType(RentalByDayInfo), matching: finder);

    testWidgets('an hourly booking without a note adds nothing: the card looks as before', (tester) async {
      await tester.pumpWidget(host(RentalByDayInfo(info: RentalOrderModel.fromJson(hourlyBooking()).byDay)));
      expect(inInfo(find.byType(Text)), findsNothing);
      expect(inInfo(find.byType(DsInfoRow)), findsNothing);
    });

    testWidgets('a booking by the day shows By the day, the days, the return date and the note', (tester) async {
      await tester.pumpWidget(host(RentalByDayInfo(info: RentalOrderModel.fromJson(dailyBooking()).byDay)));
      expect(inInfo(find.text('Rental type')), findsOneWidget);
      expect(inInfo(find.text('By the day')), findsOneWidget);
      expect(inInfo(find.text('Number of days')), findsOneWidget);
      expect(inInfo(find.text('3')), findsOneWidget);
      expect(inInfo(find.text('Return date')), findsOneWidget);
      expect(inInfo(find.text(Constant.timestampToDateTime(at(const Duration(hours: 72))))), findsOneWidget);
      expect(inInfo(find.text('Customer note')), findsOneWidget);
      expect(inInfo(find.text('Please bring a child seat.')), findsOneWidget);
    });

    testWidgets('an hourly booking with a note shows the note alone, as plain text', (tester) async {
      const String note = '<b>Gate B</b> & call me: https://example.com';
      await tester.pumpWidget(host(RentalByDayInfo(info: RentalOrderModel.fromJson(hourlyBooking(extra: {'bookingNote': note})).byDay)));
      expect(inInfo(find.text(note)), findsOneWidget);
      expect(inInfo(find.text('Customer note')), findsOneWidget);
      expect(inInfo(find.text('By the day')), findsNothing);
      expect(inInfo(find.text('Number of days')), findsNothing);
      expect(inInfo(find.text('Return date')), findsNothing);
    });

    testWidgets('the lines are translated', (tester) async {
      await tester.pumpWidget(host(RentalByDayInfo(info: RentalOrderModel.fromJson(dailyBooking()).byDay), locale: const Locale('fr', 'FR')));
      expect(inInfo(find.text('Type de location')), findsOneWidget);
      expect(inInfo(find.text('À la journée')), findsOneWidget);
      expect(inInfo(find.text('Nombre de jours')), findsOneWidget);
      expect(inInfo(find.text('Date de retour')), findsOneWidget);
      expect(inInfo(find.text('Note du client')), findsOneWidget);
    });
  });

  test('the new words are in every language map, translated', () {
    const List<String> keys = ['Rental type', 'By the day', 'Number of days', 'Return date', 'Customer note'];
    const Map<String, Map<String, String>> maps = {'en': enUS, 'ar': lnAr, 'de': deGR, 'fr': trFR, 'hi': hiIN, 'ja': jaJP, 'pt': ptPO, 'ru': ruRU, 'zh': zhCH};
    maps.forEach((lang, map) {
      for (final String key in keys) {
        expect((map[key] ?? '').trim(), isNotEmpty, reason: '$lang: $key');
        if (lang == 'en') {
          expect(map[key], key, reason: key);
        } else {
          expect(map[key], isNot(key), reason: '$key is still English in $lang');
        }
      }
    });
  });
}
