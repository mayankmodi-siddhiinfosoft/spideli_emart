import 'package:driver/utils/cab_final_fare.dart';
import 'package:driver/utils/traffic_bill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final DateTime start = DateTime(2026, 11, 5, 10);

  /// A booking: distance part 1000, 20 per minute, 18 minutes, x1.2 =>
  /// (1000 + 360) x 1.2 = 1632.
  Map<String, dynamic> block({Object? cap = 30, double perMinute = 20, double multiplier = 1.2, double estimate = 1632, Object? distancePart = 1000, Object? estimatedMinutes = 18}) => {
    'distanceKm': 20.0,
    'estimatedMinutes': estimatedMinutes,
    'actualMinutes': null,
    'perKm': 50.0,
    'perMinute': perMinute,
    'multiplier': multiplier,
    'multiplierReason': 'busy_hour',
    'capPercent': cap,
    'estimate': estimate,
    'final': estimate,
    'distancePart': distancePart,
  };

  CabFinalFare fare(Map<String, dynamic>? b, {required int minutes, double current = 1632, bool paid = false, double discount = 0, DateTime? startedAt}) =>
      CabFinalFare.workOut(block: b, fare: current, startedAt: startedAt ?? start, endedAt: start.add(Duration(minutes: minutes)), paid: paid, discount: discount)!;

  test('a ride without a block is priced as it always was', () {
    expect(CabFinalFare.workOut(block: null, fare: 1000, startedAt: start, endedAt: start, paid: false), isNull);
  });

  test('the real minutes replace the estimated ones, with the same multiplier', () {
    final f = fare(block(), minutes: 25); // (1000 + 500) x 1.2
    expect(f.actualMinutes, 25);
    expect(f.fare, 1800);
  });

  test('a shorter trip pays its real, lower price', () {
    final f = fare(block(), minutes: 10); // (1000 + 200) x 1.2
    expect(f.fare, 1440);
  });

  test('the final price is at most the estimate plus the cap', () {
    final f = fare(block(), minutes: 120); // (1000 + 2400) x 1.2 = 4080, capped at 1632 x 1.3
    expect(f.fare, 2121.6);
    expect(f.actualMinutes, 120);
  });

  test('a cap of 0 never goes above the estimate, and still goes below it', () {
    expect(fare(block(cap: 0), minutes: 60).fare, 1632);
    expect(fare(block(cap: 0), minutes: 10).fare, 1440);
  });

  test('no cap: the real price, however long', () {
    expect(fare(block(cap: null), minutes: 120).fare, 4080);
  });

  test('never below the distance part: within the minimum km that is the minimum price', () {
    final b = block(multiplier: 1, estimate: 860, distancePart: 500, estimatedMinutes: 18);
    expect(fare(b, minutes: 0, current: 860).fare, 500);
  });

  test('no time charged: the fare stays, with the multiplier it was booked with', () {
    final f = fare(block(perMinute: 0, estimate: 1200, estimatedMinutes: null), minutes: 40, current: 1200);
    expect(f.fare, 1200);
    expect(f.actualMinutes, 40);
  });

  test('a ride already paid keeps the price paid, and still records the real minutes', () {
    final f = fare(block(), minutes: 25, paid: true);
    expect(f.fare, 1632);
    expect(f.actualMinutes, 25);
    // The price paid holds the estimated minutes, and the ride says so.
    expect(f.followsTrip, isFalse);
    expect(f.applyTo(block())['finalFollowsTrip'], isFalse);
  });

  test('a ride paid at the end follows the real minutes, and records it', () {
    final f = fare(block(), minutes: 25);
    expect(f.followsTrip, isTrue);
    expect(f.applyTo(block())['finalFollowsTrip'], isTrue);
  });

  test('no recorded start: the fare stays and no minutes are recorded', () {
    final f = CabFinalFare.workOut(block: block(), fare: 1632, startedAt: null, endedAt: start, paid: false)!;
    expect(f.fare, 1632);
    expect(f.actualMinutes, isNull);
  });

  test('Google gave no minutes at booking: the real time is still charged, up to the cap', () {
    final b = block(multiplier: 1, estimate: 1000, estimatedMinutes: null);
    expect(fare(b, minutes: 10, current: 1000).fare, 1200);
    expect(fare(b, minutes: 60, current: 1000).fare, 1300);
  });

  test('a block without its distance part reads it back from the estimate', () {
    final b = block(distancePart: null);
    expect(fare(b, minutes: 25).fare, 1800);
  });

  test('the fare never goes below the coupon recorded at booking', () {
    final b = block(multiplier: 1, estimate: 860, distancePart: 500);
    expect(fare(b, minutes: 0, current: 860, discount: 700).fare, 700);
  });

  test('the real minutes are rounded to whole minutes', () {
    expect(CabFinalFare.realMinutes(start, start.add(const Duration(minutes: 18, seconds: 29))), 18);
    expect(CabFinalFare.realMinutes(start, start.add(const Duration(minutes: 18, seconds: 30))), 19);
    expect(CabFinalFare.realMinutes(start, start.subtract(const Duration(minutes: 5))), 0);
  });

  test('the block after the trip keeps everything and adds the real minutes and the final price', () {
    final b = block();
    final after = fare(b, minutes: 25).applyTo(b);
    expect(after['actualMinutes'], 25);
    expect(after['final'], 1800);
    expect(after['estimate'], 1632);
    expect(after['capPercent'], 30);
    expect(b['actualMinutes'], isNull);
  });

  test('the block keeps the traffic charge of the final fare', () {
    final b = block();
    final after = fare(b, minutes: 25).applyTo(b); // 1800 on a distance part of 1000
    expect(after['trafficCharge'], 800);
    expect(TrafficBill.chargeOf(after), 800);
  });

  test('a ride paid early keeps the traffic charge of what was paid', () {
    final b = block();
    expect(fare(b, minutes: 25, paid: true).applyTo(b)['trafficCharge'], 632); // 1632 - 1000
  });

  test('a fare with no traffic in it has no traffic charge', () {
    final b = block(perMinute: 0, multiplier: 1, estimate: 1000, estimatedMinutes: null);
    expect(fare(b, minutes: 40, current: 1000).applyTo(b)['trafficCharge'], 0.0);
  });

  test('numbers saved as text are read', () {
    final b = {...block(), 'perMinute': '20', 'multiplier': '1.2', 'distancePart': '1000', 'capPercent': '30', 'estimate': '1632'};
    expect(fare(b, minutes: 25).fare, 1800);
  });
}
