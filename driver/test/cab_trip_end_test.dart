import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/controllers/cab_home_controller.dart';
import 'package:driver/models/cab_order_model.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// The end of a Cab trip (client point 103) is recorded against the ride as it
/// is stored, so a payment that landed a moment before keeps the price paid.
void main() {
  final DateTime start = DateTime(2026, 11, 13, 10);
  final DateTime end = start.add(const Duration(minutes: 30));

  // Booked at 1632: distance part 1000 + 18 min x 20, x1.2, cap 30%.
  Map<String, dynamic> block() => {
        'perMinute': 20,
        'estimatedMinutes': 18,
        'actualMinutes': null,
        'multiplier': 1.2,
        'capPercent': 30,
        'estimate': 1632,
        'final': 1632,
        'distancePart': 1000,
      };

  Map<String, dynamic> ride({required bool paid, String method = 'stripe'}) => {
        'id': 'r1',
        'subTotal': '1632.0',
        'discount': '0',
        'paymentMethod': method,
        'paymentStatus': paid,
        'tripStartedAt': Timestamp.fromDate(start),
        'trafficPricing': block(),
      };

  test('an unpaid ride ends at the real minutes: (1000 + 30 x 20) x 1.2 = 1920', () {
    final f = CabHomeController.tripEndFields(CabOrderModel.fromJson(ride(paid: false)), end)!;
    expect(f['subTotal'], '1920.0');
    expect(f['trafficPricing']['actualMinutes'], 30);
    expect(f['trafficPricing']['finalFollowsTrip'], isTrue);
  });

  test('a paid ride keeps the price paid and says its price holds the estimated minutes', () {
    final f = CabHomeController.tripEndFields(CabOrderModel.fromJson(ride(paid: true)), end)!;
    expect(f['subTotal'], '1632.0');
    expect(f['trafficPricing']['final'], 1632);
    expect(f['trafficPricing']['actualMinutes'], 30);
    expect(f['trafficPricing']['finalFollowsTrip'], isFalse);
  });

  test('an end already recorded on a ride not paid in cash is not recorded again', () {
    final Map<String, dynamic> r = ride(paid: false)..['trafficPricing'] = {...block(), 'actualMinutes': 25};
    expect(CabHomeController.tripEndFields(CabOrderModel.fromJson(r), end), isNull);
  });

  test('the driver\'s copy says unpaid, the stored ride was just paid: the price paid stays', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    await db.collection('rides').doc('r1').set(ride(paid: true));
    final result = await FireStoreUtils.updateRideFromStored('r1', (stored) => CabHomeController.tripEndFields(CabOrderModel.fromJson(stored), end));
    expect(result.written, isNotNull);
    expect(result.stored?['paymentStatus'], isTrue, reason: 'the caller learns the ride is paid');
    final Map<String, dynamic> stored = (await db.collection('rides').doc('r1').get()).data()!;
    expect(stored['subTotal'], '1632.0');
    expect(stored['paymentStatus'], isTrue);
    expect(stored['trafficPricing']['actualMinutes'], 30);
    expect(stored['trafficPricing']['finalFollowsTrip'], isFalse);
  });
}
