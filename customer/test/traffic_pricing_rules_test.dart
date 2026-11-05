import 'package:customer/utils/country_time_zones.dart';
import 'package:customer/utils/region_local_time.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

void main() {
  TrafficPricingSettings settings({bool enabled = true, List<String> services = const ['cab', 'parcel', 'delivery'], Object? cap = 30, List<Map<String, dynamic>> hours = const [], List<Map<String, dynamic>> zones = const []}) =>
      TrafficPricingSettings.fromJson({'enabled': enabled, 'services': services, 'capPercent': cap, 'busyHours': hours, 'busyZones': zones});

  const Map<String, dynamic> morning = {'days': [1, 2, 3, 4, 5], 'start': '07:00', 'end': '09:00', 'multiplier': 1.2};
  const Map<String, dynamic> night = {'days': [1], 'start': '22:00', 'end': '02:00', 'multiplier': 1.5};
  const Map<String, dynamic> zoneA = {'zoneId': 'zoneA', 'multiplier': 1.25};

  group('settings exactly as the admin panel saves them', () {
    test('missing, not a map or not enabled: off', () {
      expect(TrafficPricingSettings.fromJson(null).enabled, isFalse);
      expect(TrafficPricingSettings.fromJson('x').appliesTo(TrafficServices.cab), isFalse);
      expect(settings(enabled: false).appliesTo(TrafficServices.cab), isFalse);
      expect(TrafficPricingSettings.fromJson({'enabled': 'true', 'services': ['cab']}).appliesTo(TrafficServices.cab), isFalse);
    });

    test('a service outside services does not apply', () {
      final s = settings(services: ['parcel']);
      expect(s.appliesTo(TrafficServices.parcel), isTrue);
      expect(s.appliesTo(TrafficServices.cab), isFalse);
      expect(s.capFor(TrafficServices.cab), isNull);
    });

    test('capPercent null is no cap, 0 is a cap', () {
      expect(settings(cap: null).capFor(TrafficServices.cab), isNull);
      expect(settings(cap: 0).capFor(TrafficServices.cab), 0);
      expect(settings(cap: 30).capFor(TrafficServices.cab), 30);
    });

    test('unreadable rows are left out, good rows stay', () {
      final s = settings(hours: [morning, {'days': [], 'start': '07:00', 'end': '09:00', 'multiplier': 2}, {'days': [1], 'start': 'x', 'end': '09:00', 'multiplier': 2}], zones: [zoneA, {'zoneId': '', 'multiplier': 2}]);
      expect(s.busyHours, hasLength(1));
      expect(s.busyZones, hasLength(1));
    });
  });

  group('busy hours', () {
    final TrafficBusyHour hour = TrafficBusyHour.fromJson(morning)!;
    final TrafficBusyHour overnight = TrafficBusyHour.fromJson(night)!;

    test('the start is inside, the end is not', () {
      expect(hour.contains(weekday: 1, minuteOfDay: 7 * 60), isTrue);
      expect(hour.contains(weekday: 1, minuteOfDay: 8 * 60 + 59), isTrue);
      expect(hour.contains(weekday: 1, minuteOfDay: 9 * 60), isFalse);
      expect(hour.contains(weekday: 1, minuteOfDay: 6 * 60 + 59), isFalse);
    });

    test('only on its days', () {
      expect(hour.contains(weekday: 5, minuteOfDay: 8 * 60), isTrue);
      expect(hour.contains(weekday: 6, minuteOfDay: 8 * 60), isFalse);
      expect(hour.contains(weekday: 7, minuteOfDay: 8 * 60), isFalse);
    });

    test('an end earlier than the start runs past midnight, on the day it started', () {
      expect(overnight.contains(weekday: 1, minuteOfDay: 23 * 60), isTrue);
      expect(overnight.contains(weekday: 2, minuteOfDay: 60), isTrue);
      expect(overnight.contains(weekday: 2, minuteOfDay: 2 * 60), isFalse);
      expect(overnight.contains(weekday: 1, minuteOfDay: 60), isFalse);
      expect(overnight.contains(weekday: 2, minuteOfDay: 23 * 60), isFalse);
    });

    test('Sunday night runs into Monday', () {
      final h = TrafficBusyHour.fromJson({'days': [7], 'start': '23:00', 'end': '01:00', 'multiplier': 1.1})!;
      expect(h.contains(weekday: 1, minuteOfDay: 30), isTrue);
      expect(h.contains(weekday: 7, minuteOfDay: 30), isFalse);
    });

    test('the same start and end is never busy', () {
      final h = TrafficBusyHour.fromJson({'days': [1], 'start': '08:00', 'end': '08:00', 'multiplier': 2})!;
      expect(h.contains(weekday: 1, minuteOfDay: 8 * 60), isFalse);
    });
  });

  group('the multiplier', () {
    TrafficMultiplier at(TrafficPricingSettings s, {String service = TrafficServices.cab, int weekday = 1, int minute = 8 * 60, bool inZone = false}) =>
        TrafficPricingRules.multiplier(settings: s, service: service, weekday: weekday, minuteOfDay: minute, inZone: (_) => inZone);

    test('no busy hour or zone: 1 and no reason', () {
      expect(at(settings(hours: [morning], zones: [zoneA]), minute: 12 * 60), TrafficMultiplier.none);
    });

    test('traffic pricing off, or the service left out: 1', () {
      expect(at(settings(enabled: false, hours: [morning])), TrafficMultiplier.none);
      expect(at(settings(services: ['parcel'], hours: [morning])), TrafficMultiplier.none);
    });

    test('a busy hour', () {
      expect(at(settings(hours: [morning])), const TrafficMultiplier(1.2, TrafficReasons.busyHour));
    });

    test('a busy zone is the pickup being inside it', () {
      expect(at(settings(zones: [zoneA]), inZone: true), const TrafficMultiplier(1.25, TrafficReasons.busyZone));
      expect(at(settings(zones: [zoneA]), inZone: false), TrafficMultiplier.none);
    });

    test('both: the higher one, never multiplied together', () {
      expect(at(settings(hours: [morning], zones: [zoneA]), inZone: true), const TrafficMultiplier(1.25, TrafficReasons.busyZone));
      expect(at(settings(hours: [{...morning, 'multiplier': 1.5}], zones: [zoneA]), inZone: true), const TrafficMultiplier(1.5, TrafficReasons.busyHour));
    });

    test('the same value from both reads as the busy hour', () {
      expect(at(settings(hours: [{...morning, 'multiplier': 1.25}], zones: [zoneA]), inZone: true), const TrafficMultiplier(1.25, TrafficReasons.busyHour));
    });

    test('the highest of several busy hours', () {
      expect(at(settings(hours: [morning, {...morning, 'multiplier': 1.4}])).value, 1.4);
    });

    test('a multiplier of 1 changes nothing', () {
      expect(at(settings(hours: [{...morning, 'multiplier': 1}])), TrafficMultiplier.none);
    });
  });

  group('the price', () {
    test('nothing set: exactly today\'s price, not even rounded', () {
      expect(TrafficPricingRules.price(distancePart: 1234.56789), 1234.56789);
      expect(TrafficPricingRules.price(distancePart: 1234.56789, minutes: 18, perMinute: 0), 1234.56789);
    });

    test('Google gave no minutes: no time part, the multiplier still applies', () {
      expect(TrafficPricingRules.price(distancePart: 1000, minutes: null, perMinute: 20), 1000);
      expect(TrafficPricingRules.price(distancePart: 1000, minutes: null, perMinute: 20, multiplier: const TrafficMultiplier(1.2, TrafficReasons.busyHour)), 1200);
    });

    test('(distance + minutes x per minute) x multiplier', () {
      expect(TrafficPricingRules.price(distancePart: 1000, minutes: 18, perMinute: 20), 1360);
      expect(TrafficPricingRules.price(distancePart: 1000, minutes: 18, perMinute: 20, multiplier: const TrafficMultiplier(1.2, TrafficReasons.busyHour)), 1632);
    });

    test('a negative price per minute reads as none', () {
      expect(trafficAmount(-5), 0);
      expect(trafficAmount('12.5'), 12.5);
      expect(trafficAmount(null), 0);
    });
  });

  group('minutes from the Routes API', () {
    test('duration in whole minutes', () {
      expect(TrafficPricingRules.minutesFromRoutes({'routes': [{'duration': '1234s'}]}), 21);
      expect(TrafficPricingRules.minutesFromRoutes({'routes': [{'duration': '60s'}]}), 1);
      expect(TrafficPricingRules.minutesFromRoutes({'routes': [{'duration': '1079.5s'}]}), 18);
    });

    test('no route or an error: null', () {
      expect(TrafficPricingRules.minutesFromRoutes({}), isNull);
      expect(TrafficPricingRules.minutesFromRoutes({'routes': []}), isNull);
      expect(TrafficPricingRules.minutesFromRoutes({'error': {'code': 403}}), isNull);
      expect(TrafficPricingRules.minutesFromRoutes({'routes': [{'duration': 'soon'}]}), isNull);
      expect(TrafficPricingRules.minutesFromRoutes(null), isNull);
    });
  });

  group('what the order records', () {
    test('only with a price per minute, or traffic pricing on for the service', () {
      expect(TrafficPricingRules.recorded(settings: TrafficPricingSettings.off, service: TrafficServices.cab, perMinute: 0), isFalse);
      expect(TrafficPricingRules.recorded(settings: TrafficPricingSettings.off, service: TrafficServices.cab, perMinute: 5), isTrue);
      expect(TrafficPricingRules.recorded(settings: settings(), service: TrafficServices.cab, perMinute: 0), isTrue);
      expect(TrafficPricingRules.recorded(settings: settings(services: ['parcel']), service: TrafficServices.cab, perMinute: 0), isFalse);
    });

    test('the block has the fields of the spec', () {
      final block = TrafficPricingRules.block(
        distanceKm: 12.3456,
        estimatedMinutes: 18,
        perKm: 50,
        perMinute: 20,
        multiplier: const TrafficMultiplier(1.2, TrafficReasons.busyHour),
        estimate: 1632.004,
        trafficCharge: 632.004,
        capPercent: 30,
      );
      expect(block, {
        'distanceKm': 12.35,
        'estimatedMinutes': 18,
        'actualMinutes': null,
        'perKm': 50.0,
        'perMinute': 20.0,
        'multiplier': 1.2,
        'multiplierReason': 'busy_hour',
        'capPercent': 30.0,
        'estimate': 1632.0,
        'final': 1632.0,
        'trafficCharge': 632.0,
      });
    });

    test('a Cab ride also keeps its distance part', () {
      final block = TrafficPricingRules.block(distanceKm: 1, estimatedMinutes: null, perKm: 1, perMinute: 0, multiplier: TrafficMultiplier.none, estimate: 1, trafficCharge: 0, distancePart: 950.5);
      expect(block['distancePart'], 950.5);
      expect(block['multiplier'], 1.0);
      expect(block['multiplierReason'], isNull);
      expect(block['estimatedMinutes'], isNull);
    });

    test('a traffic charge is never negative', () {
      final block = TrafficPricingRules.block(distanceKm: 1, estimatedMinutes: null, perKm: 1, perMinute: 0, multiplier: TrafficMultiplier.none, estimate: 100, trafficCharge: -0.4);
      expect(block['trafficCharge'], 0.0);
    });

    test('multiplier labels', () {
      expect(TrafficPricingRules.multiplierLabel(1.2), '1.2');
      expect(TrafficPricingRules.multiplierLabel(1.25), '1.25');
      expect(TrafficPricingRules.multiplierLabel(2), '2');
      expect(TrafficPricingRules.multiplierLabel(1.5), '1.5');
    });
  });

  group('the traffic charge on a bill', () {
    test('of an order: its own figure', () {
      expect(TrafficPricingRules.chargeOf({'trafficCharge': 291.4}), 291.4);
      expect(TrafficPricingRules.chargeOf({'trafficCharge': 0}), 0);
    });

    test('a ride booked before the figure existed: from its distance part', () {
      expect(TrafficPricingRules.chargeOf({'final': 457.0, 'distancePart': 165.6}), closeTo(291.4, 0.001));
    });

    test('no block, or an order from the website with neither figure: no line', () {
      expect(TrafficPricingRules.chargeOf(null), 0);
      expect(TrafficPricingRules.chargeOf({'estimate': 708, 'final': 708, 'multiplier': 1.2}), 0);
    });

    test('the two rows add up to the price', () {
      final split = TrafficBillSplit.of(457, 291.4);
      expect(split.charge, 291.4);
      expect(split.base + split.charge, closeTo(457, 0.001));
    });

    test('in a currency without decimals the rows still add up on screen', () {
      final split = TrafficBillSplit.of(456.875, 291.5, decimals: 0);
      expect(split.charge, 292);
      expect((split.base + split.charge).round(), 457);
      expect(split.base.round() + split.charge.round(), 457);
    });

    test('no traffic charge: the price stays on its own row, untouched', () {
      final split = TrafficBillSplit.of(1234.5678, 0);
      expect(split.base, 1234.5678);
      expect(split.charge, 0);
    });

    test('a charge that rounds to nothing shows no row', () {
      final split = TrafficBillSplit.of(100, 0.4, decimals: 0);
      expect(split.base, 100);
      expect(split.charge, 0);
    });

    test('never more than the price', () {
      final split = TrafficBillSplit.of(100, 150);
      expect(split.base, 0);
      expect(split.charge, 100);
    });
  });

  group('the region\'s local time', () {
    test('Cameroon and India from one moment', () {
      final DateTime when = DateTime.utc(2026, 11, 5, 6, 30); // a Thursday
      final cm = RegionLocalTime.of('CM', when);
      expect(cm.weekday, DateTime.thursday);
      expect(cm.minuteOfDay, 7 * 60 + 30);
      final inTime = RegionLocalTime.of('in', when);
      expect(inTime.weekday, DateTime.thursday);
      expect(inTime.minuteOfDay, 12 * 60);
    });

    test('the day follows the region, not the phone', () {
      final inNight = RegionLocalTime.of('IN', DateTime.utc(2026, 11, 8, 19)); // Sunday 19:00 UTC
      expect(inNight.weekday, DateTime.monday);
      expect(inNight.minuteOfDay, 30);
    });

    test('no country: the phone\'s time', () {
      final DateTime when = DateTime(2026, 11, 5, 10, 15);
      final none = RegionLocalTime.of(null, when);
      expect(none.minuteOfDay, 10 * 60 + 15);
      expect(RegionLocalTime.of('XX', when).minuteOfDay, 10 * 60 + 15);
    });

    test('every country in the table has its zone in the database', () {
      tz_data.initializeTimeZones();
      final missing = firstTimeZoneOfCountry.values.where((z) {
        try {
          tz.getLocation(z);
          return false;
        } catch (_) {
          return true;
        }
      }).toList();
      expect(missing, isEmpty);
    });
  });
}
