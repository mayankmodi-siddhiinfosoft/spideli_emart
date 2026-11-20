import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/controllers/rental_home_controller.dart';
import 'package:customer/controllers/rental_order_details_controller.dart';
import 'package:customer/models/rental_order_model.dart';
import 'package:customer/models/rental_package_model.dart';
import 'package:customer/models/vendor_model.dart' show G;
import 'package:customer/utils/rental_days.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Car rental by the day and the booking note (client point 112,
/// APP-SPEC-112): the package scaled to the days, the return date, the note,
/// the booking's fields, and older packages and bookings read as before.
void main() {
  final Timestamp created = Timestamp.fromDate(DateTime.utc(2026, 11, 19));
  final DateTime pickup = DateTime.utc(2026, 11, 20, 9, 30);

  // The spec's example (§3.2): by the day, 15 000 a day, 200 km a day, extra
  // km 150, late return 20 a minute, 1 to 30 days.
  Map<String, dynamic> dailyJson({Object? minDays = '1', Object? maxDays = '30'}) => {
        'id': 'p-day',
        'vehicleTypeId': 'v1',
        'description': 'A car for the day',
        'ordering': '1',
        'published': true,
        'extraKmFare': '150',
        'includedHours': '24',
        'extraMinuteFare': '20',
        'baseFare': '15000',
        'createdAt': created,
        'name': 'Day car',
        'includedDistance': '200',
        'packageType': 'daily',
        'minDays': ?minDays,
        'maxDays': ?maxDays,
      };

  // A package made before 19 Nov 2026: no packageType, by the hour.
  Map<String, dynamic> hourlyJson() => {
        'id': 'p-4h',
        'vehicleTypeId': 'v1',
        'description': '4 hours, 40 km',
        'ordering': '2',
        'published': true,
        'extraKmFare': '100',
        'includedHours': '4',
        'extraMinuteFare': '10',
        'baseFare': '8000',
        'createdAt': created,
        'name': '4 hours',
        'includedDistance': '40',
      };

  RentalPackageModel daily({Object? minDays = '1', Object? maxDays = '30'}) => RentalPackageModel.fromJson(dailyJson(minDays: minDays, maxDays: maxDays));
  RentalPackageModel hourly() => RentalPackageModel.fromJson(hourlyJson());

  RentalOrderModel newBooking() => RentalOrderModel(id: 'o1', status: 'Order Placed', bookingDateTime: Timestamp.fromDate(pickup));

  // The package by the hour as the app copied it into a booking before client
  // point 112 (HEAD e86aee2a, RentalPackageModel.toJson): these twelve keys.
  final Map<String, dynamic> hourlyCopiedBefore = {
    'id': 'p-4h',
    'vehicleTypeId': 'v1',
    'description': '4 hours, 40 km',
    'ordering': '2',
    'published': true,
    'extraKmFare': '100',
    'includedHours': '4',
    'extraMinuteFare': '10',
    'baseFare': '8000',
    'createdAt': created,
    'name': '4 hours',
    'includedDistance': '40',
  };

  // [newBooking] with the package by the hour, as the app wrote it before
  // client point 112: written out by hand from HEAD e86aee2a's
  // RentalOrderModel.toJson (every key it always writes; the ones it writes
  // only when set are null here), not from today's toJson, so a key dropped,
  // renamed or changed by the new code fails the tests below.
  final Map<String, dynamic> writtenBefore = {
    'status': 'Order Placed',
    'couponId': null,
    'bookingDateTime': Timestamp.fromDate(pickup),
    'paymentStatus': null,
    'discount': null,
    'authorID': null,
    'createdAt': null,
    'adminCommissionType': null,
    'sourceLocationName': null,
    'id': 'o1',
    'adminCommission': null,
    'couponCode': null,
    'sectionId': null,
    'tip_amount': null,
    'vehicleId': null,
    'paymentMethod': null,
    'driverId': null,
    'rentalPackageModel': hourlyCopiedBefore,
    'otpCode': null,
    // completeOrder: the package's baseFare.
    'subTotal': '8000',
    'startTime': null,
    'endTime': null,
    'startKitoMetersReading': null,
    'endKitoMetersReading': null,
    'zoneId': null,
    'platformFee': null,
  };

  group('the package scaled to the days (spec 3.2)', () {
    test('15 000 and 200 km a day for 3 days: 45 000, 72 h, 600 km', () {
      final RentalPackageModel package = daily();
      final RentalPackageModel scaled = RentalDays.scaledPackage(package, 3);
      expect(scaled.baseFare, '45000');
      expect(scaled.includedHours, '72');
      expect(scaled.includedDistance, '600');
      expect(scaled.dayFare, '15000');
      expect(scaled.kmPerDay, '200');
      expect(scaled.packageType, 'daily');
      expect(scaled.extraKmFare, '150');
      expect(scaled.extraMinuteFare, '20');
      // The package itself stays per day.
      expect(package.baseFare, '15000');
      expect(package.includedHours, '24');
      expect(package.includedDistance, '200');
      expect(package.dayFare, isNull);
    });

    test('amounts keep their decimals and lose a trailing .0', () {
      expect(RentalDays.times('99.99', 3), '299.97');
      expect(RentalDays.times('15000.0', 3), '45000');
      expect(RentalDays.times(' 200.5 ', 3), '601.5');
      expect(RentalDays.times('0.1', 3), '0.3');
      expect(RentalDays.times(null, 3), '0');
      expect(RentalDays.times('abc', 3), '0');
      expect(RentalDays.readable('15000.0'), '15000');
      expect(RentalDays.readable(''), isNull);
      expect(RentalDays.readable('abc'), isNull);
    });

    test('the price before coupon, tax and fees', () {
      expect(RentalDays.priceOf(daily(), 3), 45000);
      expect(RentalDays.priceOf(daily(), 40), 450000);
      expect(RentalDays.priceOf(hourly(), 3), 8000);
      expect(RentalDays.priceOf(null, 3), 0);
    });
  });

  group('the days', () {
    test('kept within minDays..maxDays', () {
      final RentalPackageModel package = daily(minDays: '2', maxDays: '5');
      expect(RentalDays.minDays(package), 2);
      expect(RentalDays.maxDays(package), 5);
      expect(RentalDays.clampDays(package, 1), 2);
      expect(RentalDays.clampDays(package, 3), 3);
      expect(RentalDays.clampDays(package, 9), 5);
      expect(RentalDays.scaledPackage(package, 9).baseFare, '75000');
      expect(RentalDays.scaledPackage(package, 9).includedHours, '120');
    });

    test('missing or unreadable limits are 1 and 1; maxDays is at most 365 and never below minDays', () {
      int min(Object? minDays) => RentalDays.minDays(daily(minDays: minDays));
      int max(Object? minDays, Object? maxDays) => RentalDays.maxDays(daily(minDays: minDays, maxDays: maxDays));
      expect(min(null), 1);
      expect(min(''), 1);
      expect(min('abc'), 1);
      expect(min('0'), 1);
      expect(min('-3'), 1);
      expect(min('2.5'), 1);
      expect(min(' 3 '), 3);
      expect(min('3.0'), 3);
      expect(min(3), 3);
      expect(min('400'), 365);
      expect(max(null, null), 1);
      expect(max('1', 'x'), 1);
      expect(max('1', '0'), 1);
      expect(max('1', '1000'), 365);
      expect(max('4', '2'), 4);
      expect(max('4', null), 4);
      expect(max(null, 30), 30);
      expect(RentalDays.clampDays(daily(minDays: null, maxDays: null), 3), 1);
    });

    test('the stepper on the rental home stays within the package limits', () {
      final RentalHomeController controller = RentalHomeController();
      controller.selectPackage(daily(minDays: '2', maxDays: '3'));
      expect(controller.rentalDays.value, 2);
      controller.changeDays(1);
      expect(controller.rentalDays.value, 3);
      controller.changeDays(1);
      expect(controller.rentalDays.value, 3);
      expect(controller.packagePrice, 45000);
      controller.changeDays(-1);
      controller.changeDays(-1);
      expect(controller.rentalDays.value, 2);
      // A package by the hour costs its price, whatever the days.
      controller.selectPackage(hourly());
      expect(controller.packagePrice, 8000);
      controller.changeDays(1);
      expect(controller.rentalDays.value, 2);
    });
  });

  test('the return date is the pickup + the days x 24 h', () {
    expect(RentalDays.returnDate(pickup, 1), DateTime.utc(2026, 11, 21, 9, 30));
    expect(RentalDays.returnDate(pickup, 3), DateTime.utc(2026, 11, 23, 9, 30));
    expect(RentalDays.returnDate(pickup, 30), DateTime.utc(2026, 12, 20, 9, 30));
  });

  group('the note', () {
    test('trimmed; empty is no note', () {
      expect(RentalDays.cleanNote('  Child seat please  '), 'Child seat please');
      expect(RentalDays.cleanNote(' Two\nlines '), 'Two\nlines');
      expect(RentalDays.cleanNote('   '), isNull);
      expect(RentalDays.cleanNote(''), isNull);
      expect(RentalDays.cleanNote(null), isNull);
    });

    test('500 UTF-16 code units at most, as the Firestore rule counts', () {
      expect(RentalDays.noteMaxLength, 500);
      expect(RentalDays.cleanNote('a' * 500), 'a' * 500);
      expect(RentalDays.cleanNote('a' * 501), 'a' * 500);
      expect(RentalDays.cleanNote('  ${'b' * 600}  ')!.length, 500);
      // An emoji across the limit is left out whole, never cut in half.
      expect(RentalDays.cleanNote('${'a' * 499}😀 more'), 'a' * 499);
      expect(RentalDays.cleanNote('${'a' * 498}😀 more'), '${'a' * 498}😀');
    });

    test('emoji count 2 or more; a flag, a family or an accent is never split', () {
      // 250 emoji are 500 code units: the whole note; the 251st does not fit.
      expect('😀'.length, 2);
      expect(RentalDays.cleanNote('😀' * 250), '😀' * 250);
      expect(RentalDays.cleanNote('😀' * 251), '😀' * 250);
      expect(RentalDays.cleanNote('😀' * 251)!.length, 500);
      // A flag is two symbols of 2 units: cutting after the first left half a
      // flag (another letter). Left out whole.
      const String flag = '🇨🇲';
      expect(flag.length, 4);
      expect(RentalDays.cleanNote('${'a' * 497}$flag'), 'a' * 497);
      expect(RentalDays.cleanNote('${'a' * 496}$flag'), '${'a' * 496}$flag');
      // A family is 8 units joined by zero-width joiners.
      const String family = '👨‍👩‍👧';
      expect(family.length, 8);
      expect(RentalDays.cleanNote('${'a' * 495}$family'), 'a' * 495);
      expect(RentalDays.cleanNote('${'a' * 492}$family'), '${'a' * 492}$family');
      // An emoji with a skin tone is 4 units.
      expect(RentalDays.cleanNote('${'a' * 498}👍🏽'), 'a' * 498);
      // Accented letters: "é" typed as one letter is 1 unit and kept; "e" +
      // a combining accent is 2 units and kept or left out together.
      expect(RentalDays.cleanNote('é' * 500), 'é' * 500);
      expect(RentalDays.cleanNote('é' * 501), 'é' * 500);
      expect(RentalDays.cleanNote('${'a' * 499}e\u0301'), 'a' * 499);
      expect(RentalDays.cleanNote('${'a' * 498}e\u0301'), '${'a' * 498}e\u0301');
      expect(RentalDays.cleanNote('Siège bébé, café crème ☕ merci'), 'Siège bébé, café crème ☕ merci');
    });

    test('the field allows exactly what is saved: no note is cut on save', () {
      const NoteLengthFormatter field = NoteLengthFormatter();
      TextEditingValue at(String text, [int? cursor]) => TextEditingValue(text: text, selection: TextSelection.collapsed(offset: cursor ?? text.length));
      TextEditingValue type(String old, String typed, {int? at}) {
        final int cursor = at ?? old.length;
        final String text = old.substring(0, cursor) + typed + old.substring(cursor);
        return field.formatEditUpdate(TextEditingValue(text: old, selection: TextSelection.collapsed(offset: cursor)), TextEditingValue(text: text, selection: TextSelection.collapsed(offset: cursor + typed.length)));
      }

      expect(field.maxLength, RentalDays.noteMaxLength);
      // Within the limit: as typed.
      expect(type('a' * 498, '😀').text, '${'a' * 498}😀');
      expect(type('', 'Siège bébé').text, 'Siège bébé');
      // A letter or an emoji with no room left is not added.
      expect(type('a' * 500, 'b'), at('a' * 500));
      expect(type('a' * 499, '😀'), at('a' * 499));
      expect(type('a' * 497, '🇨🇲'), at('a' * 497));
      // "e" + a combining accent typed at once is one character of 2 units: no
      // room for it. Typed one after the other, the accent has no room left.
      expect(type('a' * 499, 'e\u0301'), at('a' * 499));
      expect(type('${'a' * 499}e', '\u0301'), at('${'a' * 499}e'));
      // A paste is cut to the room left, between two characters.
      expect(type('', '😀' * 300), at('😀' * 250));
      expect(type('a' * 499, '😀😀'), at('a' * 499));
      expect(type('a' * 497, 'é😀b'), at('${'a' * 497}é😀'));
      // In the middle: the paste is cut, the end of the note stays.
      final TextEditingValue middle = type('${'x' * 10}${'y' * 10}', 'é' * 600, at: 10);
      expect(middle.text, '${'x' * 10}${'é' * 480}${'y' * 10}');
      expect(middle.selection, const TextSelection.collapsed(offset: 490));
      // A note already too long (set another way) is cut on the next edit.
      final TextEditingValue long = field.formatEditUpdate(at('a' * 600), at('a' * 601));
      expect(long.text, 'a' * 500);
      expect(long.selection, const TextSelection.collapsed(offset: 500));

      // Whatever the field holds is saved whole (only trimmed).
      for (final String paste in ['😀' * 300, '🇨🇲' * 130, '👨‍👩‍👧' * 70, 'é' * 600, 'e\u0301' * 300, '${'a' * 499}👍🏽', 'Siège bébé ☕ ' * 60]) {
        final String held = type('', paste).text;
        expect(held.length, lessThanOrEqualTo(RentalDays.noteMaxLength), reason: paste);
        expect(RentalDays.cleanNote(held), held.trim(), reason: paste);
      }
    });
  });

  group('the booking (spec 3.2)', () {
    test('by the hour: written exactly as before, plus rentalType "hourly"', () {
      final RentalOrderModel booking = newBooking();
      RentalDays.applyBooking(booking, hourly(), days: 3);
      expect(booking.toJson(), {...writtenBefore, 'rentalType': 'hourly'});
      expect(booking.rentalDays, isNull);
      expect(booking.returnDateTime, isNull);
    });

    test('by the hour with a note: rentalType and bookingNote are the only new keys', () {
      final RentalOrderModel booking = newBooking();
      RentalDays.applyBooking(booking, hourly());
      booking.bookingNote = RentalDays.cleanNote('  Call me at the gate  ');
      expect(booking.toJson(), {...writtenBefore, 'rentalType': 'hourly', 'bookingNote': 'Call me at the gate'});
      // No note: no key.
      booking.bookingNote = RentalDays.cleanNote('   ');
      expect(booking.toJson(), {...writtenBefore, 'rentalType': 'hourly'});
    });

    test('by the hour, filled as the booking screens fill it: the document is the old one plus rentalType', () {
      // RentalHomeController.completeOrder then RentalConformationController
      // .placeOrder, field by field, on the model (placeOrder itself shows the
      // loader, sends the e-mail and opens the dashboard, which need the whole
      // app); each line is the same assignment in HEAD and now, except the
      // two marked as client point 112.
      final RentalOrderModel booking = RentalOrderModel()
        ..regionId = 'cm'
        ..id = 'o1'
        ..authorID = 'u1'
        ..vehicleId = 'v1'
        ..sectionId = 's1'
        ..sourceLocationName = 'Akwa, Douala'
        ..bookingDateTime = Timestamp.fromDate(pickup)
        ..paymentMethod = 'cod'
        ..paymentStatus = false
        ..status = 'Order Placed';
      // Client point 112: was `subTotal = baseFare; rentalPackageModel = package`.
      RentalDays.applyBooking(booking, hourly());
      booking
        ..taxSetting = []
        ..createdAt = created
        ..sourceLocation = DestinationLocation(latitude: 4.05, longitude: 9.7)
        ..adminCommission = '10'
        ..adminCommissionType = 'Percent'
        ..sourcePoint = G(geopoint: const GeoPoint(4.05, 9.7), geohash: 's0abcdefg')
        ..zoneId = 'z1'
        // placeOrder, no coupon:
        ..discount = '0.0'
        ..couponCode = null
        ..couponId = null
        // a booking by the hour: subTotal.value.toString(), as before.
        ..subTotal = 8000.0.toString()
        ..otpCode = '4321'
        ..platformFee = '0.0'
        ..platformTax = []
        ..taxSetting = [];
      // Client point 112: the note field, left empty.
      booking.bookingNote = RentalDays.cleanNote('');

      // HEAD e86aee2a's RentalOrderModel.toJson for this booking, by hand.
      final Map<String, dynamic> before = {
        'status': 'Order Placed',
        'couponId': null,
        'bookingDateTime': Timestamp.fromDate(pickup),
        'paymentStatus': false,
        'discount': '0.0',
        'authorID': 'u1',
        'createdAt': created,
        'adminCommissionType': 'Percent',
        'sourceLocationName': 'Akwa, Douala',
        'taxSetting': [],
        'id': 'o1',
        'adminCommission': '10',
        'couponCode': null,
        'sectionId': 's1',
        'tip_amount': null,
        'vehicleId': 'v1',
        'paymentMethod': 'cod',
        'driverId': null,
        'rentalPackageModel': hourlyCopiedBefore,
        'otpCode': '4321',
        'sourceLocation': {'longitude': 9.7, 'latitude': 4.05},
        'subTotal': '8000.0',
        'startTime': null,
        'endTime': null,
        'startKitoMetersReading': null,
        'endKitoMetersReading': null,
        'zoneId': 'z1',
        'sourcePoint': {'geohash': 's0abcdefg', 'geopoint': const GeoPoint(4.05, 9.7)},
        'platformFee': '0.0',
        'platformTax': [],
        'regionId': 'cm',
      };
      expect(booking.toJson(), {...before, 'rentalType': 'hourly'});
      booking.bookingNote = RentalDays.cleanNote(' Child seat 😀 ');
      expect(booking.toJson(), {...before, 'rentalType': 'hourly', 'bookingNote': 'Child seat 😀'});
    });

    test('a package by the hour that says so is still copied as before', () {
      final RentalPackageModel package = RentalPackageModel.fromJson({...hourlyJson(), 'packageType': 'hourly', 'minDays': '1', 'maxDays': '1'});
      expect(package.isDaily, isFalse);
      final RentalOrderModel booking = newBooking();
      RentalDays.applyBooking(booking, package, days: 3);
      expect(booking.toJson()['rentalPackageModel'], hourlyCopiedBefore);
      expect(booking.toJson()['rentalType'], 'hourly');
    });

    test('by the day: rentalType, rentalDays, returnDateTime, the scaled package and subTotal', () {
      final RentalPackageModel package = daily();
      final RentalOrderModel booking = newBooking();
      RentalDays.applyBooking(booking, package, days: 3);
      booking.bookingNote = RentalDays.cleanNote(' Child seat ');
      final Map<String, dynamic> json = booking.toJson();
      expect(json.keys.toSet().difference(writtenBefore.keys.toSet()), {'rentalType', 'rentalDays', 'returnDateTime', 'bookingNote'});
      expect(writtenBefore.keys.toSet().difference(json.keys.toSet()), isEmpty);
      expect(json['rentalType'], 'daily');
      expect(json['rentalDays'], isA<int>());
      expect(json['rentalDays'], 3);
      expect(json['returnDateTime'], isA<Timestamp>());
      expect(json['returnDateTime'], Timestamp.fromDate(DateTime.utc(2026, 11, 23, 9, 30)));
      expect((json['returnDateTime'] as Timestamp).seconds - booking.bookingDateTime!.seconds, 3 * 24 * 3600);
      expect(json['subTotal'], '45000');
      expect(json['bookingNote'], 'Child seat');
      expect(json['rentalPackageModel'], {
        'id': 'p-day',
        'vehicleTypeId': 'v1',
        'description': 'A car for the day',
        'ordering': '1',
        'published': true,
        'extraKmFare': '150',
        'includedHours': '72',
        'extraMinuteFare': '20',
        'baseFare': '45000',
        'createdAt': created,
        'name': 'Day car',
        'includedDistance': '600',
        'packageType': 'daily',
        'minDays': '1',
        'maxDays': '30',
        'dayFare': '15000',
        'kmPerDay': '200',
      });
      // The selected package is left per day for the next booking.
      expect(package.baseFare, '15000');
    });

    test('by the day: the days are kept within the package limits', () {
      final RentalOrderModel booking = newBooking();
      RentalDays.applyBooking(booking, daily(minDays: '2', maxDays: '4'), days: 10);
      expect(booking.rentalDays, 4);
      expect(booking.subTotal, '60000');
      expect(booking.rentalPackageModel!.includedHours, '96');
      expect(booking.rentalPackageModel!.includedDistance, '800');
      expect(booking.returnDateTime, Timestamp.fromDate(DateTime.utc(2026, 11, 24, 9, 30)));
    });
  });

  group('the final bill reads the booking\'s own package (spec 3.2)', () {
    RentalOrderDetailsController billed(RentalOrderModel booking, {required Duration used, required String startKm, required String endKm}) {
      // As stored and read back, with the driver's trip on it.
      final RentalOrderModel stored = RentalOrderModel.fromJson(booking.toJson())
        ..startTime = Timestamp.fromDate(pickup)
        ..endTime = Timestamp.fromDate(pickup.add(used))
        ..startKitoMetersReading = startKm
        ..endKitoMetersReading = endKm;
      final RentalOrderDetailsController controller = RentalOrderDetailsController();
      controller.order.value = stored;
      controller.calculateTotalAmount();
      return controller;
    }

    test('3 days, 650 km and 73 h: 45 000 + 50 x 150 + 60 x 20 = 53 700', () {
      final RentalOrderModel booking = newBooking();
      RentalDays.applyBooking(booking, daily(), days: 3);
      final RentalOrderDetailsController bill = billed(booking, used: const Duration(hours: 73), startKm: '1000', endKm: '1650');
      expect(bill.extraKilometerCharge.value, 7500);
      expect(bill.extraMinutesCharge.value, 1200);
      expect(bill.subTotal.value, 53700);
      // No tax, discount or fee on this booking.
      expect(bill.totalAmount.value, 53700);
    });

    test('by the hour: billed as before (8 000 + 50 x 100 + 60 x 10)', () {
      final RentalOrderModel booking = newBooking();
      RentalDays.applyBooking(booking, hourly());
      final RentalOrderDetailsController bill = billed(booking, used: const Duration(hours: 5), startKm: '100', endKm: '190');
      expect(bill.extraKilometerCharge.value, 5000);
      expect(bill.extraMinutesCharge.value, 600);
      expect(bill.subTotal.value, 13600);
    });
  });

  group('older and website records', () {
    test('a package without packageType is by the hour and is copied as before', () {
      final RentalPackageModel package = hourly();
      expect(package.isDaily, isFalse);
      expect(package.packageType, isNull);
      expect(package.toJson(), hourlyJson());
      expect(RentalPackageModel.fromJson({...hourlyJson(), 'packageType': 'weekly'}).isDaily, isFalse);
      expect(RentalPackageModel.fromJson({...dailyJson(), 'packageType': ' Daily '}).isDaily, isTrue);
    });

    test('a package whose amounts are saved as numbers is read', () {
      final RentalPackageModel package = RentalPackageModel.fromJson({...dailyJson(), 'baseFare': 15000, 'includedDistance': 200, 'minDays': 1, 'maxDays': 30});
      expect(package.baseFare, '15000');
      expect(RentalDays.maxDays(package), 30);
      expect(RentalDays.scaledPackage(package, 3).baseFare, '45000');
      expect(RentalDays.scaledPackage(package, 3).includedDistance, '600');
    });

    test('a booking without rentalType is by the hour, with no days, return date or note', () {
      final RentalOrderModel booking = RentalOrderModel.fromJson({
        'id': 'old',
        'status': 'Order Completed',
        'subTotal': '8000',
        'bookingDateTime': Timestamp.fromDate(pickup),
        'rentalPackageModel': hourlyJson(),
      });
      expect(booking.isDaily, isFalse);
      expect(booking.rentalType, isNull);
      expect(booking.rentalDays, isNull);
      expect(booking.returnDateTime, isNull);
      expect(booking.note, isNull);
      expect(RentalDays.returnDateOf(booking), isNull);
      final Map<String, dynamic> json = booking.toJson();
      for (final String key in ['rentalType', 'rentalDays', 'returnDateTime', 'bookingNote']) {
        expect(json.containsKey(key), isFalse, reason: key);
      }
      expect(json['rentalPackageModel'], hourlyJson());
    });

    test('a booking by the day from the website is read, numbers and strings alike', () {
      final RentalOrderModel booking = RentalOrderModel.fromJson({
        'id': 'web',
        'status': 'Order Placed',
        'subTotal': 45000,
        'rentalType': 'daily',
        'rentalDays': '3',
        'bookingDateTime': Timestamp.fromDate(pickup),
        'returnDateTime': Timestamp.fromDate(DateTime.utc(2026, 11, 23, 9, 30)),
        'bookingNote': '  Child seat  ',
        'rentalPackageModel': {...dailyJson(), 'baseFare': '45000', 'includedHours': '72', 'includedDistance': '600', 'dayFare': '15000', 'kmPerDay': '200'},
      });
      expect(booking.isDaily, isTrue);
      expect(booking.rentalDays, 3);
      expect(booking.subTotal, '45000');
      expect(booking.note, 'Child seat');
      expect(booking.rentalPackageModel!.isDaily, isTrue);
      expect(booking.rentalPackageModel!.dayFare, '15000');
      expect(RentalDays.returnDateOf(booking)!.toUtc(), DateTime.utc(2026, 11, 23, 9, 30));
    });

    test('a booking by the day without its return date gets it from the pickup and the days', () {
      final RentalOrderModel booking = RentalOrderModel.fromJson({'id': 'x', 'rentalType': 'daily', 'rentalDays': 2, 'bookingDateTime': Timestamp.fromDate(pickup)});
      expect(RentalDays.returnDateOf(booking)!.toUtc(), DateTime.utc(2026, 11, 22, 9, 30));
    });

    test('a return date saved another way is read; an unreadable one is none', () {
      Timestamp? read(Object? value) => RentalOrderModel.fromJson({'id': 'x', 'returnDateTime': value}).returnDateTime;
      final Timestamp due = Timestamp.fromDate(DateTime.utc(2026, 11, 23, 9, 30));
      expect(read('2026-11-23T09:30:00Z'), due);
      expect(read({'_seconds': due.seconds, '_nanoseconds': 0}), due);
      expect(read({'seconds': due.seconds}), due);
      expect(read(due.millisecondsSinceEpoch), due);
      expect(read('soon'), isNull);
      expect(read(true), isNull);
      expect(read(null), isNull);
    });

    test('unreadable new fields never hide a booking', () {
      final RentalOrderModel booking = RentalOrderModel.fromJson({'id': 'x', 'rentalType': 7, 'rentalDays': 'many', 'returnDateTime': 'soon', 'bookingNote': 12});
      expect(booking.isDaily, isFalse);
      expect(booking.rentalDays, isNull);
      expect(booking.returnDateTime, isNull);
      expect(booking.note, '12');
    });
  });
}
