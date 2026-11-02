import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/utils/service_hours.dart';
import 'package:flutter_test/flutter_test.dart';

/// Whether an On Demand service is open: on its days, between its hours -
/// what the service lists and the details screen show.
void main() {
  DateTime monday(int hour, [int minute = 0, int second = 0]) => DateTime(2026, 10, 26, hour, minute, second);

  ProviderServiceModel service({List<dynamic> days = const ['Monday', 'Wednesday'], String? startTime = '09:00', String? endTime = '18:00'}) =>
      ProviderServiceModel(days: days, startTime: startTime, endTime: endTime);

  test('the day the tests use is a Monday', () {
    expect(monday(0).weekday, DateTime.monday);
  });

  group('open', () {
    test('on one of its days, between its hours', () {
      expect(ServiceHours.isOpenAt(service(), monday(10, 30)), isTrue);
    });

    test('from its opening minute', () {
      expect(ServiceHours.isOpenAt(service(), monday(9)), isTrue);
      expect(ServiceHours.isOpenAt(service(), monday(8, 59, 59)), isFalse);
    });

    test('through its closing minute, as on the website', () {
      expect(ServiceHours.isOpenAt(service(), monday(18)), isTrue);
      expect(ServiceHours.isOpenAt(service(), monday(18, 0, 59)), isTrue);
      expect(ServiceHours.isOpenAt(service(), monday(18, 1)), isFalse);
      expect(ServiceHours.isOpenAt(service(), monday(22)), isFalse);
    });

    test('an end of "23:59" (how the provider app saves midnight) keeps it open to the end of the day', () {
      expect(ServiceHours.isOpenAt(service(endTime: '23:59'), monday(23, 59, 30)), isTrue);
    });

    test('its days are matched whatever their case or spacing', () {
      expect(ServiceHours.isOpenAt(service(days: const [' monday ']), monday(10)), isTrue);
      expect(ServiceHours.isOpenAt(service(days: const ['MONDAY']), monday(10)), isTrue);
    });

    test('older hours written as "9:00 AM" are read too', () {
      final ProviderServiceModel older = service(startTime: '9:00 AM', endTime: '6:30 PM');
      expect(ServiceHours.isOpenAt(older, monday(18, 30)), isTrue);
      expect(ServiceHours.isOpenAt(older, monday(18, 31)), isFalse);
      expect(ServiceHours.isOpenAt(service(startTime: '12:00 AM', endTime: '12:30 PM'), monday(0, 10)), isTrue);
    });
  });

  group('closed', () {
    test('on a day it does not work', () {
      expect(ServiceHours.isOpenAt(service(), DateTime(2026, 10, 27, 10)), isFalse);
      expect(ServiceHours.isOpenAt(service(days: const []), monday(10)), isFalse);
    });

    test('when its hours are missing or cannot be read', () {
      for (final String? time in [null, '', 'abc', '25:00', '9:75', '13:00 PM']) {
        expect(ServiceHours.isOpenAt(service(startTime: time), monday(10)), isFalse, reason: 'start $time');
        expect(ServiceHours.isOpenAt(service(endTime: time), monday(10)), isFalse, reason: 'end $time');
      }
    });
  });
}
